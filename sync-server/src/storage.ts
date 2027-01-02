import crypto from "node:crypto";
import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import { DatabaseSync } from "node:sqlite";
import {
  formatUtcTimestamp,
  PROTOCOL_VERSION,
  type EntityType,
  type ValidatedChangeUploadItem,
  type ValidatedKdfParams,
  type ValidatedVaultPutRequest
} from "./validation.js";

export class VaultAlreadyInitializedError extends Error {
  constructor() {
    super("Vault is already initialized; call DELETE /v1/vault with X-Liseuse-Confirm-Reset: true first");
    this.name = "VaultAlreadyInitializedError";
  }
}

export class VaultNotInitializedError extends Error {
  constructor() {
    super("Vault has not been initialized yet");
    this.name = "VaultNotInitializedError";
  }
}

export class MissingBlobError extends Error {
  readonly missingBlobIds: string[];

  constructor(missingBlobIds: string[]) {
    super("One or more referenced blobs are not present on the server");
    this.name = "MissingBlobError";
    this.missingBlobIds = missingBlobIds;
  }
}

export interface VaultRecord {
  protocolVersion: typeof PROTOCOL_VERSION;
  vaultId: string;
  vaultSaltBase64: string;
  kdf: ValidatedKdfParams;
  sentinelCiphertextBase64: string;
  createdAt: string;
}

export interface ChangeLogRecord {
  seq: number;
  changeId: string;
  deviceId: string;
  entityType: EntityType;
  entityId: string;
  ciphertextBase64: string;
  createdAt: string;
}

export interface ChangesGetResult {
  changes: ChangeLogRecord[];
  latestSeq: number;
  hasMore: boolean;
}

export interface ChangeAcceptedItem {
  changeId: string;
  seq: number;
}

export interface ChangesPostResult {
  accepted: ChangeAcceptedItem[];
  latestSeq: number;
}

export interface BlobMetadata {
  blobId: string;
  sizeBytes: number;
  ciphertextSha256: string;
  generation: number;
  createdAt: string;
  updatedAt: string;
}

export interface BlobPutResult {
  blobId: string;
  sizeBytes: number;
  ciphertextSha256: string;
}

export interface SyncStorageOptions {
  dataDir: string;
  orphanBlobGraceSeconds: number;
  onBeforeZeroRefCleanup?: (blobId: string, expectedGeneration: number) => Promise<void>;
}

interface ZeroRefCandidate {
  blobId: string;
  expectedGeneration: number;
}

async function unlinkIfExists(filePath: string): Promise<void> {
  try {
    await fsp.unlink(filePath);
  } catch (err) {
    const code = (err as NodeJS.ErrnoException).code;
    if (code !== "ENOENT") {
      throw err;
    }
  }
}

async function renameWithWindowsRetry(srcPath: string, destPath: string): Promise<void> {
  const maxAttempts = 5;
  for (let attempt = 1; attempt <= maxAttempts; attempt += 1) {
    try {
      await fsp.rename(srcPath, destPath);
      return;
    } catch (err) {
      const code = (err as NodeJS.ErrnoException).code;
      if ((code === "EPERM" || code === "EBUSY") && attempt < maxAttempts) {
        await new Promise((resolve) => setTimeout(resolve, 10 * attempt));
        continue;
      }
      throw err;
    }
  }
}

export class SyncStorage {
  readonly dataDir: string;
  readonly blobsDir: string;
  readonly tmpDir: string;
  readonly dbPath: string;
  private readonly orphanBlobGraceSeconds: number;
  private readonly onBeforeZeroRefCleanup?: (
    blobId: string,
    expectedGeneration: number
  ) => Promise<void>;
  private readonly db: DatabaseSync;
  private closed = false;

  // Per-blobId async mutex chain coordinating PUT commit/rename and zero-ref/orphan file unlink.
  private readonly blobLocks = new Map<string, Promise<void>>();

