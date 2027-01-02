#!/usr/bin/env node
/**
 * Liseuse Cross-System End-to-End Sync Verification Harness (Protocol v1)
 *
 * Boots a real live sync-server (`sync-server/dist/server.js`) on an ephemeral
 * 127.0.0.1 port with a temporary DATA_DIR and verifies all 6 cross-device E2EE
 * acceptance scenarios using zero external npm dependencies (Node 24 built-ins only).
 */

import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import fsp from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, "..", "..");
const serverDistPath = path.join(repoRoot, "sync-server", "dist", "server.js");

if (!fs.existsSync(serverDistPath)) {
  console.error(
    `ERROR: Built sync-server entry not found at ${serverDistPath}.\n` +
      `Run "pnpm --dir sync-server build" before executing this E2E harness.`
  );
  process.exit(1);
}

const { createSyncServer } = await import(pathToFileURL(serverDistPath).href);

// ============================================================================
// Protocol v1 Cryptography & Pairing Helpers (mirrors sync-protocol/PROTOCOL.md)
// ============================================================================

const PROTOCOL_VERSION = 1;
const SCHEMA_VERSION = 1;
const KDF_ALGORITHM = "pbkdf2-hmac-sha256";
const KDF_ITERATIONS = 600_000;
const KDF_MIN_ITERATIONS = 600_000;
const KDF_MAX_ITERATIONS = 10_000_000;
const KDF_DK_LEN = 32;

const INFO_SENTINEL = "liseuse:sync:v1:sentinel";
const INFO_RECORD = "liseuse:sync:v1:record";
const INFO_BLOB = "liseuse:sync:v1:blob";
const INFO_BLOB_ID = "liseuse:sync:v1:blob-id";
const SENTINEL_MAGIC = "liseuse-sync-vault-v1";

function newUuid() {
  return crypto.randomUUID().toLowerCase();
}

function nowIso() {
  return new Date().toISOString();
}

function sha256Hex(buf) {
  return crypto.createHash("sha256").update(buf).digest("hex");
}

function normalizeSyncSecret(secret) {
  return secret.replace(/^[ \t\r\n\f]+|[ \t\r\n\f]+$/g, "").normalize("NFC");
}

function deriveVaultKeys(syncSecretKey, vaultSaltBuf, iterations = KDF_ITERATIONS) {
  assert.equal(vaultSaltBuf.length, 32, "vaultSalt must be 32 bytes");
  assert.ok(
    Number.isInteger(iterations) &&
      iterations >= KDF_MIN_ITERATIONS &&
      iterations <= KDF_MAX_ITERATIONS,
    `KDF iterations out of bounds: ${iterations}`
  );
  const masterKey = crypto.pbkdf2Sync(
    Buffer.from(normalizeSyncSecret(syncSecretKey), "utf8"),
    vaultSaltBuf,
    iterations,
    KDF_DK_LEN,
    "sha256"
  );
  const expand = (info) =>
    Buffer.from(
      crypto.hkdfSync("sha256", masterKey, vaultSaltBuf, Buffer.from(info, "utf8"), 32)
    );
  return {
    masterKey,
    sentinelKey: expand(INFO_SENTINEL),
    recordKey: expand(INFO_RECORD),
    blobKey: expand(INFO_BLOB),
    blobIdKey: expand(INFO_BLOB_ID)
  };
}

function deriveBlobId(blobIdKey, kind, plaintextSha256Hex) {
  return crypto
    .createHmac("sha256", blobIdKey)
    .update(`${kind}:${plaintextSha256Hex}`, "utf8")
    .digest("hex");
}

function aesGcmSeal(keyBuf, plaintextBuf, aadStr) {
  const nonce = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv("aes-256-gcm", keyBuf, nonce);
  cipher.setAAD(Buffer.from(aadStr, "utf8"));
  const ciphertext = Buffer.concat([cipher.update(plaintextBuf), cipher.final()]);
  const tag = cipher.getAuthTag();
  return Buffer.concat([nonce, ciphertext, tag]);
}

function aesGcmOpen(keyBuf, combinedBuf, aadStr) {
  if (combinedBuf.length < 28) {
    throw new Error("AEAD combined payload shorter than 28-byte minimum");
  }
  const nonce = combinedBuf.subarray(0, 12);
  const tag = combinedBuf.subarray(combinedBuf.length - 16);
  const ciphertext = combinedBuf.subarray(12, combinedBuf.length - 16);
  const decipher = crypto.createDecipheriv("aes-256-gcm", keyBuf, nonce);
  decipher.setAAD(Buffer.from(aadStr, "utf8"));
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(ciphertext), decipher.final()]);
}

function validateHttpsServerUrl(raw) {
  if (typeof raw !== "string" || raw.length === 0) {
    throw new Error("serverUrl must be a non-empty string");
  }
  if (/[?#@]/.test(raw)) {
    throw new Error("serverUrl must not contain '@', '?', or '#'");
  }
  const parsed = new URL(raw);
  if (parsed.protocol !== "https:") {
    throw new Error("serverUrl must use https://");
  }
  if (!parsed.hostname) {
    throw new Error("serverUrl must include a hostname");
  }
  if (parsed.username || parsed.password || parsed.search || parsed.hash) {
    throw new Error("serverUrl must not include userinfo, query, or fragment");
  }
  return parsed.toString().replace(/\/+$/, "");
}

function encodePairingUri(bundle) {
  assert.equal(bundle.v, 1);
  const normalizedUrl = validateHttpsServerUrl(bundle.serverUrl);
  assert.ok(
    typeof bundle.accessToken === "string" &&
      bundle.accessToken.length > 0 &&
      !/[\s\x00-\x1f\x7f]/.test(bundle.accessToken),
    "Invalid accessToken"
  );
  assert.ok(
    typeof bundle.syncSecretKey === "string" && bundle.syncSecretKey.length > 0,
    "Invalid syncSecretKey"
  );
  const payload = Buffer.from(
    JSON.stringify({
      v: 1,
      serverUrl: normalizedUrl,
      accessToken: bundle.accessToken,
      syncSecretKey: bundle.syncSecretKey
    }),
    "utf8"
  ).toString("base64url");
  return `liseuse-sync://pair?v=1&payload=${payload}`;
}

function decodePairingUri(uri) {
  if (typeof uri !== "string" || !uri.startsWith("liseuse-sync://pair?")) {
    throw new Error("Pairing URI must start with liseuse-sync://pair?");
  }
  const params = new URLSearchParams(uri.slice("liseuse-sync://pair?".length));
  if (params.get("v") !== "1") {
    throw new Error("Unsupported pairing URI version");
  }
  const payloadParam = params.get("payload");
  if (!payloadParam || !/^[A-Za-z0-9_-]+$/.test(payloadParam) || payloadParam.length % 4 === 1) {
    throw new Error("Invalid base64url payload parameter");
  }
  const parsed = JSON.parse(Buffer.from(payloadParam, "base64url").toString("utf8"));
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed) || parsed.v !== 1) {
    throw new Error("Invalid pairing bundle payload");
  }
  const serverUrl = validateHttpsServerUrl(parsed.serverUrl);
  if (
    typeof parsed.accessToken !== "string" ||
    parsed.accessToken.length === 0 ||
    /[\s\x00-\x1f\x7f]/.test(parsed.accessToken)
  ) {
    throw new Error("Invalid accessToken");
  }
  if (typeof parsed.syncSecretKey !== "string" || parsed.syncSecretKey.length === 0) {
    throw new Error("Invalid syncSecretKey");
  }
  return {
    v: 1,
    serverUrl,
    accessToken: parsed.accessToken,
    syncSecretKey: parsed.syncSecretKey
  };
}

function recordAad(entityType, entityId, changeId) {
  return `liseuse:sync:v1:record:${entityType}:${entityId}:${changeId}`;
}

function blobAad(blobId) {
  return `liseuse:sync:v1:blob:${blobId}`;
}

function progressEquals(a, b) {
  return (
    a.currentPageIndex === b.currentPageIndex &&
    a.currentChapterIndex === b.currentChapterIndex &&
    Math.abs((a.chapterProgressFraction ?? 0) - (b.chapterProgressFraction ?? 0)) < 1e-9 &&
    a.status === b.status
  );
}

