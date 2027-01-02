#!/usr/bin/env node
import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const protocolDir = path.resolve(__dirname, "..");
const vectorsPath = path.join(protocolDir, "test-vectors", "crypto-v1.json");
const schemaPath = path.join(protocolDir, "schema", "v1.json");

let passed = 0;

function check(name, fn) {
  fn();
  passed += 1;
  console.log(`PASS: ${name}`);
}

function normalizeSyncSecret(secret) {
  return secret.replace(/^[ \t\r\n\f]+|[ \t\r\n\f]+$/g, "").normalize("NFC");
}

function deriveMasterKey(secret, saltHex, iterations, dkLen) {
  return crypto.pbkdf2Sync(
    Buffer.from(normalizeSyncSecret(secret), "utf8"),
    Buffer.from(saltHex, "hex"),
    iterations,
    dkLen,
    "sha256"
  );
}

function deriveSubkey(ikmHex, saltHex, info) {
  return Buffer.from(
    crypto.hkdfSync(
      "sha256",
      Buffer.from(ikmHex, "hex"),
      Buffer.from(saltHex, "hex"),
      Buffer.from(info, "utf8"),
      32
    )
  );
}

function deriveBlobId(blobIdKeyHex, kind, sha256Hex) {
  return crypto
    .createHmac("sha256", Buffer.from(blobIdKeyHex, "hex"))
    .update(`${kind}:${sha256Hex}`, "utf8")
    .digest("hex");
}

function aesGcmSeal(keyHex, nonceHex, plaintextBuf, aadStr) {
  const key = Buffer.from(keyHex, "hex");
  const nonce = Buffer.from(nonceHex, "hex");
  assert.equal(key.length, 32, "AES-256 key must be 32 bytes");
  assert.equal(nonce.length, 12, "AES-GCM nonce must be 12 bytes");
  const cipher = crypto.createCipheriv("aes-256-gcm", key, nonce);
  cipher.setAAD(Buffer.from(aadStr, "utf8"));
  const ciphertext = Buffer.concat([cipher.update(plaintextBuf), cipher.final()]);
  const tag = cipher.getAuthTag();
  assert.equal(tag.length, 16, "AES-GCM tag must be 16 bytes");
  return {
    ciphertext,
    tag,
    combined: Buffer.concat([nonce, ciphertext, tag])
  };
}

function aesGcmOpen(keyHex, combinedBuf, aadStr) {
  const key = Buffer.from(keyHex, "hex");
  assert.equal(key.length, 32, "AES-256 key must be 32 bytes");
  if (combinedBuf.length < 28) {
    throw new Error("AEAD combined payload shorter than 28-byte minimum");
  }
  const nonce = combinedBuf.subarray(0, 12);
  const tag = combinedBuf.subarray(combinedBuf.length - 16);
  const ciphertext = combinedBuf.subarray(12, combinedBuf.length - 16);
  const decipher = crypto.createDecipheriv("aes-256-gcm", key, nonce);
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
  let parsed;
  try {
    parsed = new URL(raw);
  } catch {
    throw new Error("serverUrl is not a valid URL");
  }
  if (parsed.protocol !== "https:") {
    throw new Error("serverUrl must use https://");
  }
  if (!parsed.hostname) {
    throw new Error("serverUrl must include a hostname");
  }
  if (parsed.username || parsed.password) {
    throw new Error("serverUrl must not contain embedded credentials");
  }
  if (parsed.search || parsed.hash) {
    throw new Error("serverUrl must not contain query or fragment");
  }
  return parsed.toString().replace(/\/+$/, "");
}

function encodePairingUri(bundle) {
  assert.equal(bundle.v, 1);
  validateHttpsServerUrl(bundle.serverUrl);
  assert.equal(typeof bundle.accessToken, "string");
  assert.ok(bundle.accessToken.length > 0 && !/[\s\x00-\x1f\x7f]/.test(bundle.accessToken));
  assert.equal(typeof bundle.syncSecretKey, "string");
  assert.ok(bundle.syncSecretKey.length > 0);
  const payload = Buffer.from(JSON.stringify(bundle), "utf8").toString("base64url");
  return `liseuse-sync://pair?v=1&payload=${payload}`;
}