  // Exclusive barrier for DELETE /v1/vault so in-flight blob commits/cleanups cannot race with reset.
  private vaultEpoch = 1;
  private activeBlobOps = 0;
  private activeBlobOpsWaiters: Array<() => void> = [];
  private resetInProgress: Promise<void> | null = null;

  constructor(options: SyncStorageOptions) {
    this.dataDir = path.resolve(options.dataDir);
    this.blobsDir = path.join(this.dataDir, "blobs");
    this.tmpDir = path.join(this.dataDir, "tmp");
    this.dbPath = path.join(this.dataDir, "sync.db");
    this.orphanBlobGraceSeconds = options.orphanBlobGraceSeconds;
    this.onBeforeZeroRefCleanup = options.onBeforeZeroRefCleanup;

    fs.mkdirSync(this.dataDir, { recursive: true });
    fs.mkdirSync(this.blobsDir, { recursive: true });
    fs.mkdirSync(this.tmpDir, { recursive: true });
    this.sweepStaleTempFilesSync();

    this.db = new DatabaseSync(this.dbPath);
    this.db.exec("PRAGMA journal_mode = WAL;");
    this.db.exec("PRAGMA synchronous = FULL;");
    this.db.exec("PRAGMA busy_timeout = 5000;");
    this.db.exec("PRAGMA foreign_keys = ON;");

    this.db.exec(`
      CREATE TABLE IF NOT EXISTS vault (
        singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
        protocol_version INTEGER NOT NULL,
        vault_id TEXT NOT NULL,
        vault_salt_base64 TEXT NOT NULL,
        kdf_algorithm TEXT NOT NULL,
        kdf_iterations INTEGER NOT NULL,
        kdf_dk_len INTEGER NOT NULL,
        sentinel_ciphertext_base64 TEXT NOT NULL,
        created_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS changes (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        change_id TEXT NOT NULL UNIQUE,
        device_id TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        ciphertext_base64 TEXT NOT NULL,
        created_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS blobs (
        blob_id TEXT PRIMARY KEY,
        size_bytes INTEGER NOT NULL,
        ciphertext_sha256 TEXT NOT NULL,
        generation INTEGER NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS blob_refs (
        entity_id TEXT NOT NULL,
        blob_id TEXT NOT NULL,
        PRIMARY KEY (entity_id, blob_id),
        FOREIGN KEY (blob_id) REFERENCES blobs(blob_id)
      );

      CREATE INDEX IF NOT EXISTS idx_blob_refs_blob_id ON blob_refs (blob_id);
    `);
  }

  private sweepStaleTempFilesSync(): void {
    try {
      for (const entry of fs.readdirSync(this.tmpDir)) {
        fs.rmSync(path.join(this.tmpDir, entry), { force: true, recursive: true });
      }
    } catch {
      // Best-effort cleanup of leftover crash temp files.
    }
  }

  getVaultEpoch(): number {
    return this.vaultEpoch;
  }

  getBlobFilePath(blobId: string): string {
    return path.join(this.blobsDir, blobId.slice(0, 2), `${blobId}.bin`);
  }

  createTempBlobPath(blobId: string): string {
    return path.join(this.tmpDir, `${blobId}-${crypto.randomUUID()}.tmp`);
  }

  private runTransaction<T>(mode: "DEFERRED" | "IMMEDIATE", fn: () => T): T {
    this.db.exec(mode === "IMMEDIATE" ? "BEGIN IMMEDIATE" : "BEGIN");
    try {
      const result = fn();
      this.db.exec("COMMIT");
      return result;
    } catch (err) {
      try {
        this.db.exec("ROLLBACK");
      } catch {
        // Ignore rollback error if transaction was already aborted.
      }
      throw err;
    }
  }