function computeProgressPercent(book) {
  if (book.status === "finished") return 100;
  if (book.pageCount <= 0) return 0;
  if (book.format === "epub") {
    const frac = (book.currentChapterIndex + (book.chapterProgressFraction ?? 0)) / book.pageCount;
    return Math.max(0, Math.min(100, Math.round(frac * 100)));
  }
  return Math.max(0, Math.min(100, Math.round(((book.currentPageIndex + 1) / book.pageCount) * 100)));
}

function compareTimestampAndId(tsA, idA, tsB, idB) {
  const msA = Date.parse(tsA);
  const msB = Date.parse(tsB);
  if (msA !== msB) return msA - msB;
  return idA.localeCompare(idB);
}

// ============================================================================
// Reference Protocol v1 Sync Device Client
// ============================================================================

class SyncDeviceClient {
  constructor(deviceName, localPrefs = {}) {
    this.deviceId = newUuid();
    this.deviceName = deviceName;

    // Local-only comfort preferences (MUST NEVER be synced)
    this.localPreferences = {
      appearanceMode: localPrefs.appearanceMode ?? "light",
      readerTheme: localPrefs.readerTheme ?? "papier",
      fontSizePoints: localPrefs.fontSizePoints ?? 16,
      columns: localPrefs.columns ?? 1,
      eyeProtectionEnabled: localPrefs.eyeProtectionEnabled ?? false
    };

    // Local library state
    this.books = new Map(); // bookId -> Book record
    this.bookFiles = new Map(); // bookId -> Buffer (local .enc plaintext equivalent)
    this.thumbnails = new Map(); // bookId -> Buffer
    this.shelves = new Map(); // shelfId -> Shelf record
    this.bookmarks = new Map(); // bookmarkId -> Bookmark record
    this.sessions = new Map(); // sessionId -> ReadingSession record
    this.webSources = new Map(); // webSourceId -> WebSource record

    // Local-only sync tracking state
    this.evictedBookIDs = new Set();
    this.bookSyncMeta = new Map(); // bookId -> { lastSyncedProgressRevision, hasLocalUnsyncedProgress, pendingRevertState, progressConflict }
    this.deletedEntities = new Map(); // `${entityType}:${entityId}` -> { deletedAt, changeId, mergedIntoBookId }
    this.entityLastChangeId = new Map(); // `${entityType}:${entityId}` -> changeId

    // Sync connection & queue
    this.baseUrl = null;
    this.accessToken = null;
    this.syncSecretKey = null;
    this.vaultId = null;
    this.keys = null;
    this.cursorSeq = 0;
    this.pushedChangeIds = new Set();
    this.pendingMutations = []; // { entityType, entityId, record, blobRefsAdd, blobRefsRemove, uploads: [{ blobId, plaintextBuf }] }
  }

  // ---- HTTP Helpers ----

  async apiFetch(route, options = {}) {
    assert.ok(this.baseUrl, `${this.deviceName}: not connected to a server`);
    const headers = {
      ...(options.headers ?? {})
    };
    if (options.auth !== false) {
      headers.Authorization = `Bearer ${this.accessToken}`;
    }
    const res = await fetch(`${this.baseUrl}${route}`, {
      ...options,
      headers
    });
    return res;
  }

  // ---- Vault Init & Pairing ----