function decodePairingUri(uri) {
  if (typeof uri !== "string" || !uri.startsWith("liseuse-sync://pair?")) {
    throw new Error("Pairing URI must start with liseuse-sync://pair?");
  }
  const query = uri.slice("liseuse-sync://pair?".length);
  const params = new URLSearchParams(query);
  if (params.get("v") !== "1") {
    throw new Error("Unsupported pairing URI version");
  }
  const payloadParam = params.get("payload");
  if (
    !payloadParam ||
    !/^[A-Za-z0-9_-]+$/.test(payloadParam) ||
    payloadParam.length % 4 === 1
  ) {
    throw new Error("Invalid base64url payload parameter");
  }
  const jsonStr = Buffer.from(payloadParam, "base64url").toString("utf8");
  const parsed = JSON.parse(jsonStr);
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    throw new Error("Pairing payload must be a JSON object");
  }
  if (parsed.v !== 1) {
    throw new Error("Pairing bundle version must be 1");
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
    v: parsed.v,
    serverUrl,
    accessToken: parsed.accessToken,
    syncSecretKey: parsed.syncSecretKey
  };
}

// 1. Validate JSON Schema v1.json
const schema = JSON.parse(fs.readFileSync(schemaPath, "utf8"));
check("schema/v1.json parses as Draft 2020-12 with all required definitions", () => {
  assert.equal(schema.$schema, "https://json-schema.org/draft/2020-12/schema");
  const requiredDefs = [
    "UUID",
    "Sha256Hex",
    "BlobId",
    "Base64Standard",
    "Iso8601Utc",
    "HttpsServerUrl",
    "HttpsWebSourceUrl",
    "EntityType",
    "BookFormat",
    "ReadingStatus",
    "SentinelPlaintext",
    "PairingBundle",
    "KdfParams",
    "HealthResponse",
    "VaultPutRequest",
    "VaultResponse",
    "VaultResetResponse",
    "ChangeUploadItem",
    "ChangesPostRequest",
    "ChangesPostResponse",
    "ChangeLogItem",
    "ChangesGetResponse",
    "BlobPutResponse",
    "ErrorResponse",
    "BookSyncRecord",
    "ShelfSyncRecord",
    "BookmarkSyncRecord",
    "ReadingSessionSyncRecord",
    "WebSourceSyncRecord",
    "ProgressSnapshot",
    "ProgressConflict"
  ];
  for (const defName of requiredDefs) {
    assert.ok(schema.$defs?.[defName], `Missing $defs.${defName}`);
  }
  assert.deepEqual(schema.$defs.ReadingStatus.enum, ["toRead", "reading", "paused", "finished"]);
  assert.deepEqual(schema.$defs.EntityType.enum, [
    "book",
    "shelf",
    "bookmark",
    "reading_session",
    "web_source"
  ]);
  assert.equal(schema.$defs.KdfParams.properties.iterations.minimum, 600000);
  assert.equal(schema.$defs.KdfParams.properties.iterations.maximum, 10000000);
  assert.ok(schema.$defs.ErrorResponse.properties.missingBlobIds, "ErrorResponse must support missingBlobIds");
  assert.equal(schema.$defs.VaultPutRequest.properties.sentinelCiphertextBase64.minLength, 40);
  assert.equal(schema.$defs.VaultResponse.properties.sentinelCiphertextBase64.minLength, 40);
  assert.equal(schema.$defs.ChangeUploadItem.properties.ciphertextBase64.minLength, 40);
  assert.equal(schema.$defs.ChangeLogItem.properties.ciphertextBase64.minLength, 40);
  assert.equal(schema.$defs.PairingBundle.properties.serverUrl.$ref, "#/$defs/HttpsServerUrl");
  assert.equal(
    schema.$defs.WebSourceSyncRecord.properties.baseURLString.$ref,
    "#/$defs/HttpsWebSourceUrl"
  );

  // Strict RFC 4648 Base64Standard regex checks
  const b64Regex = new RegExp(schema.$defs.Base64Standard.pattern);
  for (const validB64 of ["AAAA", "AAA=", "AA==", "ABEiM0RVZneImaq7zN3u/xAhMkNUZXaHmKm6y9zt/g8="]) {
    assert.match(validB64, b64Regex, `Expected valid Base64Standard: ${validB64}`);
  }
  for (const invalidB64 of ["", "A", "AA", "AAA", "AAAA=", "A===", "AA=A", "AAA=="]) {
    assert.doesNotMatch(invalidB64, b64Regex, `Expected invalid Base64Standard rejected: ${invalidB64}`);
  }

  // Strict HttpsServerUrl vs HttpsWebSourceUrl checks
  const serverUrlRegex = new RegExp(schema.$defs.HttpsServerUrl.pattern);
  assert.match("https://sync.example.com", serverUrlRegex);
  assert.match("https://sync.example.com:8443/api", serverUrlRegex);
  for (const badServerUrl of [
    "http://sync.example.com",
    "https://@sync.example.com",
    "https://user:pass@sync.example.com",
    "https://sync.example.com?",
    "https://sync.example.com?a=1",
    "https://sync.example.com#",
    "https://sync.example.com#frag"
  ]) {
    assert.doesNotMatch(badServerUrl, serverUrlRegex, `HttpsServerUrl must reject ${badServerUrl}`);
  }

  const webSourceUrlRegex = new RegExp(schema.$defs.HttpsWebSourceUrl.pattern);
  assert.match("https://gallica.bnf.fr", webSourceUrlRegex);
  assert.match("https://archive.org/details/texts?tab=collection&lang=fr", webSourceUrlRegex);
  assert.match("https://example.com?lang=fr", webSourceUrlRegex);
  for (const badWebSourceUrl of [
    "http://archive.org/details/texts?lang=fr",
    "https://@archive.org/details",
    "https://user:pass@archive.org/details",
    "https://archive.org/details?lang=fr#section"
  ]) {
    assert.doesNotMatch(
      badWebSourceUrl,
      webSourceUrlRegex,
      `HttpsWebSourceUrl must reject ${badWebSourceUrl}`
    );
  }

  // Optional/nullable fields must NOT be in required arrays (Swift encodeIfPresent interop)
  for (const field of ["author", "lastOpenedAt", "thumbnailBlobId", "deletedAt", "mergedIntoBookId"]) {
    assert.equal(
      schema.$defs.BookSyncRecord.required.includes(field),
      false,
      `BookSyncRecord nullable field ${field} must not be required`
    );
  }
  assert.equal(schema.$defs.ShelfSyncRecord.required.includes("deletedAt"), false);
  for (const field of ["excerpt", "chapterProgressFraction", "chapterTitle", "deletedAt"]) {
    assert.equal(
      schema.$defs.BookmarkSyncRecord.required.includes(field),
      false,
      `BookmarkSyncRecord nullable field ${field} must not be required`
    );
  }
  assert.equal(schema.$defs.WebSourceSyncRecord.required.includes("deletedAt"), false);

  assert.equal(schema.$defs.BookSyncRecord.additionalProperties, false);
  for (const localOnlyField of ["preferredTheme", "autoCropMargins", "prefersReflowMode"]) {
    assert.equal(
      Object.hasOwn(schema.$defs.BookSyncRecord.properties, localOnlyField),
      false,
      `Local-only field ${localOnlyField} must not appear in BookSyncRecord`
    );
  }
});