  private async withSharedBlobOp<T>(fn: () => Promise<T>): Promise<T> {
    while (this.resetInProgress !== null) {
      await this.resetInProgress;
    }
    this.activeBlobOps += 1;
    try {
      return await fn();
    } finally {
      this.activeBlobOps -= 1;
      if (this.activeBlobOps === 0 && this.activeBlobOpsWaiters.length > 0) {
        const waiters = this.activeBlobOpsWaiters.splice(0, this.activeBlobOpsWaiters.length);
        for (const wake of waiters) {
          wake();
        }
      }
    }
  }

  private async withBlobLock<T>(blobId: string, fn: () => Promise<T>): Promise<T> {
    const previous = this.blobLocks.get(blobId) ?? Promise.resolve();
    let release!: () => void;
    const current = new Promise<void>((resolve) => {
      release = resolve;
    });
    const tail = previous.then(() => current);
    this.blobLocks.set(blobId, tail);

    await previous;
    try {
      return await fn();
    } finally {
      release();
      if (this.blobLocks.get(blobId) === tail) {
        this.blobLocks.delete(blobId);
      }
    }
  }

  isVaultInitialized(): boolean {
    const row = this.db.prepare("SELECT 1 AS present FROM vault WHERE singleton = 1").get();
    return row !== undefined;
  }

  getVault(): VaultRecord | null {
    const row = this.db
      .prepare(
        `SELECT protocol_version, vault_id, vault_salt_base64, kdf_algorithm,
                kdf_iterations, kdf_dk_len, sentinel_ciphertext_base64, created_at
         FROM vault WHERE singleton = 1`
      )
      .get() as
      | {
          protocol_version: number;
          vault_id: string;
          vault_salt_base64: string;
          kdf_algorithm: string;
          kdf_iterations: number;
          kdf_dk_len: number;
          sentinel_ciphertext_base64: string;
          created_at: string;
        }
      | undefined;

    if (!row) {
      return null;
    }

    return {
      protocolVersion: PROTOCOL_VERSION,
      vaultId: row.vault_id,
      vaultSaltBase64: row.vault_salt_base64,
      kdf: {
        algorithm: "pbkdf2-hmac-sha256",
        iterations: Number(row.kdf_iterations),
        dkLen: 32
      },
      sentinelCiphertextBase64: row.sentinel_ciphertext_base64,
      createdAt: row.created_at
    };
  }

  putVault(req: ValidatedVaultPutRequest): VaultRecord {
    const createdAt = formatUtcTimestamp();
    return this.runTransaction("IMMEDIATE", () => {
      if (this.isVaultInitialized()) {
        throw new VaultAlreadyInitializedError();
      }
      this.db
        .prepare(
          `INSERT INTO vault (
            singleton, protocol_version, vault_id, vault_salt_base64,
            kdf_algorithm, kdf_iterations, kdf_dk_len,
            sentinel_ciphertext_base64, created_at
          ) VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?)`
        )
        .run(
          req.protocolVersion,
          req.vaultId,
          req.vaultSaltBase64,
          req.kdf.algorithm,
          req.kdf.iterations,
          req.kdf.dkLen,
          req.sentinelCiphertextBase64,
          createdAt
        );

      return {
        protocolVersion: req.protocolVersion,
        vaultId: req.vaultId,
        vaultSaltBase64: req.vaultSaltBase64,
        kdf: { ...req.kdf },
        sentinelCiphertextBase64: req.sentinelCiphertextBase64,
        createdAt
      };
    });
  }

  async resetVault(): Promise<void> {
    while (this.resetInProgress !== null) {
      await this.resetInProgress;
    }
    let finishReset!: () => void;
    this.resetInProgress = new Promise<void>((resolve) => {
      finishReset = resolve;
    });

    try {
      if (this.activeBlobOps > 0) {
        await new Promise<void>((resolve) => {
          this.activeBlobOpsWaiters.push(resolve);
        });
      }

      this.vaultEpoch += 1;

      this.runTransaction("IMMEDIATE", () => {
        this.db.exec("DELETE FROM blob_refs;");
        this.db.exec("DELETE FROM blobs;");
        this.db.exec("DELETE FROM changes;");
        this.db.exec("DELETE FROM vault;");
      });

      await this.clearDirectoryContents(this.blobsDir);
      await this.clearDirectoryContents(this.tmpDir);
    } finally {
      this.resetInProgress = null;
      finishReset();
    }
  }

