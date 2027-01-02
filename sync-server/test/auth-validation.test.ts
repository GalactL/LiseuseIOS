import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, it } from "node:test";
import { loadConfig, type SyncServerConfig } from "../src/config.js";
import { createSyncServer, type SyncServerHandle } from "../src/server.js";

const VALID_TOKEN = "a".repeat(48);
const VALID_UUID_1 = "11111111-2222-4333-8444-555555555555";
const VALID_UUID_2 = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
const VALID_UUID_3 = "99999999-8888-4777-8666-555555555555";
const VALID_SALT_B64 = Buffer.alloc(32, 0x11).toString("base64");
const VALID_AEAD_B64 = Buffer.alloc(32, 0x22).toString("base64");
const VALID_BLOB_ID = "a".repeat(64);

function makeConfig(
  dataDir: string,
  overrides: Partial<SyncServerConfig> = {}
): SyncServerConfig {
  return {
    port: 0,
    host: "127.0.0.1",
    dataDir,
    accessToken: VALID_TOKEN,
    maxBlobBytes: 1024 * 1024,
    maxChangesBodyBytes: 1024 * 1024,
    rateLimitWindowMs: 60_000,
    rateLimitMaxRequests: 100,
    orphanBlobGraceSeconds: 86_400,
    orphanGcIntervalMs: 0,
    trustProxy: false,
    ...overrides
  };
}

function makeValidVaultBody() {
  return {
    protocolVersion: 1,
    vaultId: VALID_UUID_1,
    vaultSaltBase64: VALID_SALT_B64,
    kdf: {
      algorithm: "pbkdf2-hmac-sha256",
      iterations: 600_000,
      dkLen: 32
    },
    sentinelCiphertextBase64: VALID_AEAD_B64
  };
}