// 2. Load golden crypto vectors
const vectors = JSON.parse(fs.readFileSync(vectorsPath, "utf8"));

check("vaultSalt hex and standard base64 match (32 bytes)", () => {
  const saltBuf = Buffer.from(vectors.inputs.vaultSaltHex, "hex");
  assert.equal(saltBuf.length, 32);
  assert.equal(saltBuf.toString("base64"), vectors.inputs.vaultSaltBase64);
});

// 3. PBKDF2-HMAC-SHA256 vectors (fast 1000, production 600000, unicode NFC 1000)
check("PBKDF2-HMAC-SHA256 fast vector (1,000 iterations)", () => {
  const v = vectors.pbkdf2.fast;
  assert.equal(v.iterations, 1000);
  const derived = deriveMasterKey(v.syncSecretKey, v.vaultSaltHex, v.iterations, v.dkLen);
  assert.equal(derived.toString("hex"), v.masterKeyHex);
});

check("PBKDF2-HMAC-SHA256 production vector (600,000 iterations)", () => {
  const v = vectors.pbkdf2.production;
  assert.equal(v.iterations, 600000);
  const derived = deriveMasterKey(v.syncSecretKey, v.vaultSaltHex, v.iterations, v.dkLen);
  assert.equal(derived.toString("hex"), v.masterKeyHex);
});