  private async clearDirectoryContents(dirPath: string): Promise<void> {
    const entries = await fsp.readdir(dirPath);
    await Promise.all(
      entries.map((entry) => fsp.rm(path.join(dirPath, entry), { recursive: true, force: true }))
    );
  }

  getChanges(since: number, limit: number): ChangesGetResult {
    return this.runTransaction("DEFERRED", () => {
      if (!this.isVaultInitialized()) {
        throw new VaultNotInitializedError();
      }

      const rows = this.db
        .prepare(
          `SELECT seq, change_id, device_id, entity_type, entity_id, ciphertext_base64, created_at
           FROM changes
           WHERE seq > ?
           ORDER BY seq ASC
           LIMIT ?`
        )
        .all(since, limit + 1) as Array<{
        seq: number;
        change_id: string;
        device_id: string;
        entity_type: EntityType;
        entity_id: string;
        ciphertext_base64: string;
        created_at: string;
      }>;

      const hasMore = rows.length > limit;
      const sliced = hasMore ? rows.slice(0, limit) : rows;
      const latestRow = this.db
        .prepare("SELECT COALESCE(MAX(seq), 0) AS latest_seq FROM changes")
        .get() as { latest_seq: number };

      return {
        changes: sliced.map((row) => ({
          seq: Number(row.seq),
          changeId: row.change_id,
          deviceId: row.device_id,
          entityType: row.entity_type,
          entityId: row.entity_id,
          ciphertextBase64: row.ciphertext_base64,
          createdAt: row.created_at
        })),
        latestSeq: Number(latestRow.latest_seq),
        hasMore
      };
    });
  }