  async initializeVault(baseUrl, accessToken, syncSecretKey) {
    this.baseUrl = baseUrl.replace(/\/+$/, "");
    this.accessToken = accessToken;
    this.syncSecretKey = syncSecretKey;

    const vaultId = newUuid();
    const vaultSalt = crypto.randomBytes(32);
    const keys = deriveVaultKeys(syncSecretKey, vaultSalt, KDF_ITERATIONS);

    const sentinelPlaintext = Buffer.from(
      JSON.stringify({ v: 1, magic: SENTINEL_MAGIC }),
      "utf8"
    );
    const sentinelCombined = aesGcmSeal(keys.sentinelKey, sentinelPlaintext, INFO_SENTINEL);

    const res = await this.apiFetch("/v1/vault", {
      method: "PUT",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        protocolVersion: PROTOCOL_VERSION,
        vaultId,
        vaultSaltBase64: vaultSalt.toString("base64"),
        kdf: {
          algorithm: KDF_ALGORITHM,
          iterations: KDF_ITERATIONS,
          dkLen: KDF_DK_LEN
        },
        sentinelCiphertextBase64: sentinelCombined.toString("base64")
      })
    });
    assert.equal(res.status, 201, `PUT /v1/vault failed with ${res.status}`);
    const body = await res.json();
    assert.equal(body.vaultId, vaultId);

    this.vaultId = vaultId;
    this.keys = keys;

    // Enqueue any pre-existing local entities for initial migration upload
    this._enqueueAllLocalStateForMigration();
    return body;
  }

  async linkToVault(baseUrl, accessToken, syncSecretKey) {
    const targetUrl = baseUrl.replace(/\/+$/, "");
    const res = await fetch(`${targetUrl}/v1/vault`, {
      method: "GET",
      headers: { Authorization: `Bearer ${accessToken}` }
    });
    assert.equal(res.status, 200, `GET /v1/vault failed with ${res.status}`);
    const header = await res.json();

    // Mandatory pre-PBKDF2 validation per PROTOCOL.md §4.2
    assert.equal(header.protocolVersion, PROTOCOL_VERSION);
    assert.equal(header.kdf?.algorithm, KDF_ALGORITHM);
    assert.equal(header.kdf?.dkLen, KDF_DK_LEN);
    assert.ok(
      Number.isInteger(header.kdf?.iterations) &&
        header.kdf.iterations >= KDF_MIN_ITERATIONS &&
        header.kdf.iterations <= KDF_MAX_ITERATIONS,
      "Server KDF iterations outside allowed bounds"
    );
    const vaultSalt = Buffer.from(header.vaultSaltBase64, "base64");
    assert.equal(vaultSalt.length, 32);
    const sentinelCombined = Buffer.from(header.sentinelCiphertextBase64, "base64");
    assert.ok(sentinelCombined.length >= 28);

    // Derive keys and verify sentinel BEFORE mutating any local state!
    const candidateKeys = deriveVaultKeys(syncSecretKey, vaultSalt, header.kdf.iterations);
    let sentinelJson;
    try {
      const opened = aesGcmOpen(candidateKeys.sentinelKey, sentinelCombined, INFO_SENTINEL);
      sentinelJson = JSON.parse(opened.toString("utf8"));
    } catch {
      throw new Error("Clé secrète incorrecte");
    }
    if (sentinelJson.v !== 1 || sentinelJson.magic !== SENTINEL_MAGIC) {
      throw new Error("Clé secrète incorrecte");
    }

    // Sentinel verified — safe to commit credentials and enqueue pre-existing local data
    this.baseUrl = targetUrl;
    this.accessToken = accessToken;
    this.syncSecretKey = syncSecretKey;
    this.vaultId = header.vaultId;
    this.keys = candidateKeys;
    this._enqueueAllLocalStateForMigration();
    return header;
  }

  _enqueueAllLocalStateForMigration() {
    for (const shelf of this.shelves.values()) {
      this._queueEntity("shelf", shelf.id, shelf);
    }
    for (const book of this.books.values()) {
      const uploads = [];
      const blobRefsAdd = [];
      const fileBuf = this.bookFiles.get(book.id);
      if (fileBuf) {
        book.blobId = deriveBlobId(this.keys.blobIdKey, "book", book.sha256);
        blobRefsAdd.push(book.blobId);
        uploads.push({ blobId: book.blobId, plaintextBuf: fileBuf });
      }
      const thumbBuf = this.thumbnails.get(book.id);
      if (book.hasThumbnail && thumbBuf) {
        book.thumbnailBlobId = deriveBlobId(this.keys.blobIdKey, "thumbnail", sha256Hex(thumbBuf));
        blobRefsAdd.push(book.thumbnailBlobId);
        uploads.push({ blobId: book.thumbnailBlobId, plaintextBuf: thumbBuf });
      }
      this._queueEntity("book", book.id, book, { blobRefsAdd, uploads });
    }
    for (const bm of this.bookmarks.values()) {
      this._queueEntity("bookmark", bm.id, bm);
    }
    for (const session of this.sessions.values()) {
      this._queueEntity("reading_session", session.id, session);
    }
    for (const ws of this.webSources.values()) {
      if (!ws.isBuiltIn) {
        this._queueEntity("web_source", ws.id, ws);
      }
    }
  }

  // ---- Local Library Operations ----

  addShelf(name, sortOrder = 0) {
    const now = nowIso();
    const shelf = {
      schemaVersion: SCHEMA_VERSION,
      id: newUuid(),
      name,
      createdAt: now,
      sortOrder,
      updatedAt: now,
      deletedAt: null
    };
    this.shelves.set(shelf.id, shelf);
    if (this.keys) {
      this._queueEntity("shelf", shelf.id, shelf);
    }
    return shelf;
  }

  importBook({
    title,
    author = null,
    format,
    pageCount,
    plaintextBuf,
    thumbnailBuf = null,
    status = "toRead",
    currentPageIndex = 0,
    currentChapterIndex = 0,
    chapterProgressFraction = 0,
    isFavorite = false,
    shelfIDs = [],
    isIntentionalDuplicate = false
  }) {
    const now = nowIso();
    const id = newUuid();
    const hash = sha256Hex(plaintextBuf);
    const hasThumbnail = thumbnailBuf !== null;
    const blobId = this.keys ? deriveBlobId(this.keys.blobIdKey, "book", hash) : "0".repeat(64);
    const thumbnailBlobId =
      hasThumbnail && this.keys
        ? deriveBlobId(this.keys.blobIdKey, "thumbnail", sha256Hex(thumbnailBuf))
        : null;

    const book = {
      schemaVersion: SCHEMA_VERSION,
      id,
      title,
      author,
      sha256: hash,
      fileSizeBytes: plaintextBuf.length,
      format,
      pageCount,
      currentPageIndex,
      currentChapterIndex,
      chapterProgressFraction,
      status,
      isFavorite,
      shelfIDs: [...shelfIDs],
      addedAt: now,
      lastOpenedAt: status === "toRead" ? null : now,
      hasThumbnail,
      blobId,
      thumbnailBlobId,
      isIntentionalDuplicate,
      progressRevision: 1,
      progressBaseRevision: 0,
      progressUpdatedAt: now,
      progressDeviceId: this.deviceId,
      progressDeviceName: this.deviceName,
      metadataUpdatedAt: now,
      deletedAt: null,
      mergedIntoBookId: null
    };

    this.books.set(id, book);
    this.bookFiles.set(id, Buffer.from(plaintextBuf));
    if (thumbnailBuf) {
      this.thumbnails.set(id, Buffer.from(thumbnailBuf));
    }
    this.bookSyncMeta.set(id, {
      lastSyncedProgressRevision: 0,
      hasLocalUnsyncedProgress: true,
      pendingRevertState: null,
      progressConflict: null
    });

    if (this.keys) {
      const uploads = [{ blobId, plaintextBuf: Buffer.from(plaintextBuf) }];
      const blobRefsAdd = [blobId];
      if (thumbnailBlobId && thumbnailBuf) {
        uploads.push({ blobId: thumbnailBlobId, plaintextBuf: Buffer.from(thumbnailBuf) });
        blobRefsAdd.push(thumbnailBlobId);
      }
      this._queueEntity("book", id, book, { blobRefsAdd, uploads });
    }
    return book;
  }

  addBookmark(bookID, { pageIndex, excerpt = null, chapterProgressFraction = null, chapterTitle = null }) {
    const now = nowIso();
    const bm = {
      schemaVersion: SCHEMA_VERSION,
      id: newUuid(),
      bookID,
      pageIndex,
      excerpt,
      createdAt: now,
      chapterProgressFraction,
      chapterTitle,
      updatedAt: now,
      deletedAt: null
    };
    this.bookmarks.set(bm.id, bm);
    if (this.keys) {
      this._queueEntity("bookmark", bm.id, bm);
    }
    return bm;
  }

  addReadingSession(bookID, activeDurationSeconds, startedAt = nowIso(), endedAt = nowIso()) {
    const session = {
      schemaVersion: SCHEMA_VERSION,
      id: newUuid(),
      bookID,
      startedAt,
      endedAt,
      activeDurationSeconds
    };
    this.sessions.set(session.id, session);
    if (this.keys) {
      this._queueEntity("reading_session", session.id, session);
    }
    return session;
  }

  updateReadingProgress(bookId, { currentPageIndex, currentChapterIndex, chapterProgressFraction, status }) {
    const book = this.books.get(bookId);
    assert.ok(book, `${this.deviceName}: book ${bookId} not found`);
    const meta = this._getBookMeta(bookId);

    // Anchor progressBaseRevision at lastSyncedProgressRevision on first unsynced local edit (§6.2)
    if (!meta.hasLocalUnsyncedProgress) {
      book.progressBaseRevision = meta.lastSyncedProgressRevision;
      book.progressRevision = Math.max(book.progressRevision, meta.lastSyncedProgressRevision) + 1;
      meta.hasLocalUnsyncedProgress = true;
    }

    if (currentPageIndex !== undefined) book.currentPageIndex = currentPageIndex;
    if (currentChapterIndex !== undefined) book.currentChapterIndex = currentChapterIndex;
    if (chapterProgressFraction !== undefined) book.chapterProgressFraction = chapterProgressFraction;
    if (status !== undefined) book.status = status;

    const now = nowIso();
    book.progressUpdatedAt = now;
    book.lastOpenedAt = now;
    book.progressDeviceId = this.deviceId;
    book.progressDeviceName = this.deviceName;
    meta.pendingRevertState = null;

    if (this.keys) {
      this._queueEntity("book", bookId, book);
    }
    return book;
  }

  triggerRevenir(bookId) {
    const book = this.books.get(bookId);
    assert.ok(book, `${this.deviceName}: book ${bookId} not found`);
    const meta = this._getBookMeta(bookId);
    assert.ok(meta.pendingRevertState, `${this.deviceName}: no pendingRevertState for ${bookId}`);

    const prev = meta.pendingRevertState;
    const baseRev = Math.max(book.progressRevision, prev.appliedRemoteRevision);

    book.currentPageIndex = prev.previousPageIndex;
    book.currentChapterIndex = prev.previousChapterIndex;
    book.chapterProgressFraction = prev.previousChapterProgressFraction;
    book.status = prev.previousStatus;
    book.progressBaseRevision = baseRev;
    book.progressRevision = baseRev + 1;
    book.progressUpdatedAt = nowIso();
    book.progressDeviceId = this.deviceId;
    book.progressDeviceName = this.deviceName;

    meta.hasLocalUnsyncedProgress = true;
    meta.pendingRevertState = null;

    if (this.keys) {
      this._queueEntity("book", bookId, book);
    }
    return book;
  }

  resolveProgressConflict(bookId, side) {
    assert.ok(side === "local" || side === "remote", "side must be 'local' or 'remote'");
    const book = this.books.get(bookId);
    assert.ok(book, `${this.deviceName}: book ${bookId} not found`);
    const meta = this._getBookMeta(bookId);
    assert.ok(meta.progressConflict, `${this.deviceName}: no progressConflict on ${bookId}`);

    const conflict = meta.progressConflict;
    const chosen = side === "local" ? conflict.local : conflict.remote;
    const maxRev = Math.max(conflict.local.revision, conflict.remote.revision);

    book.currentPageIndex = chosen.currentPageIndex;
    book.currentChapterIndex = chosen.currentChapterIndex;
    book.chapterProgressFraction = chosen.chapterProgressFraction;
    book.status = chosen.status;
    book.progressBaseRevision = maxRev;
    book.progressRevision = maxRev + 1;
    book.progressUpdatedAt = nowIso();
    book.progressDeviceId = this.deviceId;
    book.progressDeviceName = this.deviceName;

    meta.hasLocalUnsyncedProgress = true;
    meta.progressConflict = null;
    meta.pendingRevertState = null;

    if (this.keys) {
      this._queueEntity("book", bookId, book);
    }
    return book;
  }

  // §6.5 Local Eviction: removes local file only, preserves catalog + thumbnail, emits NO sync change
  evictBookLocally(bookId) {
    assert.ok(this.books.has(bookId), `${this.deviceName}: book ${bookId} not found`);
    this.bookFiles.delete(bookId);
    this.evictedBookIDs.add(bookId);
  }

  async downloadEvictedBookOnDemand(bookId) {
    const book = this.books.get(bookId);
    assert.ok(book, `${this.deviceName}: book ${bookId} not found`);
    const plaintext = await this._downloadAndVerifyBlob(book.blobId, book.sha256);
    this.bookFiles.set(bookId, plaintext);
    this.evictedBookIDs.delete(bookId);
    return plaintext;
  }

  // §6.5 Supprimer partout: deletes local file + thumbnail, tombstones book & bookmarks,
  // preserves ALL ReadingSessions, removes blob refs on VPS
  deleteBookEverywhere(bookId) {
    const book = this.books.get(bookId);
    assert.ok(book, `${this.deviceName}: book ${bookId} not found`);
    const now = nowIso();

    this.bookFiles.delete(bookId);
    this.thumbnails.delete(bookId);
    this.evictedBookIDs.delete(bookId);
    this.books.delete(bookId);

    // Tombstone book's bookmarks (ReadingSessions are NEVER deleted!)
    for (const [bmId, bm] of [...this.bookmarks.entries()]) {
      if (bm.bookID === bookId) {
        const tombBm = { ...bm, updatedAt: now, deletedAt: now };
        this.bookmarks.delete(bmId);
        this.deletedEntities.set(`bookmark:${bmId}`, { deletedAt: now, changeId: "" });
        if (this.keys) {
          this._queueEntity("bookmark", bmId, tombBm);
        }
      }
    }

    const tombBook = {
      ...book,
      metadataUpdatedAt: now,
      deletedAt: now
    };
    this.deletedEntities.set(`book:${bookId}`, { deletedAt: now, changeId: "", mergedIntoBookId: null });

    const blobRefsRemove = [book.blobId];
    if (book.thumbnailBlobId) {
      blobRefsRemove.push(book.thumbnailBlobId);
    }
    if (this.keys) {
      this._queueEntity("book", bookId, tombBook, { blobRefsRemove });
    }
  }

  // ---- Internal Sync Engine (Pull-before-Push, §6) ----

  _getBookMeta(bookId) {
    let meta = this.bookSyncMeta.get(bookId);
    if (!meta) {
      meta = {
        lastSyncedProgressRevision: 0,
        hasLocalUnsyncedProgress: false,
        pendingRevertState: null,
        progressConflict: null
      };
      this.bookSyncMeta.set(bookId, meta);
    }
    return meta;
  }

  _queueEntity(entityType, entityId, record, { blobRefsAdd = [], blobRefsRemove = [], uploads = [] } = {}) {
    // Coalesce queued mutation for the same entity if not yet pushed, preserving blobRefs & uploads
    const existingIdx = this.pendingMutations.findIndex(
      (m) => m.entityType === entityType && m.entityId === entityId
    );
    const snapshot = structuredClone(record);
    if (existingIdx >= 0) {
      const prev = this.pendingMutations[existingIdx];
      const mergedAdd = [...new Set([...prev.blobRefsAdd, ...blobRefsAdd])];
      const mergedRemove = [...new Set([...prev.blobRefsRemove, ...blobRefsRemove])];
      const mergedUploads = [...prev.uploads, ...uploads];
      this.pendingMutations[existingIdx] = {
        entityType,
        entityId,
        record: snapshot,
        blobRefsAdd: mergedAdd,
        blobRefsRemove: mergedRemove,
        uploads: mergedUploads
      };
    } else {
      this.pendingMutations.push({
        entityType,
        entityId,
        record: snapshot,
        blobRefsAdd: [...blobRefsAdd],
        blobRefsRemove: [...blobRefsRemove],
        uploads: [...uploads]
      });
    }
  }

  async _ensureBlobUploaded(blobId, plaintextBuf) {
    const headRes = await this.apiFetch(`/v1/blobs/${blobId}`, { method: "HEAD" });
    if (headRes.status === 200) {
      return;
    }
    assert.equal(headRes.status, 404, `Unexpected HEAD /v1/blobs/${blobId} status ${headRes.status}`);
    const combined = aesGcmSeal(this.keys.blobKey, plaintextBuf, blobAad(blobId));
    const ciphertextSha = sha256Hex(combined);
    const putRes = await this.apiFetch(`/v1/blobs/${blobId}`, {
      method: "PUT",
      headers: {
        "Content-Type": "application/octet-stream",
        "X-Blob-Sha256": ciphertextSha
      },
      body: combined
    });
    assert.equal(putRes.status, 200, `PUT /v1/blobs/${blobId} failed with ${putRes.status}`);
    const body = await putRes.json();
    assert.equal(body.blobId, blobId);
    assert.equal(body.ciphertextSha256, ciphertextSha);
  }

  async _downloadAndVerifyBlob(blobId, expectedPlaintextSha256 = null) {
    const res = await this.apiFetch(`/v1/blobs/${blobId}`, { method: "GET" });
    assert.equal(res.status, 200, `GET /v1/blobs/${blobId} failed with ${res.status}`);
    const serverSha = res.headers.get("x-blob-sha256");
    const combined = Buffer.from(await res.arrayBuffer());
    if (serverSha) {
      assert.equal(sha256Hex(combined), serverSha, "Downloaded ciphertext SHA-256 mismatch");
    }
    const plaintext = aesGcmOpen(this.keys.blobKey, combined, blobAad(blobId));
    if (expectedPlaintextSha256) {
      assert.equal(
        sha256Hex(plaintext),
        expectedPlaintextSha256,
        `Decrypted blob SHA-256 mismatch for blobId=${blobId}`
      );
    }
    return plaintext;
  }

  async sync() {
    assert.ok(this.keys, `${this.deviceName}: vault keys not initialized`);

    // 1. PULL BEFORE PUSH (§6)
    let hasMore = true;
    while (hasMore) {
      const res = await this.apiFetch(`/v1/changes?since=${this.cursorSeq}&limit=200`, {
        method: "GET"
      });
      assert.equal(res.status, 200, `GET /v1/changes failed with ${res.status}`);
      const page = await res.json();

      for (const item of page.changes) {
        this.cursorSeq = Math.max(this.cursorSeq, item.seq);

        // Skip our own echoed changes ONLY via persisted pushedChangeIds (§6)
        if (this.pushedChangeIds.has(item.changeId)) {
          continue;
        }

        const aad = recordAad(item.entityType, item.entityId, item.changeId);
        const opened = aesGcmOpen(
          this.keys.recordKey,
          Buffer.from(item.ciphertextBase64, "base64"),
          aad
        );
        const record = JSON.parse(opened.toString("utf8"));

        // Mandatory inner-vs-outer UUID identity check (§2.4 & §6)
        assert.equal(
          record.id,
          item.entityId,
          `Inner record.id (${record.id}) !== envelope.entityId (${item.entityId})`
        );

        await this._applyRemoteRecord(item.entityType, record, item.changeId);
      }
      hasMore = Boolean(page.hasMore);
    }

    // 2. AUTO-DOWNLOAD MISSING NON-EVICTED BOOKS & THUMBNAILS (§6.5)
    for (const book of this.books.values()) {
      if (book.hasThumbnail && book.thumbnailBlobId && !this.thumbnails.has(book.id)) {
        const thumbBytes = await this._downloadAndVerifyBlob(book.thumbnailBlobId);
        this.thumbnails.set(book.id, thumbBytes);
      }
      if (!this.bookFiles.has(book.id) && !this.evictedBookIDs.has(book.id)) {
        const fileBytes = await this._downloadAndVerifyBlob(book.blobId, book.sha256);
        this.bookFiles.set(book.id, fileBytes);
      }
    }

    // 3. PUSH PENDING LOCAL MUTATIONS
    if (this.pendingMutations.length === 0) {
      return;
    }

    const batchToPush = [...this.pendingMutations];

    // Upload any referenced blobs first
    for (const mut of batchToPush) {
      for (const upload of mut.uploads) {
        await this._ensureBlobUploaded(upload.blobId, upload.plaintextBuf);
      }
    }

    const uploadItems = [];
    const pushedBooks = [];
    for (const mut of batchToPush) {
      // If a book now has an unresolved ProgressConflict from pull, do not push conflicting progress blindly
      if (mut.entityType === "book" && !mut.record.deletedAt) {
        const meta = this._getBookMeta(mut.entityId);
        if (meta.progressConflict) {
          continue;
        }
        pushedBooks.push(mut.entityId);
      }

      const changeId = newUuid();
      const aad = recordAad(mut.entityType, mut.entityId, changeId);
      // Verify local-only fields never leak into synced record
      for (const forbidden of ["preferredTheme", "autoCropMargins", "prefersReflowMode"]) {
        assert.equal(Object.hasOwn(mut.record, forbidden), false);
      }
      const combined = aesGcmSeal(
        this.keys.recordKey,
        Buffer.from(JSON.stringify(mut.record), "utf8"),
        aad
      );
      uploadItems.push({
        changeId,
        deviceId: this.deviceId,
        entityType: mut.entityType,
        entityId: mut.entityId,
        ciphertextBase64: combined.toString("base64"),
        blobRefsAdd: mut.blobRefsAdd,
        blobRefsRemove: mut.blobRefsRemove
      });
    }

    if (uploadItems.length === 0) {
      return;
    }

    const postRes = await this.apiFetch("/v1/changes", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ changes: uploadItems })
    });
    assert.equal(postRes.status, 200, `POST /v1/changes failed with ${postRes.status}`);
    const postBody = await postRes.json();
    assert.equal(postBody.accepted.length, uploadItems.length);

    for (const item of uploadItems) {
      this.pushedChangeIds.add(item.changeId);
    }
    this.cursorSeq = Math.max(this.cursorSeq, postBody.latestSeq);

    // Clear pushed mutations and mark book progress synced
    const pushedKeys = new Set(uploadItems.map((i) => `${i.entityType}:${i.entityId}`));
    this.pendingMutations = this.pendingMutations.filter(
      (m) => !pushedKeys.has(`${m.entityType}:${m.entityId}`)
    );
    for (const bookId of pushedBooks) {
      const book = this.books.get(bookId);
      const meta = this._getBookMeta(bookId);
      if (book) {
        meta.lastSyncedProgressRevision = book.progressRevision;
        meta.hasLocalUnsyncedProgress = false;
      }
    }
  }

  async _applyRemoteRecord(entityType, remote, changeId) {
    const key = `${entityType}:${remote.id}`;

    if (entityType === "reading_session") {
      // Immutable timing, set union by session.id; allow bookID remapping from canonical merge (§6.4)
      const existing = this.sessions.get(remote.id);
      if (!existing) {
        this.sessions.set(remote.id, remote);
      } else if (existing.bookID !== remote.bookID) {
        existing.bookID = remote.bookID;
      }
      return;
    }

    if (entityType === "shelf") {
      this._applyLwwEntity(this.shelves, "shelf", remote, changeId);
      return;
    }

    if (entityType === "bookmark") {
      this._applyLwwEntity(this.bookmarks, "bookmark", remote, changeId);
      return;
    }

    if (entityType === "web_source") {
      this._applyLwwEntity(this.webSources, "web_source", remote, changeId);
      return;
    }

    if (entityType === "book") {
      this._applyRemoteBook(remote, changeId);
    }
  }

  _applyLwwEntity(map, entityType, remote, changeId) {
    const key = `${entityType}:${remote.id}`;
    const existingTomb = this.deletedEntities.get(key);
    const prevChangeId = this.entityLastChangeId.get(key) ?? "";

    if (remote.deletedAt != null) {
      if (
        !existingTomb ||
        compareTimestampAndId(remote.updatedAt, changeId, existingTomb.deletedAt, existingTomb.changeId) >= 0
      ) {
        this.deletedEntities.set(key, { deletedAt: remote.deletedAt, changeId });
        this.entityLastChangeId.set(key, changeId);
        map.delete(remote.id);
      }
      return;
    }

    if (
      existingTomb &&
      compareTimestampAndId(remote.updatedAt, changeId, existingTomb.deletedAt, existingTomb.changeId) <= 0
    ) {
      return;
    }

    const existing = map.get(remote.id);
    if (!existing || compareTimestampAndId(remote.updatedAt, changeId, existing.updatedAt, prevChangeId) >= 0) {
      map.set(remote.id, remote);
      this.entityLastChangeId.set(key, changeId);
    }
  }

  _applyRemoteBook(remote, changeId) {
    const key = `book:${remote.id}`;

    // Book tombstone is terminal for that book.id (§6.4)
    if (remote.deletedAt != null) {
      this.deletedEntities.set(key, {
        deletedAt: remote.deletedAt,
        changeId,
        mergedIntoBookId: remote.mergedIntoBookId ?? null
      });
      this.books.delete(remote.id);
      this.bookFiles.delete(remote.id);
      this.thumbnails.delete(remote.id);
      this.evictedBookIDs.delete(remote.id);

      // Remap child sessions & bookmarks if mergedIntoBookId is set (§6.1)
      if (remote.mergedIntoBookId) {
        for (const session of this.sessions.values()) {
          if (session.bookID === remote.id) {
            session.bookID = remote.mergedIntoBookId;
          }
        }
        for (const bm of this.bookmarks.values()) {
          if (bm.bookID === remote.id) {
            bm.bookID = remote.mergedIntoBookId;
          }
        }
      }
      return;
    }

    // Ignore non-tombstone updates for already-tombstoned books
    if (this.deletedEntities.has(key)) {
      return;
    }

    const local = this.books.get(remote.id);
    if (!local) {
      this.books.set(remote.id, remote);
      this.entityLastChangeId.set(key, changeId);
      this.bookSyncMeta.set(remote.id, {
        lastSyncedProgressRevision: remote.progressRevision,
        hasLocalUnsyncedProgress: false,
        pendingRevertState: null,
        progressConflict: null
      });
      return;
    }

    // Metadata LWW (§6.4)
    const prevChangeId = this.entityLastChangeId.get(key) ?? "";
    if (compareTimestampAndId(remote.metadataUpdatedAt, changeId, local.metadataUpdatedAt, prevChangeId) >= 0) {
      local.title = remote.title;
      local.author = remote.author;
      local.isFavorite = remote.isFavorite;
      local.shelfIDs = [...remote.shelfIDs];
      local.hasThumbnail = remote.hasThumbnail;
      local.thumbnailBlobId = remote.thumbnailBlobId;
      local.metadataUpdatedAt = remote.metadataUpdatedAt;
      this.entityLastChangeId.set(key, changeId);
    }

    // Progress merge: §6.2 Causal Descent vs §6.3 Offline Divergence
    const meta = this._getBookMeta(remote.id);

    // If an open conflict is causally superseded by remote resolution (§6.2)
    if (meta.progressConflict) {
      const maxConflictRev = Math.max(
        meta.progressConflict.local.revision,
        meta.progressConflict.remote.revision
      );
      if (remote.progressBaseRevision >= maxConflictRev && remote.progressRevision > maxConflictRev) {
        meta.progressConflict = null;
        this._applyCausalProgress(local, remote, meta);
        return;
      }
    }

    // §6.2 Causal descent check
    if (
      !meta.hasLocalUnsyncedProgress &&
      remote.progressBaseRevision >= local.progressRevision &&
      remote.progressRevision > local.progressRevision
    ) {
      this._applyCausalProgress(local, remote, meta);
      return;
    }

    // §6.3 Concurrent divergence check
    if (remote.progressDeviceId !== this.deviceId) {
      const prePushDivergence =
        meta.hasLocalUnsyncedProgress &&
        (remote.progressRevision > meta.lastSyncedProgressRevision ||
          (remote.progressRevision === meta.lastSyncedProgressRevision && !progressEquals(local, remote)));

      const postPushRace =
        !meta.hasLocalUnsyncedProgress &&
        ((remote.progressBaseRevision < local.progressRevision &&
          (remote.progressRevision >= local.progressRevision ||
            remote.progressRevision > remote.progressBaseRevision)) ||
          (remote.progressRevision === local.progressRevision && !progressEquals(local, remote)));

      if (prePushDivergence || postPushRace) {
        if (progressEquals(local, remote)) {
          // Converge silently
          local.progressRevision = Math.max(local.progressRevision, remote.progressRevision);
          local.progressBaseRevision = Math.max(local.progressBaseRevision, remote.progressBaseRevision);
          meta.lastSyncedProgressRevision = Math.max(
            meta.lastSyncedProgressRevision,
            remote.progressRevision
          );
          return;
        }
        // Record persistent ProgressConflict without overwriting local reading position
        meta.progressConflict = {
          local: {
            currentPageIndex: local.currentPageIndex,
            currentChapterIndex: local.currentChapterIndex,
            chapterProgressFraction: local.chapterProgressFraction,
            progressPercent: computeProgressPercent(local),
            status: local.status,
            deviceId: local.progressDeviceId,
            deviceName: local.progressDeviceName,
            updatedAt: local.progressUpdatedAt,
            revision: local.progressRevision
          },
          remote: {
            currentPageIndex: remote.currentPageIndex,
            currentChapterIndex: remote.currentChapterIndex,
            chapterProgressFraction: remote.chapterProgressFraction,
            progressPercent: computeProgressPercent(remote),
            status: remote.status,
            deviceId: remote.progressDeviceId,
            deviceName: remote.progressDeviceName,
            updatedAt: remote.progressUpdatedAt,
            revision: remote.progressRevision
          }
        };
      }
    }
  }

  _applyCausalProgress(local, remote, meta) {
    if (!progressEquals(local, remote)) {
      meta.pendingRevertState = {
        previousPageIndex: local.currentPageIndex,
        previousChapterIndex: local.currentChapterIndex,
        previousChapterProgressFraction: local.chapterProgressFraction,
        previousStatus: local.status,
        remoteDeviceName: remote.progressDeviceName,
        appliedRemoteRevision: remote.progressRevision
      };
      local.currentPageIndex = remote.currentPageIndex;
      local.currentChapterIndex = remote.currentChapterIndex;
      local.chapterProgressFraction = remote.chapterProgressFraction;
      local.status = remote.status;
    }
    local.progressRevision = remote.progressRevision;
    local.progressBaseRevision = remote.progressBaseRevision;
    local.progressUpdatedAt = remote.progressUpdatedAt;
    local.progressDeviceId = remote.progressDeviceId;
    local.progressDeviceName = remote.progressDeviceName;
    meta.lastSyncedProgressRevision = remote.progressRevision;
  }
}