check("PBKDF2-HMAC-SHA256 Unicode NFC + ASCII trim passphrase vector (1,000 iterations)", () => {
  const v = vectors.pbkdf2.unicodeFast;
  const nfdPassphrase = v.syncSecretKey.normalize("NFD");
  assert.notEqual(nfdPassphrase, v.syncSecretKey, "Test passphrase must distinguish NFD vs NFC");
  const nfdWithWhitespace = `  \t${nfdPassphrase}\r\n `;
  assert.equal(v.nfdWithAsciiWhitespace, nfdWithWhitespace);
  const derivedFromNfc = deriveMasterKey(v.syncSecretKey, v.vaultSaltHex, v.iterations, v.dkLen);
  const derivedFromNfd = deriveMasterKey(nfdPassphrase, v.vaultSaltHex, v.iterations, v.dkLen);
  const derivedFromNfdTrim = deriveMasterKey(
    v.nfdWithAsciiWhitespace,
    v.vaultSaltHex,
    v.iterations,
    v.dkLen
  );
  assert.equal(derivedFromNfc.toString("hex"), v.masterKeyHex);
  assert.equal(derivedFromNfd.toString("hex"), v.masterKeyHex);
  assert.equal(derivedFromNfdTrim.toString("hex"), v.masterKeyHex);
});

// 4. HKDF-SHA256 subkeys (both fast & production master keys)
for (const [label, hkdfVec] of [
  ["fast master key", vectors.hkdf.fromFastMasterKey],
  ["production master key", vectors.hkdf.fromProductionMasterKey]
]) {
  check(`HKDF-SHA256 subkeys (${label})`, () => {
    assert.equal(
      deriveSubkey(hkdfVec.ikmHex, hkdfVec.saltHex, hkdfVec.sentinelKeyInfo).toString("hex"),
      hkdfVec.sentinelKeyHex
    );
    assert.equal(
      deriveSubkey(hkdfVec.ikmHex, hkdfVec.saltHex, hkdfVec.recordKeyInfo).toString("hex"),
      hkdfVec.recordKeyHex
    );
    assert.equal(
      deriveSubkey(hkdfVec.ikmHex, hkdfVec.saltHex, hkdfVec.blobKeyInfo).toString("hex"),
      hkdfVec.blobKeyHex
    );
    assert.equal(
      deriveSubkey(hkdfVec.ikmHex, hkdfVec.saltHex, hkdfVec.blobIdKeyInfo).toString("hex"),
      hkdfVec.blobIdKeyHex
    );
    // Domain separation: all 4 subkeys must be pairwise distinct
    const unique = new Set([
      hkdfVec.sentinelKeyHex,
      hkdfVec.recordKeyHex,
      hkdfVec.blobKeyHex,
      hkdfVec.blobIdKeyHex
    ]);
    assert.equal(unique.size, 4);
  });
}