  async postChanges(items: ValidatedChangeUploadItem[]): Promise<ChangesPostResult> {
    const nowIso = formatUtcTimestamp();
    const { accepted, latestSeq, cleanupCandidates } = this.runTransaction("IMMEDIATE", () => {
      if (!this.isVaultInitialized()) {
        throw new VaultNotInitializedError();
      }

      const findChangeStmt = this.db.prepare("SELECT seq FROM changes WHERE change_id = ?");
      const existingSeqByChangeId = new Map<string, number>();
      const plannedNewChangeIds = new Set<string>();
      const requiredBlobIds = new Set<string>();

      for (const item of items) {
        if (existingSeqByChangeId.has(item.changeId) || plannedNewChangeIds.has(item.changeId)) {
          continue;
        }
        const existing = findChangeStmt.get(item.changeId) as { seq: number } | undefined;
        if (existing !== undefined) {
          existingSeqByChangeId.set(item.changeId, Number(existing.seq));
        } else {
          plannedNewChangeIds.add(item.changeId);
          for (const blobId of item.blobRefsAdd) {
            requiredBlobIds.add(blobId);
          }
        }
      }

      // Mandatory Protocol §4.3 check: every blobId in blobRefsAdd across all new changes must exist.
      const checkBlobStmt = this.db.prepare("SELECT 1 AS present FROM blobs WHERE blob_id = ?");
      const missingBlobIds: string[] = [];
      for (const blobId of requiredBlobIds) {
        if (checkBlobStmt.get(blobId) === undefined) {
          missingBlobIds.push(blobId);
        }
      }
      if (missingBlobIds.length > 0) {
        throw new MissingBlobError(missingBlobIds);
      }

      const insertChangeStmt = this.db.prepare(
        `INSERT INTO changes (
          change_id, device_id, entity_type, entity_id, ciphertext_base64, created_at
        ) VALUES (?, ?, ?, ?, ?, ?)`
      );
      const insertRefStmt = this.db.prepare(
        "INSERT OR IGNORE INTO blob_refs (entity_id, blob_id) VALUES (?, ?)"
      );
      const deleteRefStmt = this.db.prepare(
        "DELETE FROM blob_refs WHERE entity_id = ? AND blob_id = ?"
      );

      const acceptedItems: ChangeAcceptedItem[] = [];
      const seenSeq = new Map<string, number>(existingSeqByChangeId);
      const touchedRemovedBlobIds = new Set<string>();

      for (const item of items) {
        const alreadySeq = seenSeq.get(item.changeId);
        if (alreadySeq !== undefined) {
          acceptedItems.push({ changeId: item.changeId, seq: alreadySeq });
          continue;
        }

        const insertResult = insertChangeStmt.run(
          item.changeId,
          item.deviceId,
          item.entityType,
          item.entityId,
          item.ciphertextBase64,
          nowIso
        );
        const seq = Number(insertResult.lastInsertRowid);
        seenSeq.set(item.changeId, seq);
        acceptedItems.push({ changeId: item.changeId, seq });

        for (const blobId of item.blobRefsAdd) {
          insertRefStmt.run(item.entityId, blobId);
        }
        for (const blobId of item.blobRefsRemove) {
          deleteRefStmt.run(item.entityId, blobId);
          touchedRemovedBlobIds.add(blobId);
        }
      }

      const countRefsStmt = this.db.prepare(
        "SELECT COUNT(*) AS cnt FROM blob_refs WHERE blob_id = ?"
      );
      const getBlobGenStmt = this.db.prepare("SELECT generation FROM blobs WHERE blob_id = ?");
      const candidates: ZeroRefCandidate[] = [];

      for (const blobId of touchedRemovedBlobIds) {
        const countRow = countRefsStmt.get(blobId) as { cnt: number };
        if (Number(countRow.cnt) === 0) {
          const blobRow = getBlobGenStmt.get(blobId) as { generation: number } | undefined;
          if (blobRow !== undefined) {
            candidates.push({
              blobId,
              expectedGeneration: Number(blobRow.generation)
            });
          }
        }
      }

      const latestRow = this.db
        .prepare("SELECT COALESCE(MAX(seq), 0) AS latest_seq FROM changes")
        .get() as { latest_seq: number };

      return {
        accepted: acceptedItems,
        latestSeq: Number(latestRow.latest_seq),
        cleanupCandidates: candidates
      };
    });

    // Post-commit zero-ref cleanup under per-blobId lock + generation check (Protocol §4.3).
    for (const candidate of cleanupCandidates) {
      if (this.onBeforeZeroRefCleanup) {
        await this.onBeforeZeroRefCleanup(candidate.blobId, candidate.expectedGeneration);
      }
      await this.deleteBlobIfUnreferencedAndGenerationMatches(
        candidate.blobId,
        candidate.expectedGeneration
      );
    }

    return { accepted, latestSeq };
  }

  private async deleteBlobIfUnreferencedAndGenerationMatches(
    blobId: string,
    expectedGeneration: number,
    maxUpdatedAtIso?: string
  ): Promise<boolean> {
    return this.withSharedBlobOp(() =>
      this.withBlobLock(blobId, async () => {
        if (this.closed) {
          return false;
        }
        const shouldUnlink = this.runTransaction("IMMEDIATE", () => {
          const countRow = this.db
            .prepare("SELECT COUNT(*) AS cnt FROM blob_refs WHERE blob_id = ?")
            .get(blobId) as { cnt: number };
          if (Number(countRow.cnt) !== 0) {
            return false;
          }

          const blobRow = this.db
            .prepare("SELECT generation, updated_at FROM blobs WHERE blob_id = ?")
            .get(blobId) as { generation: number; updated_at: string } | undefined;
          if (!blobRow || Number(blobRow.generation) !== expectedGeneration) {
            return false;
          }
          if (maxUpdatedAtIso !== undefined && blobRow.updated_at > maxUpdatedAtIso) {
            return false;
          }

          this.db.prepare("DELETE FROM blobs WHERE blob_id = ?").run(blobId);
          return true;
        });

        if (shouldUnlink) {
          await unlinkIfExists(this.getBlobFilePath(blobId));
        }
        return shouldUnlink;
      })
    );
  }