// ============================================================================
// Recursive Disk Audit Helper (Scenario 6)
// ============================================================================

async function listAllFilesRecursively(dir) {
  const results = [];
  const entries = await fsp.readdir(dir, { withFileTypes: true });
  for (const entry of entries) {
    const fullPath = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      results.push(...(await listAllFilesRecursively(fullPath)));
    } else if (entry.isFile()) {
      results.push(fullPath);
    }
  }
  return results;
}

// ============================================================================
// Main E2E Test Runner — All 6 Acceptance Scenarios
// ============================================================================

const tempDataDir = await fsp.mkdtemp(path.join(os.tmpdir(), "liseuse-e2e-"));
const accessToken = "tok_e2e_live_sync_verification_9f3a7c2e1b8d4065a1b2c3d4";
const syncSecretKey = "Liseuse-Été-2027-Clé-Secrète-E2E-Vault-9f3a7c2e!";

function makeServerConfig(dataDir) {
  return {
    port: 0,
    host: "127.0.0.1",
    dataDir,
    accessToken,
    maxBlobBytes: 536_870_912,
    maxChangesBodyBytes: 10_485_760,
    rateLimitWindowMs: 60_000,
    rateLimitMaxRequests: 10_000,
    orphanBlobGraceSeconds: 86_400,
    orphanGcIntervalMs: 0,
    trustProxy: false
  };
}