// 5. Opaque blobId HMAC-SHA256
check("Opaque blobId HMAC-SHA256 for book and thumbnail", () => {
  const { keyHex, book, thumbnail } = vectors.blobIds;
  assert.equal(deriveBlobId(keyHex, book.kind, book.sha256Hex), book.blobId);
  assert.equal(deriveBlobId(keyHex, thumbnail.kind, thumbnail.sha256Hex), thumbnail.blobId);
  assert.match(book.blobId, /^[0-9a-f]{64}$/);
  assert.match(thumbnail.blobId, /^[0-9a-f]{64}$/);
  // Domain separation: same hash with different kind produces different blobId
  const crossKind = deriveBlobId(keyHex, "thumbnail", book.sha256Hex);
  assert.notEqual(crossKind, book.blobId);
});

// 6. AES-256-GCM Sentinel + negative tests
check("AES-256-GCM sentinel seal, open, and wrong-key/tampered rejection", () => {
  const s = vectors.aead.sentinel;
  const sealed = aesGcmSeal(s.keyHex, s.nonceHex, Buffer.from(s.plaintextUtf8, "utf8"), s.aad);
  assert.equal(sealed.ciphertext.toString("hex"), s.ciphertextHex);
  assert.equal(sealed.tag.toString("hex"), s.tagHex);
  assert.equal(sealed.combined.toString("hex"), s.combinedHex);
  assert.equal(sealed.combined.toString("base64"), s.combinedBase64);

  const opened = aesGcmOpen(s.keyHex, Buffer.from(s.combinedBase64, "base64"), s.aad);
  assert.equal(opened.toString("utf8"), s.plaintextUtf8);
  const parsed = JSON.parse(opened.toString("utf8"));
  assert.equal(parsed.v, 1);
  assert.equal(parsed.magic, "liseuse-sync-vault-v1");

  // Negative: wrong key
  assert.throws(() => aesGcmOpen(s.wrongKeyHex, Buffer.from(s.combinedBase64, "base64"), s.aad));
  // Negative: wrong AAD
  assert.throws(() =>
    aesGcmOpen(s.keyHex, Buffer.from(s.combinedBase64, "base64"), "liseuse:sync:v1:record")
  );
  // Negative: flipped tag bit
  const tampered = Buffer.from(s.combinedBase64, "base64");
  tampered[tampered.length - 1] ^= 0x80;
  assert.throws(() => aesGcmOpen(s.keyHex, tampered, s.aad));
});

// 7. AES-256-GCM Record + schema field validation + negative tests
check("AES-256-GCM record seal, open, BookSyncRecord conformance, and negative checks", () => {
  const r = vectors.aead.record;
  assert.equal(r.aad, `liseuse:sync:v1:record:${r.entityType}:${r.entityId}:${r.changeId}`);

  const sealed = aesGcmSeal(r.keyHex, r.nonceHex, Buffer.from(r.plaintextUtf8, "utf8"), r.aad);
  assert.equal(sealed.ciphertext.toString("hex"), r.ciphertextHex);
  assert.equal(sealed.tag.toString("hex"), r.tagHex);
  assert.equal(sealed.combined.toString("hex"), r.combinedHex);
  assert.equal(sealed.combined.toString("base64"), r.combinedBase64);

  const opened = aesGcmOpen(r.keyHex, Buffer.from(r.combinedBase64, "base64"), r.aad);
  assert.equal(opened.toString("utf8"), r.plaintextUtf8);

  const recordObj = JSON.parse(opened.toString("utf8"));
  for (const reqField of schema.$defs.BookSyncRecord.required) {
    assert.ok(Object.hasOwn(recordObj, reqField), `BookSyncRecord missing required field ${reqField}`);
  }
  for (const key of Object.keys(recordObj)) {
    assert.ok(
      Object.hasOwn(schema.$defs.BookSyncRecord.properties, key),
      `Unexpected property in BookSyncRecord: ${key}`
    );
  }
  assert.ok(schema.$defs.ReadingStatus.enum.includes(recordObj.status));

  // Negative: tampered AAD
  assert.throws(() => aesGcmOpen(r.keyHex, Buffer.from(r.combinedBase64, "base64"), r.tamperedAad));
  // Negative: uppercase UUID in AAD must fail (strict lowercase canonical contract)
  assert.throws(() =>
    aesGcmOpen(r.keyHex, Buffer.from(r.combinedBase64, "base64"), r.aad.toUpperCase())
  );
  // Negative: tampered auth tag
  assert.throws(() =>
    aesGcmOpen(r.keyHex, Buffer.from(r.tamperedTagCombinedBase64, "base64"), r.aad)
  );
  // Negative: wrong key
  assert.throws(() => aesGcmOpen(r.wrongKeyHex, Buffer.from(r.combinedBase64, "base64"), r.aad));
});

