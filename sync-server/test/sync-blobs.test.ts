import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, it } from "node:test";
import type { SyncServerConfig } from "../src/config.js";
import { createSyncServer, type SyncServerHandle, type SyncServerOptions } from "../src/server.js";

const TOKEN = "s".repeat(48);
const AUTH = { Authorization: `Bearer ${TOKEN}` };

function sha256Hex(buf: Buffer): string {
  return crypto.createHash("sha256").update(buf).digest("hex");
}

function makeChange(overrides: Record<string, unknown> = {}) {
  return {
    changeId: crypto.randomUUID(),
    deviceId: crypto.randomUUID(),
    entityType: "book",
    entityId: crypto.randomUUID(),
    ciphertextBase64: crypto.randomBytes(48).toString("base64"),
    ...overrides
  };
}

describe("changes, blobs, reference counting, concurrency, and orphan GC", () => {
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

  async function startInitializedServer(
    overrides: Partial<SyncServerConfig> = {},
    options: SyncServerOptions = {}
  ) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "liseuse-sync-blobs-"));
    tempDirs.push(dir);
    const handle = createSyncServer(
      {
        port: 0,
        host: "127.0.0.1",
        dataDir: dir,
        accessToken: TOKEN,
        maxBlobBytes: 1024 * 1024,
        maxChangesBodyBytes: 1024 * 1024,
        rateLimitWindowMs: 60_000,
        rateLimitMaxRequests: 1000,
        orphanBlobGraceSeconds: 3600,
        orphanGcIntervalMs: 0,
        trustProxy: false,
        ...overrides
      },
      options
    );
    handles.push(handle);
    const addr = await handle.listen();

    const putVault = await fetch(`${addr.url}/v1/vault`, {
      method: "PUT",
      headers: { ...AUTH, "Content-Type": "application/json" },
      body: JSON.stringify({
        protocolVersion: 1,
        vaultId: crypto.randomUUID(),
        vaultSaltBase64: crypto.randomBytes(32).toString("base64"),
        kdf: { algorithm: "pbkdf2-hmac-sha256", iterations: 600_000, dkLen: 32 },
        sentinelCiphertextBase64: crypto.randomBytes(40).toString("base64")
      })
    });
    assert.equal(putVault.status, 201);

    return { handle, url: addr.url, host: addr.host, port: addr.port, dir };
  }

  it("validates blob checksum, min size, max size (413), HEAD/GET, and temp cleanup", async () => {
    const { url, host, port, dir } = await startInitializedServer({ maxBlobBytes: 256 });
    const blobId = crypto.randomBytes(32).toString("hex");
    const payload = crypto.randomBytes(128);
    const digest = sha256Hex(payload);

    // Mismatched X-Blob-Sha256 -> 400 checksum_mismatch
    const mismatchRes = await fetch(`${url}/v1/blobs/${blobId}`, {
      method: "PUT",
      headers: {
        ...AUTH,
        "Content-Type": "application/octet-stream",
        "X-Blob-Sha256": "0".repeat(64)
      },
      body: payload
    });
    assert.equal(mismatchRes.status, 400);
    assert.equal(((await mismatchRes.json()) as { error: string }).error, "checksum_mismatch");

    // Too small (< 28 bytes) -> 400
    const tinyRes = await fetch(`${url}/v1/blobs/${blobId}`, {
      method: "PUT",
      headers: { ...AUTH, "Content-Type": "application/octet-stream" },
      body: crypto.randomBytes(27)
    });
    assert.equal(tinyRes.status, 400);

    // Oversize (> 256 bytes) with explicit Content-Length -> 413
    const oversizeRes = await fetch(`${url}/v1/blobs/${blobId}`, {
      method: "PUT",
      headers: { ...AUTH, "Content-Type": "application/octet-stream" },
      body: crypto.randomBytes(300)
    });
    assert.equal(oversizeRes.status, 413);
    assert.equal(((await oversizeRes.json()) as { error: string }).error, "payload_too_large");

    // Oversize chunked upload (no Content-Length) -> 413 and cleans temp file
    const chunkedStatus = await new Promise<number>((resolve, reject) => {
      const req = http.request(
        {
          hostname: host,
          port,
          path: `/v1/blobs/${blobId}`,
          method: "PUT",
          headers: {
            ...AUTH,
            "Content-Type": "application/octet-stream",
            "Transfer-Encoding": "chunked"
          }
        },
        (res) => {
          res.resume();
          resolve(res.statusCode ?? 0);
        }
      );
      req.on("error", (err) => {
        // Ignore ECONNRESET if server closes early after sending 413
        if ((err as NodeJS.ErrnoException).code !== "ECONNRESET") {
          reject(err);
        }
      });
      req.write(crypto.randomBytes(200));
      req.write(crypto.randomBytes(200));
      req.end();
    });
    assert.equal(chunkedStatus, 413);
    assert.deepEqual(fs.readdirSync(path.join(dir, "tmp")), []);

    // Valid PUT -> 200
    const okPut = await fetch(`${url}/v1/blobs/${blobId}`, {
      method: "PUT",
      headers: {
        ...AUTH,
        "Content-Type": "application/octet-stream",
        "X-Blob-Sha256": digest
      },
      body: payload
    });
    assert.equal(okPut.status, 200);
    assert.deepEqual(await okPut.json(), {
      blobId,
      sizeBytes: payload.length,
      ciphertextSha256: digest
    });

    // HEAD -> 200 with Content-Length and X-Blob-Sha256
    const headRes = await fetch(`${url}/v1/blobs/${blobId}`, {
      method: "HEAD",
      headers: AUTH
    });
    assert.equal(headRes.status, 200);
    assert.equal(headRes.headers.get("content-length"), String(payload.length));
    assert.equal(headRes.headers.get("x-blob-sha256"), digest);
    assert.equal((await headRes.arrayBuffer()).byteLength, 0);

    // GET -> 200 with exact bytes
    const getRes = await fetch(`${url}/v1/blobs/${blobId}`, { headers: AUTH });
    assert.equal(getRes.status, 200);
    assert.equal(getRes.headers.get("x-blob-sha256"), digest);
    const downloaded = Buffer.from(await getRes.arrayBuffer());
    assert.deepEqual(downloaded, payload);
  });

  it("rolls back entire POST /v1/changes batch on 409 missing_blob and supports idempotent replay & pagination", async () => {
    const { url } = await startInitializedServer();
    const existingBlob = crypto.randomBytes(32).toString("hex");
    const missingBlob1 = crypto.randomBytes(32).toString("hex");
    const missingBlob2 = crypto.randomBytes(32).toString("hex");

    const putBlob = await fetch(`${url}/v1/blobs/${existingBlob}`, {
      method: "PUT",
      headers: { ...AUTH, "Content-Type": "application/octet-stream" },
      body: crypto.randomBytes(64)
    });
    assert.equal(putBlob.status, 200);

    // Batch where first change is valid but second references missing blobs -> 409 and full rollback
    const firstChange = makeChange({ blobRefsAdd: [existingBlob] });
    const secondChange = makeChange({ blobRefsAdd: [missingBlob1, missingBlob2] });

    const missingRes = await fetch(`${url}/v1/changes`, {
      method: "POST",
      headers: { ...AUTH, "Content-Type": "application/json" },
      body: JSON.stringify({ changes: [firstChange, secondChange] })
    });
    assert.equal(missingRes.status, 409);
    const missingBody = (await missingRes.json()) as {
      error: string;
      missingBlobIds: string[];
    };
    assert.equal(missingBody.error, "missing_blob");
    assert.deepEqual(missingBody.missingBlobIds.sort(), [missingBlob1, missingBlob2].sort());

    // Confirm nothing was committed
    const emptyPull = (await (
      await fetch(`${url}/v1/changes`, { headers: AUTH })
    ).json()) as { changes: unknown[]; latestSeq: number; hasMore: boolean };
    assert.deepEqual(emptyPull, { changes: [], latestSeq: 0, hasMore: false });

    // Upload 5 valid changes and verify idempotency + pagination
    const batch = [
      firstChange,
      makeChange(),
      makeChange(),
      makeChange(),
      makeChange()
    ];
    const post1 = await fetch(`${url}/v1/changes`, {
      method: "POST",
      headers: { ...AUTH, "Content-Type": "application/json" },
      body: JSON.stringify({ changes: batch })
    });
    assert.equal(post1.status, 200);
    const body1 = (await post1.json()) as {
      accepted: Array<{ changeId: string; seq: number }>;
      latestSeq: number;
    };
    assert.equal(body1.latestSeq, 5);
    assert.deepEqual(
      body1.accepted.map((a) => a.seq),
      [1, 2, 3, 4, 5]
    );

    // Replay firstChange -> returns original seq 1 without duplicating rows
    const replay = await fetch(`${url}/v1/changes`, {
      method: "POST",
      headers: { ...AUTH, "Content-Type": "application/json" },
      body: JSON.stringify({ changes: [firstChange] })
    });
    assert.equal(replay.status, 200);
    const replayBody = (await replay.json()) as {
      accepted: Array<{ changeId: string; seq: number }>;
      latestSeq: number;
    };
    assert.deepEqual(replayBody, {
      accepted: [{ changeId: firstChange.changeId, seq: 1 }],
      latestSeq: 5
    });

    // Pagination: since=0&limit=2 -> 2 items, hasMore=true
    const p1 = (await (
      await fetch(`${url}/v1/changes?since=0&limit=2`, { headers: AUTH })
    ).json()) as { changes: Array<{ seq: number }>; latestSeq: number; hasMore: boolean };
    assert.deepEqual(
      p1.changes.map((c) => c.seq),
      [1, 2]
    );
    assert.equal(p1.hasMore, true);
    assert.equal(p1.latestSeq, 5);

    const p2 = (await (
      await fetch(`${url}/v1/changes?since=2&limit=2`, { headers: AUTH })
    ).json()) as { changes: Array<{ seq: number }>; latestSeq: number; hasMore: boolean };
    assert.deepEqual(
      p2.changes.map((c) => c.seq),
      [3, 4]
    );
    assert.equal(p2.hasMore, true);

    const p3 = (await (
      await fetch(`${url}/v1/changes?since=4&limit=2`, { headers: AUTH })
    ).json()) as { changes: Array<{ seq: number }>; latestSeq: number; hasMore: boolean };
    assert.deepEqual(
      p3.changes.map((c) => c.seq),
      [5]
    );
    assert.equal(p3.hasMore, false);
  });

  it("reference counts shared blobs across intentional duplicate books and deletes only at refcount 0", async () => {
    const { url, dir } = await startInitializedServer();
    const sharedBlobId = crypto.randomBytes(32).toString("hex");
    const blobBytes = crypto.randomBytes(96);

    assert.equal(
      (
        await fetch(`${url}/v1/blobs/${sharedBlobId}`, {
          method: "PUT",
          headers: { ...AUTH, "Content-Type": "application/octet-stream" },
          body: blobBytes
        })
      ).status,
      200
    );

    const bookA = crypto.randomUUID();
    const bookB = crypto.randomUUID();
    const addBookA = makeChange({ entityId: bookA, blobRefsAdd: [sharedBlobId] });
    const addBookB = makeChange({ entityId: bookB, blobRefsAdd: [sharedBlobId] });

    assert.equal(
      (
        await fetch(`${url}/v1/changes`, {
          method: "POST",
          headers: { ...AUTH, "Content-Type": "application/json" },
          body: JSON.stringify({ changes: [addBookA, addBookB] })
        })
      ).status,
      200
    );

    // Delete bookA -> refcount drops from 2 to 1; blob stays accessible
    const delBookA = makeChange({ entityId: bookA, blobRefsRemove: [sharedBlobId] });
    assert.equal(
      (
        await fetch(`${url}/v1/changes`, {
          method: "POST",
          headers: { ...AUTH, "Content-Type": "application/json" },
          body: JSON.stringify({ changes: [delBookA] })
        })
      ).status,
      200
    );
    assert.equal((await fetch(`${url}/v1/blobs/${sharedBlobId}`, { headers: AUTH })).status, 200);

    // Replaying addBookA (idempotent!) must NOT re-add bookA's reference
    assert.equal(
      (
        await fetch(`${url}/v1/changes`, {
          method: "POST",
          headers: { ...AUTH, "Content-Type": "application/json" },
          body: JSON.stringify({ changes: [addBookA] })
        })
      ).status,
      200
    );

    // Delete bookB -> refcount drops from 1 to 0; blob is deleted from DB and disk
    const delBookB = makeChange({ entityId: bookB, blobRefsRemove: [sharedBlobId] });
    assert.equal(
      (
        await fetch(`${url}/v1/changes`, {
          method: "POST",
          headers: { ...AUTH, "Content-Type": "application/json" },
          body: JSON.stringify({ changes: [delBookB] })
        })
      ).status,
      200
    );

    assert.equal((await fetch(`${url}/v1/blobs/${sharedBlobId}`, { headers: AUTH })).status, 404);
    assert.equal(
      (await fetch(`${url}/v1/blobs/${sharedBlobId}`, { method: "HEAD", headers: AUTH })).status,
      404
    );
    const diskPath = path.join(dir, "blobs", sharedBlobId.slice(0, 2), `${sharedBlobId}.bin`);
    assert.equal(fs.existsSync(diskPath), false);
  });

  it("prevents concurrent PUT from being unlinked by zero-ref cleanup via per-blobId generation lock", async () => {
    const blobId = crypto.randomBytes(32).toString("hex");
    const oldBytes = Buffer.concat([Buffer.from("OLD-BLOB-CONTENT-"), crypto.randomBytes(64)]);
    const newBytes = Buffer.concat([Buffer.from("NEW-BLOB-CONTENT-"), crypto.randomBytes(80)]);
    const newDigest = sha256Hex(newBytes);

    let hookTriggered = false;
    let serverUrl = "";

    const { url, dir } = await startInitializedServer(
      {},
      {
        onBeforeZeroRefCleanup: async (candidateBlobId, expectedGeneration) => {
          if (candidateBlobId === blobId && !hookTriggered) {
            hookTriggered = true;
            assert.equal(expectedGeneration, 1);
            // Concurrent PUT arrives after POST /v1/changes committed refcount=0 (gen=1),
            // bumping generation to 2 and replacing the file on disk before cleanup runs!
            const concurrentPut = await fetch(`${serverUrl}/v1/blobs/${blobId}`, {
              method: "PUT",
              headers: {
                ...AUTH,
                "Content-Type": "application/octet-stream",
                "X-Blob-Sha256": newDigest
              },
              body: newBytes
            });
            assert.equal(concurrentPut.status, 200);
          }
        }
      }
    );
    serverUrl = url;

    // 1. Initial upload (generation = 1)
    assert.equal(
      (
        await fetch(`${url}/v1/blobs/${blobId}`, {
          method: "PUT",
          headers: { ...AUTH, "Content-Type": "application/octet-stream" },
          body: oldBytes
        })
      ).status,
      200
    );

    // 2. Attach reference from book1
    const bookId = crypto.randomUUID();
    assert.equal(
      (
        await fetch(`${url}/v1/changes`, {
          method: "POST",
          headers: { ...AUTH, "Content-Type": "application/json" },
          body: JSON.stringify({
            changes: [makeChange({ entityId: bookId, blobRefsAdd: [blobId] })]
          })
        })
      ).status,
      200
    );

    // 3. Remove reference from book1 -> triggers hook which runs concurrent PUT (gen=2)
    assert.equal(
      (
        await fetch(`${url}/v1/changes`, {
          method: "POST",
          headers: { ...AUTH, "Content-Type": "application/json" },
          body: JSON.stringify({
            changes: [makeChange({ entityId: bookId, blobRefsRemove: [blobId] })]
          })
        })
      ).status,
      200
    );
    assert.equal(hookTriggered, true);

    // 4. Newly uploaded blob (gen=2) MUST survive intact on disk and via GET!
    const getRes = await fetch(`${url}/v1/blobs/${blobId}`, { headers: AUTH });
    assert.equal(getRes.status, 200);
    assert.equal(getRes.headers.get("x-blob-sha256"), newDigest);
    assert.deepEqual(Buffer.from(await getRes.arrayBuffer()), newBytes);
    const diskPath = path.join(dir, "blobs", blobId.slice(0, 2), `${blobId}.bin`);
    assert.equal(fs.existsSync(diskPath), true);
  });

  it("cleans up unreferenced orphan blobs only after ORPHAN_BLOB_GRACE_SECONDS", async () => {
    const { handle, url, dir } = await startInitializedServer({ orphanBlobGraceSeconds: 60 });
    const orphanBlobId = crypto.randomBytes(32).toString("hex");
    const referencedBlobId = crypto.randomBytes(32).toString("hex");

    for (const id of [orphanBlobId, referencedBlobId]) {
      assert.equal(
        (
          await fetch(`${url}/v1/blobs/${id}`, {
            method: "PUT",
            headers: { ...AUTH, "Content-Type": "application/octet-stream" },
            body: crypto.randomBytes(48)
          })
        ).status,
        200
      );
    }

    // Reference only referencedBlobId
    assert.equal(
      (
        await fetch(`${url}/v1/changes`, {
          method: "POST",
          headers: { ...AUTH, "Content-Type": "application/json" },
          body: JSON.stringify({
            changes: [makeChange({ blobRefsAdd: [referencedBlobId] })]
          })
        })
      ).status,
      200
    );

    // Immediately running GC does not delete orphan before grace period
    const removedEarly = await handle.cleanupOrphanBlobs(Date.now());
    assert.deepEqual(removedEarly, []);
    assert.equal((await fetch(`${url}/v1/blobs/${orphanBlobId}`, { headers: AUTH })).status, 200);

    // After grace period elapses, orphan is deleted while referenced blob stays intact
    const removedLate = await handle.cleanupOrphanBlobs(Date.now() + 65_000);
    assert.deepEqual(removedLate, [orphanBlobId]);
    assert.equal((await fetch(`${url}/v1/blobs/${orphanBlobId}`, { headers: AUTH })).status, 404);
    assert.equal(
      fs.existsSync(path.join(dir, "blobs", orphanBlobId.slice(0, 2), `${orphanBlobId}.bin`)),
      false
    );
    assert.equal(
      (await fetch(`${url}/v1/blobs/${referencedBlobId}`, { headers: AUTH })).status,
      200
    );
  });

  it("preserves shared blob during single-batch canonical merge (add W then remove L) and rejects oversize POST /v1/changes (413)", async () => {
    const { url } = await startInitializedServer({ maxChangesBodyBytes: 2048 });
    const blobId = crypto.randomBytes(32).toString("hex");
    assert.equal(
      (
        await fetch(`${url}/v1/blobs/${blobId}`, {
          method: "PUT",
          headers: { ...AUTH, "Content-Type": "application/octet-stream" },
          body: crypto.randomBytes(64)
        })
      ).status,
      200
    );

    const winnerBookId = crypto.randomUUID();
    const loserBookId = crypto.randomUUID();

    // Initially only loser references blobId
    assert.equal(
      (
        await fetch(`${url}/v1/changes`, {
          method: "POST",
          headers: { ...AUTH, "Content-Type": "application/json" },
          body: JSON.stringify({
            changes: [makeChange({ entityId: loserBookId, blobRefsAdd: [blobId] })]
          })
        })
      ).status,
      200
    );

    // Single atomic merge batch: add winner ref, then remove loser ref -> refcount stays 1
    assert.equal(
      (
        await fetch(`${url}/v1/changes`, {
          method: "POST",
          headers: { ...AUTH, "Content-Type": "application/json" },
          body: JSON.stringify({
            changes: [
              makeChange({ entityId: winnerBookId, blobRefsAdd: [blobId] }),
              makeChange({ entityId: loserBookId, blobRefsRemove: [blobId] })
            ]
          })
        })
      ).status,
      200
    );
    assert.equal((await fetch(`${url}/v1/blobs/${blobId}`, { headers: AUTH })).status, 200);

    // Oversize POST /v1/changes body -> 413 payload_too_large
    const hugeChange = makeChange({
      ciphertextBase64: crypto.randomBytes(3000).toString("base64")
    });
    const oversizeRes = await fetch(`${url}/v1/changes`, {
      method: "POST",
      headers: { ...AUTH, "Content-Type": "application/json" },
      body: JSON.stringify({ changes: [hugeChange] })
    });
    assert.equal(oversizeRes.status, 413);
    assert.equal(((await oversizeRes.json()) as { error: string }).error, "payload_too_large");
  });

  it("leaves zero .tmp files after first-chunk oversize 413 and aborted mid-upload socket", async () => {
    const { host, port, dir } = await startInitializedServer({ maxBlobBytes: 256 });
    const tmpDir = path.join(dir, "tmp");

    // 1. Chunked PUT whose very first chunk exceeds maxBlobBytes -> 413 and zero leftover .tmp files
    const oversizeBlobId = crypto.randomBytes(32).toString("hex");
    const firstChunkStatus = await new Promise<number>((resolve, reject) => {
      const req = http.request(
        {
          hostname: host,
          port,
          path: `/v1/blobs/${oversizeBlobId}`,
          method: "PUT",
          headers: {
            ...AUTH,
            "Content-Type": "application/octet-stream",
            "Transfer-Encoding": "chunked"
          }
        },
        (res) => {
          res.resume();
          resolve(res.statusCode ?? 0);
        }
      );
      req.on("error", (err) => {
        if ((err as NodeJS.ErrnoException).code !== "ECONNRESET") {
          reject(err);
        }
      });
      req.write(crypto.randomBytes(512));
      req.end();
    });
    assert.equal(firstChunkStatus, 413);
    assert.deepEqual(fs.readdirSync(tmpDir), []);

    // 2. Aborted mid-upload client socket -> zero leftover .tmp files
    const abortedBlobId = crypto.randomBytes(32).toString("hex");
    const abortReq = http.request({
      hostname: host,
      port,
      path: `/v1/blobs/${abortedBlobId}`,
      method: "PUT",
      headers: {
        ...AUTH,
        "Content-Type": "application/octet-stream",
        "Content-Length": "256"
      }
    });
    abortReq.on("error", () => {
      // Expected when client destroys the socket mid-upload
    });
    abortReq.write(crypto.randomBytes(64));

    // Wait until the server has created the temp file mid-upload
    const waitForCondition = async (predicate: () => boolean, timeoutMs = 2000): Promise<void> => {
      const deadline = Date.now() + timeoutMs;
      while (!predicate() && Date.now() < deadline) {
        await new Promise((r) => setTimeout(r, 10));
      }
    };

    await waitForCondition(() => fs.readdirSync(tmpDir).length > 0);
    assert.equal(fs.readdirSync(tmpDir).length, 1);

    // Abort client socket mid-upload
    abortReq.destroy();

    await waitForCondition(() => fs.readdirSync(tmpDir).length === 0);
    assert.deepEqual(fs.readdirSync(tmpDir), []);
  });
});