describe("config, auth, rate limiting, and strict validation", () => {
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

  async function startServer(
    overrides: Partial<SyncServerConfig> = {},
    options?: { now?: () => number }
  ) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "liseuse-sync-auth-"));
    tempDirs.push(dir);
    const handle = createSyncServer(makeConfig(dir, overrides), options);
    handles.push(handle);
    const addr = await handle.listen();
    return { handle, url: addr.url, dir };
  }

  it("loadConfig enforces token presence, length >= 32 in production, and no whitespace", () => {
    assert.throws(() => loadConfig({}), /LISEUSE_ACCESS_TOKEN is required/);
    assert.throws(
      () => loadConfig({ NODE_ENV: "production", LISEUSE_ACCESS_TOKEN: "short-token" }),
      /at least 32 characters/
    );
    assert.throws(
      () => loadConfig({ LISEUSE_ACCESS_TOKEN: "short-when-node-env-unset" }),
      /at least 32 characters/
    );
    assert.throws(
      () =>
        loadConfig({
          NODE_ENV: "production",
          LISEUSE_ACCESS_TOKEN: `${"a".repeat(20)} ${"b".repeat(20)}`
        }),
      /whitespace/
    );

    const cfg = loadConfig({
      NODE_ENV: "production",
      LISEUSE_ACCESS_TOKEN: VALID_TOKEN
    });
    assert.equal(cfg.port, 8787);
    assert.equal(cfg.host, "127.0.0.1");
    assert.equal(cfg.maxBlobBytes, 536_870_912);
    assert.equal(cfg.maxChangesBodyBytes, 10_485_760);
    assert.equal(cfg.orphanBlobGraceSeconds, 86_400);
  });

  it("allows unauthenticated /v1/health and rejects unauthenticated or wrong Bearer tokens with 401", async () => {
    const { url } = await startServer();

    const healthRes = await fetch(`${url}/v1/health`);
    assert.equal(healthRes.status, 200);
    assert.deepEqual(await healthRes.json(), { status: "ok", protocolVersion: 1 });

    // Missing Authorization header
    for (const reqPath of ["/v1/vault", "/v1/changes", `/v1/blobs/${VALID_BLOB_ID}`]) {
      const res = await fetch(`${url}${reqPath}`);
      assert.equal(res.status, 401, `Expected 401 for unauthenticated ${reqPath}`);
      assert.ok(res.headers.get("www-authenticate")?.startsWith("Bearer"));
      const body = (await res.json()) as { error: string };
      assert.equal(body.error, "unauthorized");
    }

    // Wrong bearer tokens (shorter, equal length, longer, wrong scheme)
    for (const badAuth of [
      "Bearer wrong",
      `Bearer ${"b".repeat(VALID_TOKEN.length)}`,
      `Bearer ${VALID_TOKEN}extra`,
      `Basic ${Buffer.from(VALID_TOKEN).toString("base64")}`,
      "Bearer "
    ]) {
      const res = await fetch(`${url}/v1/vault`, {
        headers: { Authorization: badAuth }
      });
      assert.equal(res.status, 401, `Expected 401 for Authorization: ${badAuth}`);
    }
  });

  it("enforces per-IP rate limiting with 429 and Retry-After, honoring trusted proxy X-Forwarded-For", async () => {
    let fakeNow = 1_700_000_000_000;
    const { url } = await startServer(
      {
        rateLimitWindowMs: 10_000,
        rateLimitMaxRequests: 2,
        trustProxy: true
      },
      { now: () => fakeNow }
    );

    // Client A makes 2 allowed requests, then 3rd is 429
    const r1 = await fetch(`${url}/v1/health`, {
      headers: { "X-Forwarded-For": "198.51.100.10" }
    });
    assert.equal(r1.status, 200);
    const r2 = await fetch(`${url}/v1/health`, {
      headers: { "X-Forwarded-For": "203.0.113.99, 198.51.100.10" } // spoofed left IP ignored!
    });
    assert.equal(r2.status, 200);

    const r3 = await fetch(`${url}/v1/health`, {
      headers: { "X-Forwarded-For": "198.51.100.10" }
    });
    assert.equal(r3.status, 429);
    const retryAfter = Number.parseInt(r3.headers.get("retry-after") ?? "0", 10);
    assert.ok(retryAfter >= 1 && retryAfter <= 10);
    const errBody = (await r3.json()) as { error: string };
    assert.equal(errBody.error, "rate_limited");

    // Different client IP is not affected by Client A's limit
    const clientB = await fetch(`${url}/v1/health`, {
      headers: { "X-Forwarded-For": "198.51.100.20" }
    });
    assert.equal(clientB.status, 200);

    // After window expires, Client A succeeds again
    fakeNow += 10_001;
    const afterWindow = await fetch(`${url}/v1/health`, {
      headers: { "X-Forwarded-For": "198.51.100.10" }
    });
    assert.equal(afterWindow.status, 200);
  });

  it("rejects invalid vault and change payloads with 400 (UUID case, base64, KDF bounds, entityType, batch size)", async () => {
    const { url } = await startServer();
    const authHeaders = {
      Authorization: `Bearer ${VALID_TOKEN}`,
      "Content-Type": "application/json"
    };

    const invalidVaultPayloads = [
      { ...makeValidVaultBody(), vaultId: VALID_UUID_2.toUpperCase() },
      { ...makeValidVaultBody(), vaultId: "not-a-uuid" },
      { ...makeValidVaultBody(), protocolVersion: 2 },
      { ...makeValidVaultBody(), vaultSaltBase64: "not-valid-base64!!!" },
      { ...makeValidVaultBody(), vaultSaltBase64: Buffer.alloc(16, 1).toString("base64") },
      {
        ...makeValidVaultBody(),
        kdf: { algorithm: "pbkdf2-hmac-sha256", iterations: 599_999, dkLen: 32 }
      },
      {
        ...makeValidVaultBody(),
        kdf: { algorithm: "pbkdf2-hmac-sha256", iterations: 10_000_001, dkLen: 32 }
      },
      {
        ...makeValidVaultBody(),
        kdf: { algorithm: "scrypt", iterations: 600_000, dkLen: 32 }
      },
      {
        ...makeValidVaultBody(),
        kdf: { algorithm: "pbkdf2-hmac-sha256", iterations: 600_000, dkLen: 16 }
      },
      {
        ...makeValidVaultBody(),
        sentinelCiphertextBase64: Buffer.alloc(27, 0xaa).toString("base64") // < 28 bytes
      },
      {
        ...makeValidVaultBody(),
        sentinelCiphertextBase64: "AAAA=" // malformed RFC 4648 base64
      },
      { ...makeValidVaultBody(), extraField: true }
    ];

    for (const payload of invalidVaultPayloads) {
      const res = await fetch(`${url}/v1/vault`, {
        method: "PUT",
        headers: authHeaders,
        body: JSON.stringify(payload)
      });
      assert.equal(res.status, 400, `Expected 400 for vault payload: ${JSON.stringify(payload)}`);
    }

    // Initialize valid vault to test /v1/changes and /v1/blobs validation
    const initRes = await fetch(`${url}/v1/vault`, {
      method: "PUT",
      headers: authHeaders,
      body: JSON.stringify(makeValidVaultBody())
    });
    assert.equal(initRes.status, 201);

    // Invalid blobId formats
    for (const badId of [
      "A".repeat(64), // uppercase rejected
      "a".repeat(63), // too short
      "g".repeat(64), // non-hex
      "../etc/passwd"
    ]) {
      const res = await fetch(`${url}/v1/blobs/${encodeURIComponent(badId)}`, {
        headers: { Authorization: `Bearer ${VALID_TOKEN}` }
      });
      assert.equal(res.status, 400, `Expected 400 for blobId=${badId}`);
    }

    // Invalid change payloads
    const baseChange = {
      changeId: VALID_UUID_1,
      deviceId: VALID_UUID_2,
      entityType: "book",
      entityId: VALID_UUID_3,
      ciphertextBase64: VALID_AEAD_B64
    };

    const invalidChangePayloads = [
      { changes: [{ ...baseChange, changeId: VALID_UUID_2.toUpperCase() }] },
      { changes: [{ ...baseChange, deviceId: VALID_UUID_2.toUpperCase() }] },
      { changes: [{ ...baseChange, entityId: VALID_UUID_2.toUpperCase() }] },
      { changes: [{ ...baseChange, entityType: "invalid_type" }] },
      { changes: [{ ...baseChange, ciphertextBase64: "AAA" }] },
      {
        changes: [
          { ...baseChange, ciphertextBase64: Buffer.alloc(27, 0x01).toString("base64") }
        ]
      },
      { changes: [{ ...baseChange, blobRefsAdd: ["Z".repeat(64)] }] },
      { changes: [{ ...baseChange, blobRefsAdd: [VALID_BLOB_ID, VALID_BLOB_ID] }] },
      {
        changes: Array.from({ length: 201 }, () => ({
          ...baseChange,
          changeId: crypto.randomUUID()
        }))
      }
    ];

    for (const payload of invalidChangePayloads) {
      const res = await fetch(`${url}/v1/changes`, {
        method: "POST",
        headers: authHeaders,
        body: JSON.stringify(payload)
      });
      assert.equal(res.status, 400);
    }

    // Invalid GET /v1/changes query params
    for (const qs of ["since=-1", "since=abc", "limit=0", "limit=501", "limit=foo"]) {
      const res = await fetch(`${url}/v1/changes?${qs}`, {
        headers: { Authorization: `Bearer ${VALID_TOKEN}` }
      });
      assert.equal(res.status, 400, `Expected 400 for query ?${qs}`);
    }
  });
});
