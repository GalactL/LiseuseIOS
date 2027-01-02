import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, it } from "node:test";
import { createSyncServer, type SyncServerHandle } from "../src/server.js";

const TOKEN = "v".repeat(48);
const AUTH = { Authorization: `Bearer ${TOKEN}` };

function makeVaultRequest() {
  return {
    protocolVersion: 1,
    vaultId: crypto.randomUUID(),
    vaultSaltBase64: crypto.randomBytes(32).toString("base64"),
    kdf: {
      algorithm: "pbkdf2-hmac-sha256",
      iterations: 600_000,
      dkLen: 32
    },
    sentinelCiphertextBase64: crypto.randomBytes(48).toString("base64")
  };
}

describe("vault lifecycle (GET / PUT / DELETE)", () => {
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

  it("handles 404 -> 201 -> 409 -> DELETE confirm guard -> full DB + blob wipe -> re-init", async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "liseuse-sync-vault-"));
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

    // Uninitialized vault
    const getBefore = await fetch(`${url}/v1/vault`, { headers: AUTH });
    assert.equal(getBefore.status, 404);

    // Changes and blob PUT reject with 409 vault_not_initialized before vault init
    const changesBefore = await fetch(`${url}/v1/changes`, { headers: AUTH });
    assert.equal(changesBefore.status, 409);
    assert.equal(((await changesBefore.json()) as { error: string }).error, "vault_not_initialized");

    const blobId = crypto.randomBytes(32).toString("hex");
    const blobBytes = crypto.randomBytes(64);
    const putBlobBefore = await fetch(`${url}/v1/blobs/${blobId}`, {
      method: "PUT",
      headers: { ...AUTH, "Content-Type": "application/octet-stream" },
      body: blobBytes
    });
    assert.equal(putBlobBefore.status, 409);

    // Initialize vault -> 201 Created
    const vaultReq = makeVaultRequest();
    const putRes = await fetch(`${url}/v1/vault`, {
      method: "PUT",
      headers: { ...AUTH, "Content-Type": "application/json" },
      body: JSON.stringify(vaultReq)
    });
    assert.equal(putRes.status, 201);
    const created = (await putRes.json()) as Record<string, unknown>;
    assert.equal(created.protocolVersion, 1);
    assert.equal(created.vaultId, vaultReq.vaultId);
    assert.equal(created.vaultSaltBase64, vaultReq.vaultSaltBase64);
    assert.deepEqual(created.kdf, vaultReq.kdf);
    assert.equal(created.sentinelCiphertextBase64, vaultReq.sentinelCiphertextBase64);
    assert.match(String(created.createdAt), /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/);

    // GET /v1/vault returns persisted vault
    const getAfter = await fetch(`${url}/v1/vault`, { headers: AUTH });
    assert.equal(getAfter.status, 200);
    assert.deepEqual(await getAfter.json(), created);

    // Duplicate PUT -> 409 vault_already_initialized
    const dupPut = await fetch(`${url}/v1/vault`, {
      method: "PUT",
      headers: { ...AUTH, "Content-Type": "application/json" },
      body: JSON.stringify(makeVaultRequest())
    });
    assert.equal(dupPut.status, 409);
    assert.equal(((await dupPut.json()) as { error: string }).error, "vault_already_initialized");

    // Upload a blob and a change so we can verify DELETE wipes everything
    const putBlob = await fetch(`${url}/v1/blobs/${blobId}`, {
      method: "PUT",
      headers: { ...AUTH, "Content-Type": "application/octet-stream" },
      body: blobBytes
    });
    assert.equal(putBlob.status, 200);
    const blobDiskPath = path.join(dir, "blobs", blobId.slice(0, 2), `${blobId}.bin`);
    assert.equal(fs.existsSync(blobDiskPath), true);

    const postChange = await fetch(`${url}/v1/changes`, {
      method: "POST",
      headers: { ...AUTH, "Content-Type": "application/json" },
      body: JSON.stringify({
        changes: [
          {
            changeId: crypto.randomUUID(),
            deviceId: crypto.randomUUID(),
            entityType: "book",
            entityId: crypto.randomUUID(),
            ciphertextBase64: crypto.randomBytes(40).toString("base64"),
            blobRefsAdd: [blobId]
          }
        ]
      })
    });
    assert.equal(postChange.status, 200);

    // DELETE without required header -> 400
    const delNoHeader = await fetch(`${url}/v1/vault`, { method: "DELETE", headers: AUTH });
    assert.equal(delNoHeader.status, 400);
    assert.equal(((await delNoHeader.json()) as { error: string }).error, "missing_confirm_header");

    const delWrongHeader = await fetch(`${url}/v1/vault`, {
      method: "DELETE",
      headers: { ...AUTH, "X-Liseuse-Confirm-Reset": "yes" }
    });
    assert.equal(delWrongHeader.status, 400);

    // DELETE with exact confirm header -> 200 { reset: true }
    const delOk = await fetch(`${url}/v1/vault`, {
      method: "DELETE",
      headers: { ...AUTH, "X-Liseuse-Confirm-Reset": "true" }
    });
    assert.equal(delOk.status, 200);
    assert.deepEqual(await delOk.json(), { reset: true });

    // Vault, blobs, and disk files are completely wiped
    assert.equal((await fetch(`${url}/v1/vault`, { headers: AUTH })).status, 404);
    assert.equal((await fetch(`${url}/v1/blobs/${blobId}`, { headers: AUTH })).status, 404);
    assert.equal(fs.existsSync(blobDiskPath), false);
    assert.deepEqual(fs.readdirSync(path.join(dir, "blobs")), []);

    // Can re-initialize cleanly after reset
    const reInit = await fetch(`${url}/v1/vault`, {
      method: "PUT",
      headers: { ...AUTH, "Content-Type": "application/json" },
      body: JSON.stringify(makeVaultRequest())
    });
    assert.equal(reInit.status, 201);
    const changesAfterReInit = (await (
      await fetch(`${url}/v1/changes`, { headers: AUTH })
    ).json()) as { changes: unknown[]; latestSeq: number; hasMore: boolean };
    assert.deepEqual(changesAfterReInit, { changes: [], latestSeq: 0, hasMore: false });
  });
});