  getBlobMetadata(blobId: string): BlobMetadata | null {
    const row = this.db
      .prepare(
        `SELECT blob_id, size_bytes, ciphertext_sha256, generation, created_at, updated_at
         FROM blobs WHERE blob_id = ?`
      )
      .get(blobId) as
      | {
          blob_id: string;
          size_bytes: number;
          ciphertext_sha256: string;
          generation: number;
          created_at: string;
          updated_at: string;
        }
      | undefined;

    if (!row) {
      return null;
    }

    return {
      blobId: row.blob_id,
      sizeBytes: Number(row.size_bytes),
      ciphertextSha256: row.ciphertext_sha256,
      generation: Number(row.generation),
      createdAt: row.created_at,
      updatedAt: row.updated_at
    };
  }

  async commitBlob(
    blobId: string,
    tempFilePath: string,
    sizeBytes: number,
    ciphertextSha256: string,
    expectedVaultEpoch: number
  ): Promise<BlobPutResult> {
    return this.withSharedBlobOp(() =>
      this.withBlobLock(blobId, async () => {
        if (this.vaultEpoch !== expectedVaultEpoch || !this.isVaultInitialized()) {
          await unlinkIfExists(tempFilePath);
          throw new VaultNotInitializedError();
        }

        const finalPath = this.getBlobFilePath(blobId);
        await fsp.mkdir(path.dirname(finalPath), { recursive: true });
        await renameWithWindowsRetry(tempFilePath, finalPath);

        const nowIso = formatUtcTimestamp();
        this.runTransaction("IMMEDIATE", () => {
          this.db
            .prepare(
              `INSERT INTO blobs (
                blob_id, size_bytes, ciphertext_sha256, generation, created_at, updated_at
              ) VALUES (?, ?, ?, 1, ?, ?)
              ON CONFLICT(blob_id) DO UPDATE SET
                size_bytes = excluded.size_bytes,
                ciphertext_sha256 = excluded.ciphertext_sha256,
                generation = blobs.generation + 1,
                updated_at = excluded.updated_at`
            )
            .run(blobId, sizeBytes, ciphertextSha256, nowIso, nowIso);
        });

        return {
          blobId,
          sizeBytes,
          ciphertextSha256
        };
      })
    );
  }

  async cleanupOrphanBlobs(nowMs = Date.now()): Promise<string[]> {
    if (this.closed) {
      return [];
    }
    const cutoffIso = formatUtcTimestamp(new Date(nowMs - this.orphanBlobGraceSeconds * 1000));
    const candidates = this.db
      .prepare(
        `SELECT b.blob_id, b.generation
         FROM blobs b
         WHERE b.updated_at <= ?
           AND NOT EXISTS (SELECT 1 FROM blob_refs r WHERE r.blob_id = b.blob_id)`
      )
      .all(cutoffIso) as Array<{ blob_id: string; generation: number }>;

    const deleted: string[] = [];
    for (const row of candidates) {
      const removed = await this.deleteBlobIfUnreferencedAndGenerationMatches(
        row.blob_id,
        Number(row.generation),
        cutoffIso
      );
      if (removed) {
        deleted.push(row.blob_id);
      }
    }
    return deleted;
  }

  close(): void {
    if (!this.closed) {
      this.closed = true;
      this.db.close();
    }
  }
}