let serverHandle = createSyncServer(makeServerConfig(tempDataDir));
let liveServerUrl = "";

try {
  const addr = await serverHandle.listen();
  liveServerUrl = addr.url;

  // Verify /v1/health is live
  const healthRes = await fetch(`${liveServerUrl}/v1/health`);
  assert.equal(healthRes.status, 200);
  const healthJson = await healthRes.json();
  assert.deepEqual(healthJson, { status: "ok", protocolVersion: 1 });

  const deviceA = new SyncDeviceClient("iPhone de Robin", {
    appearanceMode: "light",
    readerTheme: "papier",
    fontSizePoints: 16,
    columns: 1,
    eyeProtectionEnabled: false
  });
  const deviceB = new SyncDeviceClient("PC Windows", {
    appearanceMode: "dark",
    readerTheme: "nuit",
    fontSizePoints: 22,
    columns: 2,
    eyeProtectionEnabled: true
  });

  // Distinct synthetic PDF & EPUB payloads with recognizable plaintext markers for Scenario 6 audit
  const pdfPlaintext = Buffer.from(
    "%PDF-1.7\n%LISEUSE-SECRET-PDF-CONTENT-LES-MISERABLES\n1 0 obj\n<< /Title (Les Miserables) >>\nendobj\n%%EOF\n",
    "utf8"
  );
  const epubPlaintext = Buffer.from(
    "PK\x03\x04LISEUSE-SECRET-EPUB-CONTENT-VOYAGE-AU-CENTRE-DE-LA-TERRE-JULES-VERNE",
    "utf8"
  );
  const pdfThumb = Buffer.from("PNG-THUMB-PDF-COVER-LES-MISERABLES", "utf8");
  const epubThumb = Buffer.from("PNG-THUMB-EPUB-COVER-VOYAGE-TERRE", "utf8");

  // --------------------------------------------------------------------------
  // SCENARIO 1 — First-time migration & pairing
  // --------------------------------------------------------------------------
  const shelfClassics = deviceA.addShelf("Classiques", 0);
  const shelfSummer = deviceA.addShelf("À lire cet été", 1);

  const pdfBook = deviceA.importBook({
    title: "Les Misérables",
    author: "Victor Hugo",
    format: "pdf",
    pageCount: 1200,
    plaintextBuf: pdfPlaintext,
    thumbnailBuf: pdfThumb,
    status: "reading",
    currentPageIndex: 20,
    isFavorite: true,
    shelfIDs: [shelfClassics.id]
  });

  const epubBook = deviceA.importBook({
    title: "Voyage au centre de la Terre",
    author: "Jules Verne",
    format: "epub",
    pageCount: 12,
    plaintextBuf: epubPlaintext,
    thumbnailBuf: epubThumb,
    status: "paused",
    currentChapterIndex: 1,
    chapterProgressFraction: 0.25,
    isFavorite: false,
    shelfIDs: [shelfClassics.id, shelfSummer.id]
  });

  const bmPdf = deviceA.addBookmark(pdfBook.id, {
    pageIndex: 20,
    excerpt: "Jean Valjean entre à Digne"
  });
  const bmEpub = deviceA.addBookmark(epubBook.id, {
    pageIndex: 1,
    chapterProgressFraction: 0.25,
    chapterTitle: "Chapitre 2 — Le parchemin",
    excerpt: "Arne Saknussemm"
  });

  const sessionPdf = deviceA.addReadingSession(pdfBook.id, 1800);
  const sessionEpub = deviceA.addReadingSession(epubBook.id, 950);

  // Device A initializes vault and migrates everything to live VPS
  await deviceA.initializeVault(liveServerUrl, accessToken, syncSecretKey);
  await deviceA.sync();

  // Device A generates pairing URI (using HTTPS canonical URL per §3), Device B parses & validates it
  const pairingUri = encodePairingUri({
    v: 1,
    serverUrl: "https://sync.liseuse.example/",
    accessToken,
    syncSecretKey
  });
  const parsedPairing = decodePairingUri(pairingUri);
  assert.equal(parsedPairing.serverUrl, "https://sync.liseuse.example");
  assert.equal(parsedPairing.accessToken, accessToken);
  assert.equal(parsedPairing.syncSecretKey, syncSecretKey);

  // Device B links using parsed credentials against live test server & pulls everything
  await deviceB.linkToVault(liveServerUrl, parsedPairing.accessToken, parsedPairing.syncSecretKey);
  await deviceB.sync();

  // Verify exact parity on Device B
  assert.equal(deviceB.shelves.size, 2);
  assert.equal(deviceB.shelves.get(shelfClassics.id)?.name, "Classiques");
  assert.equal(deviceB.shelves.get(shelfSummer.id)?.name, "À lire cet été");
  assert.equal(deviceB.books.size, 2);
  assert.equal(deviceB.books.get(pdfBook.id)?.status, "reading");
  assert.equal(deviceB.books.get(pdfBook.id)?.currentPageIndex, 20);
  assert.equal(deviceB.books.get(epubBook.id)?.status, "paused");
  assert.equal(deviceB.books.get(epubBook.id)?.currentChapterIndex, 1);
  assert.equal(deviceB.books.get(epubBook.id)?.chapterProgressFraction, 0.25);
  assert.deepEqual(deviceB.bookFiles.get(pdfBook.id), pdfPlaintext);
  assert.deepEqual(deviceB.bookFiles.get(epubBook.id), epubPlaintext);
  assert.equal(sha256Hex(deviceB.bookFiles.get(pdfBook.id)), pdfBook.sha256);
  assert.equal(sha256Hex(deviceB.bookFiles.get(epubBook.id)), epubBook.sha256);
  assert.deepEqual(deviceB.thumbnails.get(pdfBook.id), pdfThumb);
  assert.deepEqual(deviceB.thumbnails.get(epubBook.id), epubThumb);
  assert.equal(deviceB.bookmarks.size, 2);
  assert.equal(deviceB.bookmarks.get(bmPdf.id)?.excerpt, "Jean Valjean entre à Digne");
  assert.equal(deviceB.bookmarks.get(bmEpub.id)?.chapterTitle, "Chapitre 2 — Le parchemin");
  assert.equal(deviceB.sessions.size, 2);
  assert.equal(deviceB.sessions.get(sessionPdf.id)?.activeDurationSeconds, 1800);
  assert.equal(deviceB.sessions.get(sessionEpub.id)?.activeDurationSeconds, 950);
  // Local comfort prefs remain completely isolated
  assert.equal(deviceA.localPreferences.readerTheme, "papier");
  assert.equal(deviceB.localPreferences.readerTheme, "nuit");
  console.log("PASS: Scenario 1 — First-time migration, pairing URI, sentinel & exact parity");

  // --------------------------------------------------------------------------
  // SCENARIO 2 — Causal remote jump (forward & intentional backward) + "Revenir"
  // --------------------------------------------------------------------------
  // Device A reads EPUB forward to Chapter 4 (50%) and pushes
  deviceA.updateReadingProgress(epubBook.id, {
    currentChapterIndex: 4,
    chapterProgressFraction: 0.5,
    status: "reading"
  });
  await deviceA.sync();

  // Device B pulls -> jumps automatically to Chapter 4 (50%) and saves pendingRevertState
  await deviceB.sync();
  const bEpubAfterJump = deviceB.books.get(epubBook.id);
  const bEpubMeta = deviceB._getBookMeta(epubBook.id);
  assert.equal(bEpubAfterJump.currentChapterIndex, 4);
  assert.equal(bEpubAfterJump.chapterProgressFraction, 0.5);
  assert.equal(bEpubAfterJump.status, "reading");
  assert.ok(bEpubMeta.pendingRevertState, "Expected pendingRevertState after remote jump");
  assert.equal(bEpubMeta.pendingRevertState.remoteDeviceName, "iPhone de Robin");
  assert.equal(bEpubMeta.pendingRevertState.previousChapterIndex, 1);
  assert.equal(bEpubMeta.pendingRevertState.previousStatus, "paused");

  // Device B triggers "Revenir" -> bumps progressRevision = max + 1 and pushes
  const revBeforeRevenir = bEpubAfterJump.progressRevision;
  deviceB.triggerRevenir(epubBook.id);
  assert.equal(deviceB.books.get(epubBook.id).progressRevision, revBeforeRevenir + 1);
  assert.equal(deviceB.books.get(epubBook.id).progressBaseRevision, revBeforeRevenir);
  await deviceB.sync();

  // Device A pulls -> adopts the reverted position without jumping back
  await deviceA.sync();
  const aEpubAfterRevenir = deviceA.books.get(epubBook.id);
  assert.equal(aEpubAfterRevenir.currentChapterIndex, 1);
  assert.equal(aEpubAfterRevenir.chapterProgressFraction, 0.25);
  assert.equal(aEpubAfterRevenir.status, "paused");
  assert.equal(aEpubAfterRevenir.progressRevision, revBeforeRevenir + 1);

  // Intentional backward jump on PDF: advance to p. 120, sync to B, then jump backward p. 120 -> p. 10
  deviceA.updateReadingProgress(pdfBook.id, { currentPageIndex: 120, status: "reading" });
  await deviceA.sync();
  await deviceB.sync();
  assert.equal(deviceB.books.get(pdfBook.id).currentPageIndex, 120);

  deviceA.updateReadingProgress(pdfBook.id, { currentPageIndex: 10, status: "reading" });
  await deviceA.sync();
  await deviceB.sync();
  assert.equal(deviceB.books.get(pdfBook.id).currentPageIndex, 10);
  console.log('PASS: Scenario 2 — Causal remote jump, "Revenir" propagation & intentional backward jump');

  // --------------------------------------------------------------------------
  // SCENARIO 3 — Offline concurrent divergence & conflict resolution
  // --------------------------------------------------------------------------
  // Baseline both devices at PDF p. 20
  deviceA.updateReadingProgress(pdfBook.id, { currentPageIndex: 20, status: "reading" });
  await deviceA.sync();
  await deviceB.sync();
  const sharedRev = deviceA.books.get(pdfBook.id).progressRevision;
  assert.equal(deviceB.books.get(pdfBook.id).progressRevision, sharedRev);

  // Both go offline and edit independently
  deviceA.updateReadingProgress(pdfBook.id, { currentPageIndex: 45, status: "reading" });
  deviceB.updateReadingProgress(pdfBook.id, { currentPageIndex: 1199, status: "finished" });
  assert.equal(deviceA.books.get(pdfBook.id).progressRevision, sharedRev + 1);
  assert.equal(deviceA.books.get(pdfBook.id).progressBaseRevision, sharedRev);
  assert.equal(deviceB.books.get(pdfBook.id).progressRevision, sharedRev + 1);
  assert.equal(deviceB.books.get(pdfBook.id).progressBaseRevision, sharedRev);

  // Device A reconnects & pushes; Device B reconnects & pulls -> detects conflict
  await deviceA.sync();
  await deviceB.sync();

  const conflict = deviceB._getBookMeta(pdfBook.id).progressConflict;
  assert.ok(conflict, "Expected ProgressConflict on Device B after offline divergence");
  assert.equal(conflict.local.deviceName, "PC Windows");
  assert.equal(conflict.local.status, "finished");
  assert.equal(conflict.local.currentPageIndex, 1199);
  assert.equal(conflict.remote.deviceName, "iPhone de Robin");
  assert.equal(conflict.remote.status, "reading");
  assert.equal(conflict.remote.currentPageIndex, 45);
  // Local position must NOT have been overwritten prior to user choice
  assert.equal(deviceB.books.get(pdfBook.id).currentPageIndex, 1199);

  // User on Device B chooses Device A's entry (remote) -> bumps to sharedRev + 2 and converges both
  deviceB.resolveProgressConflict(pdfBook.id, "remote");
  assert.equal(deviceB.books.get(pdfBook.id).progressRevision, sharedRev + 2);
  assert.equal(deviceB.books.get(pdfBook.id).progressBaseRevision, sharedRev + 1);
  assert.equal(deviceB._getBookMeta(pdfBook.id).progressConflict, null);
  await deviceB.sync();

  await deviceA.sync();
  assert.equal(deviceA.books.get(pdfBook.id).currentPageIndex, 45);
  assert.equal(deviceA.books.get(pdfBook.id).status, "reading");
  assert.equal(deviceA.books.get(pdfBook.id).progressRevision, sharedRev + 2);
  assert.equal(deviceA.books.get(pdfBook.id).progressBaseRevision, sharedRev + 1);
  assert.equal(deviceA._getBookMeta(pdfBook.id).progressConflict, null);
  console.log("PASS: Scenario 3 — Offline concurrent divergence & conflict resolution convergence");

  // --------------------------------------------------------------------------
  // SCENARIO 4 — Eviction vs Supprimer partout + intentional duplicate ref-count + stats
  // --------------------------------------------------------------------------
  // Device B evicts PDF locally
  deviceB.evictBookLocally(pdfBook.id);
  assert.equal(deviceB.bookFiles.has(pdfBook.id), false);
  assert.equal(deviceB.books.has(pdfBook.id), true);
  assert.equal(deviceB.thumbnails.has(pdfBook.id), true);
  assert.equal(deviceB.evictedBookIDs.has(pdfBook.id), true);

  // Next sync on Device B must NOT re-download the evicted PDF
  await deviceB.sync();
  assert.equal(deviceB.bookFiles.has(pdfBook.id), false, "Evicted book must not auto-redownload");

  // On-demand fetch succeeds and clears evictedBookIDs
  const redownloaded = await deviceB.downloadEvictedBookOnDemand(pdfBook.id);
  assert.deepEqual(redownloaded, pdfPlaintext);
  assert.equal(deviceB.evictedBookIDs.has(pdfBook.id), false);
  assert.equal(deviceB.bookFiles.has(pdfBook.id), true);

  // Import intentional duplicate of the same PDF on Device A (same sha256 -> same blobId)
  const pdfDuplicate = deviceA.importBook({
    title: "Les Misérables (Édition annotée)",
    author: "Victor Hugo",
    format: "pdf",
    pageCount: 1200,
    plaintextBuf: pdfPlaintext,
    thumbnailBuf: null,
    status: "toRead",
    isIntentionalDuplicate: true
  });
  assert.equal(pdfDuplicate.blobId, pdfBook.blobId, "Intentional duplicate must share blobId");
  await deviceA.sync();
  await deviceB.sync();
  assert.equal(deviceB.books.has(pdfDuplicate.id), true);

  // Delete FIRST copy everywhere -> VPS blob MUST remain alive (HEAD 200)
  deviceA.deleteBookEverywhere(pdfBook.id);
  await deviceA.sync();

  const headAfterFirstDelete = await deviceA.apiFetch(`/v1/blobs/${pdfBook.blobId}`, {
    method: "HEAD"
  });
  assert.equal(
    headAfterFirstDelete.status,
    200,
    "Blob must stay alive (HEAD 200) while intentional duplicate still references it"
  );

  await deviceB.sync();
  assert.equal(deviceB.books.has(pdfBook.id), false);
  assert.equal(deviceB.books.has(pdfDuplicate.id), true);

  // Delete SECOND copy everywhere -> VPS blob MUST be deleted (HEAD 404)
  deviceA.deleteBookEverywhere(pdfDuplicate.id);
  await deviceA.sync();

  const headAfterSecondDelete = await deviceA.apiFetch(`/v1/blobs/${pdfBook.blobId}`, {
    method: "HEAD"
  });
  assert.equal(
    headAfterSecondDelete.status,
    404,
    "Blob must be deleted (HEAD 404) once ref count drops to 0"
  );

  await deviceB.sync();
  assert.equal(deviceB.books.has(pdfDuplicate.id), false);

  // ReadingSessions for deleted books MUST remain intact for global stats & streaks
  assert.equal(deviceA.sessions.has(sessionPdf.id), true);
  assert.equal(deviceB.sessions.has(sessionPdf.id), true);
  const totalSecondsA = [...deviceA.sessions.values()].reduce(
    (sum, s) => sum + s.activeDurationSeconds,
    0
  );
  const totalSecondsB = [...deviceB.sessions.values()].reduce(
    (sum, s) => sum + s.activeDurationSeconds,
    0
  );
  assert.equal(totalSecondsA, 2750);
  assert.equal(totalSecondsB, 2750);
  console.log(
    "PASS: Scenario 4 — Eviction, intentional duplicate ref-counted delete & ReadingSession preservation"
  );

  // --------------------------------------------------------------------------
  // SCENARIO 5 — Wrong-key rejection & VPS outage resilience across restart
  // --------------------------------------------------------------------------
  const deviceC = new SyncDeviceClient("Tablette Test");
  const localOnlyBook = deviceC.importBook({
    title: "Carnet Local",
    author: "Auteur Local",
    format: "pdf",
    pageCount: 10,
    plaintextBuf: Buffer.from("%PDF-1.4\n%LOCAL-ONLY-TEST\n%%EOF\n", "utf8")
  });

  await assert.rejects(
    () => deviceC.linkToVault(liveServerUrl, accessToken, "wrong-secret-key-definitely-invalid"),
    /Clé secrète incorrecte/
  );
  // Zero mutation to Device C's local library on wrong key
  assert.equal(deviceC.books.size, 1);
  assert.equal(deviceC.books.has(localOnlyBook.id), true);
  assert.equal(deviceC.keys, null);

  // Simulate VPS outage by closing the live sync-server
  await serverHandle.close();

  // Device B creates offline changes while VPS is down
  const offlineBookmark = deviceB.addBookmark(epubBook.id, {
    pageIndex: 3,
    chapterProgressFraction: 0.75,
    chapterTitle: "Chapitre 4 — Hors ligne",
    excerpt: "Note prise pendant la panne VPS"
  });
  const offlineSession = deviceB.addReadingSession(epubBook.id, 600);

  // Attempting to sync while offline fails cleanly without losing queued mutations
  await assert.rejects(() => deviceB.sync());
  assert.ok(deviceB.pendingMutations.length >= 2, "Offline mutations must remain queued");

  // Restart live sync-server on the EXACT same DATA_DIR (proving SQLite + blob durability)
  serverHandle = createSyncServer(makeServerConfig(tempDataDir));
  const restartedAddr = await serverHandle.listen();
  liveServerUrl = restartedAddr.url;
  deviceA.baseUrl = liveServerUrl;
  deviceB.baseUrl = liveServerUrl;

  // Device B flushes queued offline changes cleanly; Device A receives them
  await deviceB.sync();
  await deviceA.sync();
  assert.equal(deviceA.bookmarks.get(offlineBookmark.id)?.excerpt, "Note prise pendant la panne VPS");
  assert.equal(deviceA.sessions.get(offlineSession.id)?.activeDurationSeconds, 600);

  // Fresh Device C replay with the CORRECT key reconstructs the converged vault
  const deviceCFresh = new SyncDeviceClient("Nouveau PC");
  await deviceCFresh.linkToVault(liveServerUrl, accessToken, syncSecretKey);
  await deviceCFresh.sync();
  assert.equal(deviceCFresh.books.size, 1); // Only EPUB remains active
  assert.equal(deviceCFresh.books.has(epubBook.id), true);
  assert.equal(deviceCFresh.books.has(pdfBook.id), false);
  assert.equal(deviceCFresh.bookmarks.has(offlineBookmark.id), true);
  assert.equal(deviceCFresh.sessions.size, 3);
  console.log("PASS: Scenario 5 — Wrong-key rejection, VPS outage durability & fresh replay");

  // --------------------------------------------------------------------------
  // SCENARIO 6 — Zero-plaintext VPS disk audit
  // --------------------------------------------------------------------------
  // Close server cleanly so WAL is checkpointed/readable and scan every byte on disk
  await serverHandle.close();

  const allFiles = await listAllFilesRecursively(tempDataDir);
  assert.ok(allFiles.length >= 2, `Expected SQLite DB + blob files under ${tempDataDir}`);

  const forbiddenPlaintexts = [
    "Les Misérables",
    "Les Miserables",
    "Victor Hugo",
    "Voyage au centre de la Terre",
    "Jules Verne",
    "Classiques",
    "À lire cet été",
    "Jean Valjean",
    "Arne Saknussemm",
    "Note prise pendant la panne VPS",
    "LISEUSE-SECRET-PDF-CONTENT",
    "LISEUSE-SECRET-EPUB-CONTENT",
    "%PDF-1.7",
    pdfBook.sha256,
    epubBook.sha256,
    syncSecretKey
  ];

  for (const filePath of allFiles) {
    const rawBuf = await fsp.readFile(filePath);
    const rawUtf8Lower = rawBuf.toString("utf8").toLowerCase();
    for (const secret of forbiddenPlaintexts) {
      assert.equal(
        rawBuf.includes(Buffer.from(secret, "utf8")),
        false,
        `Plaintext leak detected (exact bytes) of "${secret}" in ${path.relative(tempDataDir, filePath)}`
      );
      assert.equal(
        rawUtf8Lower.includes(secret.toLowerCase()),
        false,
        `Plaintext leak detected (case-insensitive) of "${secret}" in ${path.relative(tempDataDir, filePath)}`
      );
    }
  }
  console.log(
    `PASS: Scenario 6 — Zero-plaintext VPS disk audit (${allFiles.length} files scanned under DATA_DIR)`
  );
  console.log("\nAll 6 cross-system E2E sync verification scenarios passed.");
} finally {
  await serverHandle.close().catch(() => {});
  await fsp.rm(tempDataDir, { recursive: true, force: true }).catch(() => {});
}
