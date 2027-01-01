import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, it } from "node:test";
import { fileURLToPath } from "node:url";
import { createSyncServer, type SyncServerHandle } from "../src/server.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const GOLDEN_VECTORS_PATH = path.resolve(
  __dirname,
  "..",
  "..",
  "..",
  "sync-protocol",
  "test-vectors",
  "crypto-v1.json"
);

const TOKEN = "z".repeat(48);
const AUTH = { Authorization: `Bearer ${TOKEN}` };

function listAllFilesRecursive(rootDir: string): string[] {
  const results: string[] = [];
  for (const entry of fs.readdirSync(rootDir, { withFileTypes: true })) {
    const full = path.join(rootDir, entry.name);
    if (entry.isDirectory()) {
      results.push(...listAllFilesRecursive(full));
    } else if (entry.isFile()) {
      results.push(full);
    }
  }
  return results;
}

describe("zero-knowledge disk audit with golden E2EE vectors", () => {
  const handles: SyncServerHandle[] = [];
  const tempDirs: string[] = [];

  afterEach(async () => {
    while (handles.length > 0) {
      await handles.pop()!.close();
    }
    while (tempDirs.length > 0) {
      fs.rmSync(tempDirs.pop()!, { recursive: true, force: true });
    }
  });

  it("never persists plaintext title, author, PDF header, book SHA-256, or secret anywhere under DATA_DIR", async () => {
    const vectors = JSON.parse(fs.readFileSync(GOLDEN_VECTORS_PATH, "utf8")) as {
      inputs: {
        syncSecretKey: string;
        vaultSaltBase64: string;
      };
      aead: {
        sentinel: { combinedBase64: string };
        record: {
          entityType: string;
          entityId: string;
          changeId: string;
          plaintextUtf8: string;
          combinedBase64: string;
        };
        blob: {
          blobId: string;
          plaintextUtf8: string;
          plaintextSha256Hex: string;
          combinedHex: string;
          combinedSha256Hex: string;
        };
      };
    };

    // Sanity check that the golden vectors really contain the plaintext secrets we're auditing against
    assert.ok(vectors.aead.record.plaintextUtf8.includes("Les Misérables"));
    assert.ok(vectors.aead.record.plaintextUtf8.includes("Victor Hugo"));
    assert.ok(vectors.aead.blob.plaintextUtf8.includes("%PDF-1.4"));

    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "liseuse-sync-zk-"));
    tempDirs.push(dir);
    const handle = createSyncServer({
      port: 0,
      host: "127.0.0.1",
      dataDir: dir,
      accessToken: TOKEN,
      maxBlobBytes: 1024 * 1024,
      maxChangesBodyBytes: 1024 * 1024,
      rateLimitWindowMs: 60_000,
      rateLimitMaxRequests: 200,
      orphanBlobGraceSeconds: 86_400,
      orphanGcIntervalMs: 0,
      trustProxy: false
    });
    handles.push(handle);
    const { url } = await handle.listen();

    // 1. Initialize vault with golden sentinel ciphertext
    const vaultRes = await fetch(`${url}/v1/vault`, {
      method: "PUT",
      headers: { ...AUTH, "Content-Type": "application/json" },
      body: JSON.stringify({
        protocolVersion: 1,
        vaultId: "550e8400-e29b-41d4-a716-446655440000",
        vaultSaltBase64: vectors.inputs.vaultSaltBase64,
        kdf: {
          algorithm: "pbkdf2-hmac-sha256",
          iterations: 600_000,
          dkLen: 32
        },
        sentinelCiphertextBase64: vectors.aead.sentinel.combinedBase64
      })
    });
    assert.equal(vaultRes.status, 201);

    // 2. Upload golden encrypted book blob
    const blobCombined = Buffer.from(vectors.aead.blob.combinedHex, "hex");
    const blobRes = await fetch(`${url}/v1/blobs/${vectors.aead.blob.blobId}`, {
      method: "PUT",
      headers: {
        ...AUTH,
        "Content-Type": "application/octet-stream",
        "X-Blob-Sha256": vectors.aead.blob.combinedSha256Hex
      },
      body: blobCombined
    });
    assert.equal(blobRes.status, 200);

    // 3. Post golden encrypted BookSyncRecord change
    const changeRes = await fetch(`${url}/v1/changes`, {
      method: "POST",
      headers: { ...AUTH, "Content-Type": "application/json" },
      body: JSON.stringify({
        changes: [
          {
            changeId: vectors.aead.record.changeId,
            deviceId: "99999999-8888-4777-8666-555555555555",
            entityType: vectors.aead.record.entityType,
            entityId: vectors.aead.record.entityId,
            ciphertextBase64: vectors.aead.record.combinedBase64,
            blobRefsAdd: [vectors.aead.blob.blobId]
          }
        ]
      })
    });
    assert.equal(changeRes.status, 200);

    // Verify exact sharded blob storage path and raw ciphertext bytes on disk
    const expectedBlobPath = path.join(
      dir,
      "blobs",
      vectors.aead.blob.blobId.slice(0, 2),
      `${vectors.aead.blob.blobId}.bin`
    );
    assert.equal(fs.existsSync(expectedBlobPath), true);
    assert.deepEqual(fs.readFileSync(expectedBlobPath), blobCombined);

    const forbiddenNeedles: Array<{ label: string; needle: Buffer }> = [
      { label: "title UTF-8", needle: Buffer.from("Les Misérables", "utf8") },
      { label: "title ASCII fragment", needle: Buffer.from("Misérables", "utf8") },
      { label: "author UTF-8", needle: Buffer.from("Victor Hugo", "utf8") },
      { label: "device name UTF-8", needle: Buffer.from("iPhone de Robin", "utf8") },
      { label: "PDF header", needle: Buffer.from("%PDF-1.4", "utf8") },
      { label: "PDF golden marker", needle: Buffer.from("Liseuse-E2EE-Golden-Vector", "utf8") },
      {
        label: "plaintext book SHA-256 hex",
        needle: Buffer.from(vectors.aead.blob.plaintextSha256Hex, "utf8")
      },
      {
        label: "plaintext book SHA-256 raw bytes",
        needle: Buffer.from(vectors.aead.blob.plaintextSha256Hex, "hex")
      },
      { label: "sentinel magic", needle: Buffer.from("liseuse-sync-vault-v1", "utf8") },
      { label: "syncSecretKey", needle: Buffer.from(vectors.inputs.syncSecretKey, "utf8") }
    ];

    const assertZeroPlaintextOnDisk = () => {
      const files = listAllFilesRecursive(dir);
      assert.ok(files.length >= 2, "Expected at least SQLite DB and blob file on disk");
      for (const filePath of files) {
        const content = fs.readFileSync(filePath);
        for (const { label, needle } of forbiddenNeedles) {
          assert.equal(
            content.includes(needle),
            false,
            `Found forbidden plaintext (${label}) in ${filePath}`
          );
        }
      }
    };

    // Audit while server is running (includes active SQLite WAL/SHM + DB + blob file)
    assertZeroPlaintextOnDisk();

    // Close server (checkpoints WAL into sync.db) and audit again
    await handle.close();
    handles.pop();
    assertZeroPlaintextOnDisk();
  });
});