// 8. AES-256-GCM Blob + SHA-256 integrity + negative tests
check("AES-256-GCM blob seal, open, SHA-256 integrity, and negative checks", () => {
  const b = vectors.aead.blob;
  const plaintextBuf = Buffer.from(b.plaintextHex, "hex");
  assert.equal(plaintextBuf.toString("utf8"), b.plaintextUtf8);
  assert.equal(crypto.createHash("sha256").update(plaintextBuf).digest("hex"), b.plaintextSha256Hex);
  assert.equal(b.aad, `liseuse:sync:v1:blob:${b.blobId}`);

  const sealed = aesGcmSeal(b.keyHex, b.nonceHex, plaintextBuf, b.aad);
  assert.equal(sealed.ciphertext.toString("hex"), b.ciphertextHex);
  assert.equal(sealed.tag.toString("hex"), b.tagHex);
  assert.equal(sealed.combined.toString("hex"), b.combinedHex);
  assert.equal(sealed.combined.toString("base64"), b.combinedBase64);
  assert.equal(
    crypto.createHash("sha256").update(sealed.combined).digest("hex"),
    b.combinedSha256Hex
  );

  const opened = aesGcmOpen(b.keyHex, Buffer.from(b.combinedBase64, "base64"), b.aad);
  assert.equal(opened.toString("hex"), b.plaintextHex);

  // Negative: tampered AAD (wrong blobId)
  assert.throws(() => aesGcmOpen(b.keyHex, Buffer.from(b.combinedBase64, "base64"), b.tamperedAad));
  // Negative: wrong key
  assert.throws(() => aesGcmOpen(b.wrongKeyHex, Buffer.from(b.combinedBase64, "base64"), b.aad));
  // Negative: truncated payload (< 28 bytes)
  assert.throws(() => aesGcmOpen(b.keyHex, Buffer.alloc(27), b.aad));
});

// 9. Pairing URI encode/decode round-trip + invalid URI rejection
check("Pairing URI encode/decode round-trip and strict HTTPS/schema rejections", () => {
  const p = vectors.pairing;
  const encoded = encodePairingUri(p.bundle);
  assert.equal(encoded, p.uri);
  const decoded = decodePairingUri(p.uri);
  assert.deepEqual(decoded, p.bundle);

  // Query parameter order independence
  const reordered = `liseuse-sync://pair?payload=${p.payloadBase64Url}&v=1`;
  assert.deepEqual(decodePairingUri(reordered), p.bundle);

  // Direct strict URL validator edge-case rejections
  for (const malformedUrl of [
    "https://@sync.example.com",
    "https://sync.example.com?",
    "https://sync.example.com#"
  ]) {
    assert.throws(
      () => validateHttpsServerUrl(malformedUrl),
      `Expected validateHttpsServerUrl to reject ${malformedUrl}`
    );
  }

  for (const invalid of p.invalidUris) {
    assert.throws(
      () => decodePairingUri(invalid.uri),
      `Expected invalid pairing URI (${invalid.reason}) to be rejected`
    );
  }
});

console.log(`\nAll ${passed} sync-protocol v1 verification checks passed.`);
