# Liseuse End-to-End Encrypted Sync Protocol (v1)

- **Protocol Version**: `1`
- **Schema Version**: `1`
- **Status**: Authoritative cross-platform contract for iOS (`Liseuse/`), Windows (`windows/`), and self-hosted VPS server (`sync-server/`).
- **Machine-Readable Schema**: `sync-protocol/schema/v1.json` (JSON Schema Draft 2020-12)
- **Golden Test Vectors**: `sync-protocol/test-vectors/crypto-v1.json` (verified by `node sync-protocol/scripts/verify-vectors.mjs`)

---

## 1. Design Principles & Security Boundaries

1. **Zero-knowledge VPS**: The server stores only opaque authenticated-encrypted blobs, encrypted change records, and an encrypted vault sentinel. It never sees plaintext book contents, thumbnails, titles, authors, book SHA-256 hashes, reading positions, bookmarks, or the `syncSecretKey`.
2. **Strict credential separation**:
   - `accessToken`: Authenticates HTTP requests to the VPS (`Authorization: Bearer <accessToken>`).
   - `syncSecretKey`: Derives all E2EE keys locally on each device. Never transmitted to the VPS.
3. **Zero third-party iOS crypto dependencies**: Every primitive maps directly to Apple `CommonCrypto` + `CryptoKit`, Rust (`pbkdf2`, `hkdf`, `aes-gcm`, `hmac`, `sha2`, `unicode-normalization`), and Node 24 (`node:crypto`).
4. **Canonical string normalization & JSON rules**:
   - All UUIDs (`vaultId`, `deviceId`, `entityId`, `changeId`, `Book.id`, `Shelf.id`, `Bookmark.id`, `Bookmark.bookID`, `ReadingSession.id`, `ReadingSession.bookID`, `WebSource.id`, `shelfIDs[]`) MUST be serialized as **lowercase canonical RFC 4122 strings** (`xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`).
     > **iOS note**: Swift's `UUID.uuidString` returns uppercase by default. iOS MUST explicitly call `.lowercased()` before serializing JSON, building AADs, or sending API fields.
   - All SHA-256 digests and `blobId`s MUST be 64-character **lowercase** hexadecimal strings (`^[0-9a-f]{64}$`).
   - All timestamps MUST be serialized in **canonical UTC millisecond format** `YYYY-MM-DDTHH:MM:SS.sssZ` (always trailing `Z` and exactly 3 fractional digits, e.g., `2027-01-01T12:00:00.000Z`). Decoders MUST accept RFC 3339 / ISO-8601 timestamps both with and without fractional seconds (and timezone offsets if encountered) and compare timestamps as parsed UTC instants (millisecond precision), never raw string order.
     > **iOS note**: Foundation's `JSONDecoder.DateDecodingStrategy.iso8601` rejects fractional seconds (`.sssZ`), while `ISO8601DateFormatter` with `.withFractionalSeconds` rejects timestamps without fractional seconds. iOS MUST use a custom `DateEncodingStrategy` emitting `YYYY-MM-DDTHH:MM:SS.sssZ` (`.withInternetDateTime`, `.withFractionalSeconds`, UTC `TimeZone(secondsFromGMT: 0)`) and a custom `DateDecodingStrategy` using dual `ISO8601DateFormatter` parsing (try `.withFractionalSeconds` first, then fall back to `.withInternetDateTime` without fractional seconds).
   - **Optional/nullable JSON fields**: Every nullable field (`type | null`) is optional in JSON objects (omitted from `required` in `schema/v1.json`). An omitted key (e.g., Swift's default synthesized `Encodable.encodeIfPresent`) and an explicit JSON `null` (e.g., Rust/Node serialization) are both valid and MUST be treated as semantically identical on decode.

---

## 2. Cryptography: Key Derivation, AEAD & Opaque Blob IDs

### 2.1 Inputs

- **`syncSecretKey`**:
  - High-entropy generated secret (recommended: 32 CSPRNG bytes encoded as unpadded base32 or base64url) or user-entered recovery passphrase.
  - Inside `deriveMasterKey` (unconditionally for every derivation path — interactive UI, QR/URI pairing, and stored credentials), `syncSecretKey` MUST be trimmed of leading/trailing ASCII whitespace (`0x20`, `0x09`, `0x0A`, `0x0C`, `0x0D`) and Unicode **NFC**-normalized before UTF-8 encoding.
- **`vaultSalt`**:
  - 32 CSPRNG bytes generated once when initializing a vault (`PUT /v1/vault`), stored as standard RFC 4648 base64 (`vaultSaltBase64`, 44 chars with `=` padding).

### 2.2 Master Key Derivation (PBKDF2-HMAC-SHA256)

```text
normalizedSecret = NFC(trimAsciiWhitespace(syncSecretKey))

syncMasterKey = PBKDF2-HMAC-SHA256(
    password   = UTF8(normalizedSecret),
    salt       = vaultSalt,       // 32 raw bytes
    iterations = 600000,          // MUST satisfy 600000 <= iterations <= 10000000
    dkLen      = 32               // 256-bit master key
)
```

| Platform | Native Primitive |
| --- | --- |
| iOS (Swift) | Trim ASCII whitespace `" \t\r\n\u{0C}"`, `.precomposedStringWithCanonicalMapping`, `Data(normalized.utf8)`, then `CommonCrypto.CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), ..., passwordData.count, ..., CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), ..., 32)` |
| Windows (Rust) | `let norm: String = secret.trim_matches(\|c: char\| c.is_ascii_whitespace()).nfc().collect(); pbkdf2::pbkdf2_hmac::<sha2::Sha256>(norm.as_bytes(), &vault_salt, iterations, &mut master_key)` |
| Server/Tooling (Node 24) | `crypto.pbkdf2Sync(Buffer.from(secret.replace(/^[ \t\r\n\f]+\|[ \t\r\n\f]+$/g, '').normalize('NFC'), 'utf8'), vaultSalt, iterations, 32, 'sha256')` |

> **iOS note**: Always apply `.precomposedStringWithCanonicalMapping` (Unicode NFC) after trimming ASCII whitespace, convert to `Data(normalized.utf8)`, and pass `passwordData.count` (i.e., `utf8.count` — **never** `String.count`, which counts Swift grapheme clusters instead of UTF-8 byte length) to `CCKeyDerivationPBKDF`. Validate `600_000 <= kdf.iterations <= 10_000_000` before converting to `UInt32` to prevent integer overflow and CPU DoS.

### 2.3 Domain-Separated Subkeys (HKDF-SHA256)

All 32-byte subkeys are derived via RFC 5869 `HKDF-SHA256(ikm = syncMasterKey, salt = vaultSalt, info = UTF8(info), len = 32)`:

| Subkey | `info` string (UTF-8) | Purpose |
| --- | --- | --- |
| `sentinelKey` | `liseuse:sync:v1:sentinel` | Encrypts/decrypts the vault wrong-key check sentinel |
| `recordKey` | `liseuse:sync:v1:record` | Encrypts/decrypts JSON entity records in `/v1/changes` |
| `blobKey` | `liseuse:sync:v1:blob` | Encrypts/decrypts binary book & thumbnail blobs in `/v1/blobs/:blobId` |
| `blobIdKey` | `liseuse:sync:v1:blob-id` | Derives server-opaque `blobId`s via HMAC-SHA256 |

| Platform | Native Primitive |
| --- | --- |
| iOS (Swift) | `CryptoKit.HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: syncMasterKey), salt: vaultSalt, info: Data(info.utf8), outputByteCount: 32)` |
| Windows (Rust) | `Hkdf::<Sha256>::new(Some(&vault_salt), &sync_master_key).expand(info.as_bytes(), &mut out)` |
| Server/Tooling (Node 24) | `Buffer.from(crypto.hkdfSync('sha256', syncMasterKey, vaultSalt, Buffer.from(info, 'utf8'), 32))` |

### 2.4 AEAD Ciphertext Wire Format (AES-256-GCM)

Every encrypted payload (sentinel, change record, blob) uses **AES-256-GCM** with:
- **Key**: 32 bytes (256-bit subkey).
- **Nonce**: 12 bytes (96-bit) freshly drawn from a CSPRNG for every encryption. **Never** reuse a `(key, nonce)` pair.
- **Tag**: 16 bytes (128-bit GCM authentication tag).
- **Combined Wire Format** (matches Apple `CryptoKit` `AES.GCM.SealedBox.combined`):

```text
combined = nonce (12 bytes) || ciphertext (N bytes) || tag (16 bytes)
```

Minimum valid length of `combined` is `28` bytes (`N = 0`). In JSON envelopes (`sentinelCiphertextBase64`, `ciphertextBase64`), `combined` is encoded as standard base64. In `/v1/blobs/:blobId`, `combined` is streamed as raw `application/octet-stream` bytes.

#### Associated Authenticated Data (AAD) Rules

Decryption MUST supply the exact AAD below and reject authentication failure without mutating local state:

1. **Sentinel** (key: `sentinelKey`):
   - **AAD**: `UTF8("liseuse:sync:v1:sentinel")`
   - **Plaintext**: UTF-8 JSON `{"v":1,"magic":"liseuse-sync-vault-v1"}`
   - **Verification**: Decryption MUST succeed AND parsed JSON MUST have `v === 1` and `magic === "liseuse-sync-vault-v1"`. Failure during pairing MUST abort cleanly (UI: « Clé secrète incorrecte ») without modifying local data.
2. **Entity Change Record** (key: `recordKey`):
   - **AAD**: `UTF8("liseuse:sync:v1:record:<entityType>:<entityId>:<changeId>")`
   - `<entityType>` is one of: `book`, `shelf`, `bookmark`, `reading_session`, `web_source`.
   - `<entityId>` and `<changeId>` MUST be lowercase canonical UUID strings matching the outer envelope.
   - After decryption and JSON parsing, clients MUST verify that the decrypted inner `record.id === envelope.entityId` (exact lowercase canonical UUID match) and reject the record without mutating local state on any mismatch.
   - Note that outer `ChangeLogItem.deviceId` is **not** authenticated by the AAD; clients MUST track locally pushed `changeId`s to skip their own echoed changes and MUST NEVER skip a remote change solely because outer `envelope.deviceId == localDeviceId`.
   - Prevents cross-entity, cross-record, or replay substitution even by a malicious server.
3. **Binary Blob** (key: `blobKey`):
   - **AAD**: `UTF8("liseuse:sync:v1:blob:<blobId>")`
   - `<blobId>` is the 64-character lowercase hex `blobId`.
   - After decrypting a book blob, the client MUST also verify `SHA-256(plaintext) == book.sha256` before storing into the local vault.

### 2.5 Opaque `blobId` Derivation

```text
blobId = lowercase_hex(
    HMAC-SHA256(
        key     = blobIdKey,
        message = UTF8(kind + ":" + lowercase_sha256_hex)
    )
)
```

- `kind = "book"`: `lowercase_sha256_hex` is the 64-char lowercase hex SHA-256 of the plaintext PDF/EPUB file (`Book.sha256`).
- `kind = "thumbnail"`: `lowercase_sha256_hex` is the 64-char lowercase hex SHA-256 of the plaintext cover thumbnail image bytes.
- Peers always fetch the exact `blobId` and `thumbnailBlobId` recorded in `BookSyncRecord`. Because `blobIdKey` never leaves the devices, the VPS cannot correlate uploaded files with known public book hashes.

---

## 3. Device Pairing URI & Manual Bundle Format

Devices share configuration via manual entry or a QR code encoding:

```text
liseuse-sync://pair?v=1&payload=<base64url-no-pad-utf8-json>
```

- `payload` is the UTF-8 JSON below encoded using **RFC 4648 §5 Base64url without `=` padding**:

```json
{
  "v": 1,
  "serverUrl": "https://sync.example.com",
  "accessToken": "<server-bearer-token>",
  "syncSecretKey": "<e2ee-sync-secret-key>"
}
```

### Strict Validation Rules

1. URI scheme MUST be `liseuse-sync` and host/authority MUST be `pair`.
2. Query parameter `v` MUST equal `"1"`; `payload` MUST be present, match `^[A-Za-z0-9_-]+$` (unpadded base64url), and satisfy `payload.length % 4 !== 1` (rejecting mathematically impossible RFC 4648 base64url lengths).
   > **iOS note**: Foundation's `Data(base64Encoded:)` requires standard Base64 with `=` padding. After verifying `^[A-Za-z0-9_-]+$` and `payload.count % 4 != 1`, replace `-` with `+` and `_` with `/`, and append `=` padding to the next multiple of 4 (`(4 - payload.count % 4) % 4` characters) before calling `Data(base64Encoded:)`.
3. Decoded JSON MUST have `v === 1` and non-empty strings `serverUrl`, `accessToken`, `syncSecretKey`.
4. **`serverUrl` validation** (dedicated sync URL validator — distinct from `WebSources`'s public-IP restriction so split-DNS / self-hosted HTTPS domains work):
   - Raw `serverUrl` string MUST NOT contain `@`, `?`, or `#` anywhere (rejecting malformed edge cases such as `https://@sync.example.com`, `https://sync.example.com?`, and `https://sync.example.com#` that WHATWG URL parsers normalize to empty `username`/`search`/`hash`).
   - Scheme MUST be `https` (strictly reject `http://`, `file://`, `javascript:`, etc.).
   - Host MUST be non-empty; reject embedded userinfo (`user:pass@host`), query strings (`?`), and fragments (`#`).
   - Normalize by lowercasing scheme/host and stripping trailing slashes (`https://sync.example.com/` → `https://sync.example.com`).
   - Clients MUST require standard CA-signed TLS certificates (no ATS bypass, no self-signed certificate pinning override).
5. `accessToken` MUST NOT contain ASCII control characters or whitespace.

---

## 4. VPS HTTPS Wire API (`/v1`)

### 4.1 Authentication, Headers & Errors

- Every endpoint **except** `GET /v1/health` MUST include:
  `Authorization: Bearer <accessToken>`
- The server MUST validate the bearer token using constant-time byte comparison (`crypto.timingSafeEqual`).
- Error responses use JSON: `{"error":"<code_snake_case>","message":"<description>"}` (plus `"missingBlobIds":["<64-hex-blobId>",...]` when `error === "missing_blob"`) with standard HTTP status codes:
  - `400` (`bad_request`, `checksum_mismatch`, `invalid_blob_id`, `missing_confirm_header`)
  - `401` (`unauthorized`)
  - `404` (`not_found`)
  - `409` (`vault_already_initialized`, `vault_not_initialized`, `missing_blob`)
  - `413` (`payload_too_large`)
  - `429` (`rate_limited`, with `Retry-After` header)
  - `500` (`internal_error`)

### 4.2 Endpoints

#### `GET /v1/health` (unauthenticated)
- **200 OK**:
  ```json
  { "status": "ok", "protocolVersion": 1 }
  ```

#### `GET /v1/vault` (authenticated)
- **200 OK**:
  ```json
  {
    "protocolVersion": 1,
    "vaultId": "550e8400-e29b-41d4-a716-446655440000",
    "vaultSaltBase64": "<44-char-base64-of-32-bytes>",
    "kdf": {
      "algorithm": "pbkdf2-hmac-sha256",
      "iterations": 600000,
      "dkLen": 32
    },
    "sentinelCiphertextBase64": "<base64-of-aead-combined>",
    "createdAt": "2027-01-01T12:00:00.000Z"
  }
  ```
- **404 Not Found**: Vault has not been initialized yet.
- **Mandatory client validation before PBKDF2**: Before invoking PBKDF2 on a `200 OK` vault header, clients MUST verify `protocolVersion === 1`, `kdf.algorithm === "pbkdf2-hmac-sha256"`, `kdf.dkLen === 32`, **`600000 <= kdf.iterations <= 10000000`** (preventing server downgrade, `UInt32` overflow, and CPU DoS), decoded `vaultSaltBase64` is exactly 32 bytes, and decoded `sentinelCiphertextBase64` is >= 28 bytes. If any check fails, abort immediately without invoking PBKDF2.

#### `PUT /v1/vault` (authenticated)
- Initializes the single-user vault on first setup (or after `DELETE /v1/vault`).
- **Request**:
  ```json
  {
    "protocolVersion": 1,
    "vaultId": "550e8400-e29b-41d4-a716-446655440000",
    "vaultSaltBase64": "<base64-of-32-bytes>",
    "kdf": {
      "algorithm": "pbkdf2-hmac-sha256",
      "iterations": 600000,
      "dkLen": 32
    },
    "sentinelCiphertextBase64": "<base64-of-aead-combined>"
  }
  ```
- Server validates `protocolVersion === 1`, `vaultId` is lowercase UUID, `vaultSaltBase64` and `sentinelCiphertextBase64` are strict RFC 4648 4-character-quantum Base64, decoded `vaultSaltBase64` is 32 bytes, `kdf.algorithm === "pbkdf2-hmac-sha256"`, `600000 <= kdf.iterations <= 10000000`, `kdf.dkLen === 32`, and decoded `sentinelCiphertextBase64` is >= 28 bytes.
- **201 Created**: Returns the persisted vault header object (with server `createdAt`).
- **409 Conflict** (`vault_already_initialized`): Vault already exists; caller must reset explicitly via `DELETE /v1/vault` first.

#### `DELETE /v1/vault` (authenticated)
- Explicit vault reset for key rotation or clean start.
- **Required Header**: `X-Liseuse-Confirm-Reset: true` (returns `400` if missing or not `"true"`).
- Atomically wipes vault header, all changes, all blob reference rows, and all encrypted blob files on disk.
- **200 OK**: `{ "reset": true }`.

#### `GET /v1/changes?since=<seq>&limit=<n>` (authenticated)
- `since`: non-negative integer cursor (default `0`). Returns changes with `seq > since` ordered by `seq ASC`.
- `limit`: integer in `1..500` (default `200`).
- Returns `409` (`vault_not_initialized`) if vault is not initialized.
- **200 OK**:
  ```json
  {
    "changes": [
      {
        "seq": 1,
        "changeId": "11111111-2222-4333-8444-555555555555",
        "deviceId": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
        "entityType": "book",
        "entityId": "99999999-8888-4777-8666-555555555555",
        "ciphertextBase64": "<base64-of-aead-combined>",
        "createdAt": "2027-01-01T12:01:00.000Z"
      }
    ],
    "latestSeq": 1,
    "hasMore": false
  }
  ```

#### `POST /v1/changes` (authenticated)
- Atomically appends a batch of encrypted changes (max 200 items per request; configurable body limit default 10 MiB).
- Returns `409` (`vault_not_initialized`) if vault is not initialized.
- **Request**:
  ```json
  {
    "changes": [
      {
        "changeId": "11111111-2222-4333-8444-555555555555",
        "deviceId": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
        "entityType": "book",
        "entityId": "99999999-8888-4777-8666-555555555555",
        "ciphertextBase64": "<base64-of-aead-combined>",
        "blobRefsAdd": ["<64-hex-blobId>"],
        "blobRefsRemove": []
      }
    ]
  }
  ```
  - `blobRefsAdd` and `blobRefsRemove` are optional arrays (default `[]`).
  - **Idempotency**: If `changeId` already exists, the server does not duplicate the row and does not re-apply its `blobRefsAdd`/`blobRefsRemove`; it returns the original `seq`.
  - **Mandatory `blobRefsAdd` existence check**: Inside the serialized SQLite transaction, before committing any new change in the batch, the server MUST verify that every `blobId` listed in `blobRefsAdd` (across all non-duplicate changes) currently exists in the server's `blobs` metadata table. If one or more are missing, the server MUST abort/roll back the entire transaction and return HTTP **`409 Conflict`**:
    ```json
    {
      "error": "missing_blob",
      "message": "One or more referenced blobs are not present on the server",
      "missingBlobIds": ["<64-hex-blobId>"]
    }
    ```
    Clients receiving `409` `missing_blob` MUST upload each listed blob via `PUT /v1/blobs/:blobId` and retry `POST /v1/changes` with the same `changeId`s.
  - **Transaction atomicity**: Either all new changes in the batch commit or none do.
- **200 OK**:
  ```json
  {
    "accepted": [
      { "changeId": "11111111-2222-4333-8444-555555555555", "seq": 1 }
    ],
    "latestSeq": 1
  }
  ```

#### `HEAD /v1/blobs/:blobId` (authenticated)
- Validates `:blobId` matches `^[0-9a-f]{64}$` (else `400`).
- **200 OK** (empty body) with headers `Content-Length` and `X-Blob-Sha256` (lowercase hex SHA-256 of stored ciphertext bytes).
- **404 Not Found** if absent.

#### `PUT /v1/blobs/:blobId` (authenticated)
- Validates `:blobId` matches `^[0-9a-f]{64}$` (else `400`) and vault is initialized (else `409`).
- `Content-Type: application/octet-stream`.
- Streams encrypted `combined` bytes directly to a temporary file, enforcing `>= 28` bytes and server max blob size (default `512 MiB`; `413` on overflow), computing ciphertext SHA-256 incrementally.
- Optional request header `X-Blob-Sha256`: if provided, server verifies exact match against computed ciphertext SHA-256 (else deletes temp file and returns `400` `checksum_mismatch`).
- Acquires the per-`blobId` lock, atomically renames the temp file into the blob storage directory, and upserts the `blobs` metadata row while incrementing its monotonic `generation` counter (initialized to `1` on first insert), then releases the lock.
- **200 OK**:
  ```json
  {
    "blobId": "<64-hex-blobId>",
    "sizeBytes": 123456,
    "ciphertextSha256": "<64-hex-sha256>"
  }
  ```

#### `GET /v1/blobs/:blobId` (authenticated)
- Validates `:blobId` matches `^[0-9a-f]{64}$` (else `400`).
- **200 OK**: Streams raw encrypted bytes with `Content-Type: application/octet-stream`, `Content-Length`, and `X-Blob-Sha256`.
- **404 Not Found** if absent.

### 4.3 Server-Side Blob Reference Counting & Garbage Collection

- The server maintains:
  - `blobs(blob_id PRIMARY KEY, size_bytes, ciphertext_sha256, generation INTEGER NOT NULL, uploaded_at TEXT NOT NULL)` — authoritative metadata for stored ciphertext files, where every `PUT /v1/blobs/:blobId` increments `generation`.
  - `blob_refs(entity_id, blob_id)` (unique pair) — active entity references.
  - A per-`blobId` in-process async mutex/lock coordinating `PUT /v1/blobs/:blobId` commit/rename with zero-ref deletion so async file unlinking can never race with a concurrent upload.
- Clients MUST ensure any referenced blob exists (`HEAD` check → `PUT /v1/blobs/:blobId` if 404) **before** posting `POST /v1/changes`, and MUST handle `409` `missing_blob` by uploading the listed `missingBlobIds` and retrying `POST /v1/changes`.
- Within the serialized `POST /v1/changes` SQLite transaction:
  1. For every newly accepted (non-duplicate) change in the batch, verify that every `blobId` in `blobRefsAdd` exists in `blobs`. If any are missing, abort/roll back the transaction and return HTTP `409` `missing_blob` with `missingBlobIds`.
  2. In batch array order (for each newly accepted, non-duplicate change):
     - Each `blobId` in `blobRefsAdd` inserts `(change.entityId, blobId)` (ignoring duplicates).
     - Each `blobId` in `blobRefsRemove` deletes `(change.entityId, blobId)`.
  3. At transaction end, for every distinct `blobId` touched by `blobRefsRemove` in that batch whose `COUNT(*) FROM blob_refs WHERE blob_id = ?` is `0`, record `(blobId, expectedGeneration)` from `blobs` for post-commit cleanup (do **not** unlink inside or race without locking).
- Immediately after transaction commit, for each candidate `(blobId, expectedGeneration)`:
  1. Acquire the per-`blobId` lock.
  2. Re-check inside a serialized SQLite transaction that `COUNT(*) FROM blob_refs WHERE blob_id = ?` is still `0` **and** `blobs.generation == expectedGeneration`.
  3. Only if both conditions still hold: delete the `blobs` metadata row and unlink the blob file from disk before releasing the per-`blobId` lock. If a concurrent `PUT /v1/blobs/:blobId` incremented `generation` or another `POST /v1/changes` added a reference, skip deletion cleanly so the newly uploaded or newly referenced blob is never lost.
- **Intentional duplicates**: Two distinct books (`bookA.id != bookB.id`) sharing the same file `sha256` share the same `blobId` but hold separate `(bookA.id, blobId)` and `(bookB.id, blobId)` rows. Deleting `bookA` removes only `(bookA.id, blobId)`; ref count stays `1` and the blob remains intact until `bookB` is also deleted.
- **Unreferenced orphan uploads**: A blob uploaded via `PUT /v1/blobs/:blobId` that is never attached to any `POST /v1/changes` (e.g. client crash mid-sync) is eligible for periodic GC only after a grace period (recommended: 24 hours), executed under the same per-`blobId` lock and `generation` + `COUNT(*) == 0` check so concurrent uploads are never prematurely deleted.

---

## 5. Encrypted Entity Payloads (`schemaVersion: 1`)

Every decrypted `ciphertextBase64` payload is a UTF-8 JSON object matching its `entityType` in `sync-protocol/schema/v1.json`. All fields mirror `Liseuse/Sources/Models/LibraryModels.swift` and `ReadingStatus.swift`. Nullable fields (`type | null`) are optional in JSON: both an omitted key and an explicit `null` value are valid and decoded identically.

### 5.1 `BookSyncRecord` (`entityType: "book"`)

| Field | Type | Notes |
| --- | --- | --- |
| `schemaVersion` | `1` (int) | Constant `1` |
| `id` | `UUID` (lowercase) | Canonical book identifier |
| `title` | `string` | Book title |
| `author` | `string \| null` | Optional author |
| `sha256` | `string` (64 hex) | Lowercase SHA-256 of plaintext PDF/EPUB |
| `fileSizeBytes` | `int64` (>= 0) | Plaintext file size in bytes |
| `format` | `"pdf" \| "epub"` | Matches `BookFormat` |
| `pageCount` | `int` (>= 0) | PDF page count or EPUB spine chapter count |
| `currentPageIndex` | `int` (>= 0) | 0-indexed PDF page |
| `currentChapterIndex` | `int` (>= 0) | 0-indexed EPUB chapter |
| `chapterProgressFraction` | `number` (`0.0..1.0`) | Intra-chapter scroll fraction for EPUB |
| `status` | `"toRead" \| "reading" \| "paused" \| "finished"` | Matches all 4 `ReadingStatus` cases (`paused` excluded from "Continuer la lecture") |
| `isFavorite` | `boolean` | Favorite flag |
| `shelfIDs` | `UUID[]` | Lowercase UUIDs of assigned shelves |
| `addedAt` | `ISO-8601 UTC` | Original import timestamp |
| `lastOpenedAt` | `ISO-8601 UTC \| null` | Last opened timestamp |
| `hasThumbnail` | `boolean` | Whether a cover thumbnail exists |
| `blobId` | `string` (64 hex) | `HMAC(blobIdKey, "book:" + sha256)` |
| `thumbnailBlobId` | `string \| null` (64 hex) | `HMAC(blobIdKey, "thumbnail:" + thumbnailSha256)` when `hasThumbnail == true`, else `null` |
| `isIntentionalDuplicate` | `boolean` | `true` when user explicitly confirmed importing a duplicate `sha256` |
| `progressRevision` | `int` (>= 0) | Monotonic revision counter bumped on every reading progress/status edit |
| `progressBaseRevision` | `int` (>= 0) | Last synced `progressRevision` observed prior to this edit |
| `progressUpdatedAt` | `ISO-8601 UTC` | Timestamp of the progress mutation |
| `progressDeviceId` | `UUID` (lowercase) | Originating device UUID |
| `progressDeviceName` | `string` | Human-readable device label for UI toast/conflict banner |
| `metadataUpdatedAt` | `ISO-8601 UTC` | Timestamp of last metadata/catalog edit |
| `deletedAt` | `ISO-8601 UTC \| null` | Non-null marks a **Supprimer partout** tombstone |
| `mergedIntoBookId` | `UUID \| null` | Optional canonical `Book.id` when tombstoned by offline `sha256` deduplication |

### 5.2 `ShelfSyncRecord` (`entityType: "shelf"`)

`schemaVersion` (`1`), `id` (`UUID`), `name` (`string`), `createdAt` (`ISO-8601 UTC`), `sortOrder` (`int`), `updatedAt` (`ISO-8601 UTC`), `deletedAt` (`ISO-8601 UTC | null`).

### 5.3 `BookmarkSyncRecord` (`entityType: "bookmark"`)

`schemaVersion` (`1`), `id` (`UUID`), `bookID` (`UUID`, preserving exact iOS key name `bookID`), `pageIndex` (`int >= 0`), `excerpt` (`string | null`), `createdAt` (`ISO-8601 UTC`), `chapterProgressFraction` (`number 0..1 | null`), `chapterTitle` (`string | null`), `updatedAt` (`ISO-8601 UTC`), `deletedAt` (`ISO-8601 UTC | null`).

### 5.4 `ReadingSessionSyncRecord` (`entityType: "reading_session"`)

`schemaVersion` (`1`), `id` (`UUID`), `bookID` (`UUID`), `startedAt` (`ISO-8601 UTC`), `endedAt` (`ISO-8601 UTC`), `activeDurationSeconds` (`number >= 0`).
- **Immutable timing & never deleted**: `startedAt`, `endedAt`, and `activeDurationSeconds` are immutable and sessions are **never** tombstoned or deleted when a book is deleted.
- **Canonical book-merge remapping**: The sole permitted mutation for an existing `session.id` is remapping `bookID` from a deduplicated loser `L.id` to the canonical winner `W.id` during offline same-`sha256` book deduplication (§6.1).

### 5.5 `WebSourceSyncRecord` (`entityType: "web_source"`)

`schemaVersion` (`1`), `id` (`UUID`), `name` (`string`), `baseURLString` (`HttpsWebSourceUrl`: `https://...` allowing query strings `?`, forbidding embedded credentials and fragments `#`), `allowedHosts` (`string[]`), `isEnabled` (`boolean`), `isBuiltIn` (`boolean` — clients sync only user-added custom sources where `isBuiltIn == false`), `createdAt` (`ISO-8601 UTC`), `updatedAt` (`ISO-8601 UTC`), `deletedAt` (`ISO-8601 UTC | null`).

### 5.6 Strict Local-Only Exclusions (NEVER Synced)

The following fields and preferences MUST NEVER appear in any sync payload or be overwritten by sync:
- Per-book local reader overrides: `preferredTheme`, `autoCropMargins`, `prefersReflowMode`.
- `readerPreferences` (`theme`, `pageTransition`, `autoCropMargins`, `twoPageSpreadOnPadLandscape`, `fontFamily`, `fontSizePoints`, `lineSpacing`, `isInternetArchiveEnabled`).
- `evictedBookIDs` (local-only set of evicted book UUIDs).
- `AppAppearanceMode` (Light/Dark), canvas palette (`Ardoise`, `Neutre`, `Papier`, `Azur`, `Sauge`, `Lavande`), Reduced Glass solid mode.
- `EyeProtection` (enabled, intensity, schedule).
- Local vault encryption key and sync queue/cursor state.

---

## 6. Deterministic Merge, Conflict, Eviction & Deletion Rules

### Sync Cycle Ordering & Envelope Verification (Mandatory)

1. **Pull-before-push**: On every sync cycle, clients MUST pull and apply `GET /v1/changes` pages until `hasMore == false` **before** building and pushing local mutations via `POST /v1/changes`.
2. **Inner-vs-outer identity check**: On every pulled `ChangeLogItem`, after AEAD decryption with AAD `liseuse:sync:v1:record:<entityType>:<entityId>:<changeId>`, clients MUST verify decrypted inner `record.id === envelope.entityId` (exact lowercase canonical UUID match). Any mismatch MUST be rejected without mutating local state.
3. **Echo filtering via `changeId`**: Clients MUST persist the set of locally pushed `changeId`s (`pushedChangeIds`) and skip echoed items whose `envelope.changeId ∈ pushedChangeIds`. Clients MUST NEVER skip a pulled change solely because the unauthenticated outer `envelope.deviceId == localDeviceId`.

### 6.1 Offline Same-`sha256` Canonical `Book.id` Merge (Non-Destructive Pairing)

Linking a device that already holds local books NEVER wipes local data. When two active (`deletedAt == null`) books `A` and `B` have identical lowercase `sha256`, different `id`s, and **neither** has `isIntentionalDuplicate == true`:

1. **Select canonical winner `W` and loser `L`**:
   - Compare `addedAt` as UTC epoch milliseconds: earliest wins.
   - Tie-break: lexicographically smaller lowercase UUID string (`id`) wins.
2. **Merge state into `W`**:
   - `shelfIDs`: deduplicated union of `W.shelfIDs` and `L.shelfIDs`.
   - `isFavorite`: `W.isFavorite || L.isFavorite`.
   - `lastOpenedAt`: latest non-null instant of `W.lastOpenedAt` and `L.lastOpenedAt`.
   - `title`, `author`, `hasThumbnail`, `thumbnailBlobId`: take from the record with newer `metadataUpdatedAt` (tie-break: `W`).
   - Progress: if both `W` and `L` have non-trivial differing progress (`currentPageIndex`, `currentChapterIndex`, `chapterProgressFraction`, or `status`), attach a `ProgressConflict` to `W`; otherwise take the non-trivial progress.
3. **Remap child records & propagate across peers**:
   - Every `Bookmark` with `bookID == L.id` is remapped to `bookID = W.id` (bumping `updatedAt` and emitting an updated `bookmark` change).
   - Every `ReadingSession` with `bookID == L.id` is remapped to `bookID = W.id` (preserving `session.id` and immutable timing fields `startedAt`, `endedAt`, `activeDurationSeconds`), AND the merging client MUST emit an updated `reading_session` change for each remapped session so peers and newly paired devices replaying `/v1/changes` from `seq=1` update `bookID` cleanly.
   - Any peer receiving a `BookSyncRecord` tombstone with `mergedIntoBookId = W.id` MUST remap all local `ReadingSession`s and any unsynced local `Bookmark`s referencing `L.id` to `bookID = W.id`.
4. **Tombstone `L` safely without dropping blob refs**:
   - In a single atomic `POST /v1/changes` batch, emit `W` **first** with `blobRefsAdd: [W.blobId]` (and `W.thumbnailBlobId` if present), followed by remapped `bookmark`/`reading_session` changes and `L` tombstoned (`deletedAt = now`, `mergedIntoBookId = W.id`) with `blobRefsRemove: [L.blobId]` (and `L.thumbnailBlobId` if present). Ref count stays `>= 1`.

### 6.2 Non-Conflicting Remote Progress Update & "Revenir" Revision Bump

For each book `B`, a device tracks locally:
- `progressRevision: int` (current local revision on `B`)
- `progressBaseRevision: int` (anchored at `lastSyncedProgressRevision` when the first unsynced local edit is made, and kept anchored at `lastSyncedProgressRevision` across subsequent offline edits until pushed)
- `lastSyncedProgressRevision: int` (highest `progressRevision` confirmed synced with the server)
- `hasLocalUnsyncedProgress: bool` (set `true` on any local reading position/status edit; reset `false` once pushed)

When a remote `BookSyncRecord` `R` arrives for `B` (`R.deletedAt == null`, `envelope.changeId ∉ pushedChangeIds`):
- **Causal descent check**: A non-conflicting remote progress advance occurs **only** when:
  `!hasLocalUnsyncedProgress && R.progressBaseRevision >= B.progressRevision && R.progressRevision > B.progressRevision`
  (If `B` currently has an open `ProgressConflict` and `R` causally supersedes both sides — `R.progressBaseRevision >= max(conflict.local.revision, conflict.remote.revision) && R.progressRevision > max(conflict.local.revision, conflict.remote.revision)` — clear the conflict and apply `R` as a resolved advance.)
- When causal descent holds:
  - Applies identically for **forward** progress, **intentional backward** jumps (e.g. page 120 → page 10), and **status** changes (`toRead`/`reading`/`paused`/`finished`).
  - If `(currentPageIndex, currentChapterIndex, chapterProgressFraction, status)` differs from local `B`:
    1. Save `pendingRevertState = { previousPageIndex, previousChapterIndex, previousChapterProgressFraction, previousStatus, remoteDeviceName: R.progressDeviceName, appliedRemoteRevision: R.progressRevision }`.
    2. Apply `R`'s position, `status`, `progressRevision`, `progressBaseRevision`, `progressUpdatedAt`, `progressDeviceId`, `progressDeviceName` to `B`.
    3. Set `lastSyncedProgressRevision = R.progressRevision`.
    4. Next time the user opens `B`, jump directly to the new position and show a brief, non-blocking toast with a **"Revenir"** action.
  - **When the user clicks "Revenir"**:
    1. Restore `pendingRevertState`'s previous position and status.
    2. Set `progressBaseRevision = max(B.progressRevision, appliedRemoteRevision)`, `progressRevision = max(B.progressRevision, appliedRemoteRevision) + 1`, `progressUpdatedAt = now`, `progressDeviceId = localDeviceId`, `progressDeviceName = localDeviceName`.
    3. Set `hasLocalUnsyncedProgress = true`, clear `pendingRevertState`, persist locally, and push immediately (following pull-before-push) so peers see causal descent and adopt the reverted position instead of jumping back on next open.

### 6.3 True Offline Divergence (Conflict Resolution)

When a remote `BookSyncRecord` `R` arrives for `B` (`R.deletedAt == null`, `envelope.changeId ∉ pushedChangeIds`, `R.progressDeviceId != localDeviceId`) and does **not** satisfy §6.2 causal descent, trigger `ProgressConflict` whenever `R` branches concurrently from `B`:
- **Pre-push local divergence**: `hasLocalUnsyncedProgress == true` AND (`R.progressRevision > lastSyncedProgressRevision` OR (`R.progressRevision == lastSyncedProgressRevision` AND `(currentPageIndex, currentChapterIndex, chapterProgressFraction, status)` differs)), **OR**
- **Post-push concurrent race** (two devices pushed before pulling each other): `!hasLocalUnsyncedProgress` AND:
  - `R.progressBaseRevision < B.progressRevision` AND (`R.progressRevision >= B.progressRevision` OR `R.progressRevision > B.progressBaseRevision`), **OR**
  - `R.progressRevision == B.progressRevision` AND `(currentPageIndex, currentChapterIndex, chapterProgressFraction, status)` differs.

(Older superseded ancestors where `!hasLocalUnsyncedProgress && R.progressRevision <= B.progressBaseRevision && R.progressRevision < B.progressRevision` are ignored.)

When a concurrent branch is detected:
1. If local and remote `(currentPageIndex, currentChapterIndex, chapterProgressFraction, status)` are equal (both devices reached the exact same spot/status): no conflict; converge silently by setting `progressRevision = max(B.progressRevision, R.progressRevision)`, `progressBaseRevision = max(B.progressBaseRevision, R.progressBaseRevision)`, and `lastSyncedProgressRevision = max(lastSyncedProgressRevision, R.progressRevision)`.
2. Otherwise, do **not** overwrite local reading position; store a persistent `ProgressConflict` on `B` comparing:
   - `local`: `{ currentPageIndex, currentChapterIndex, chapterProgressFraction, progressPercent, status, deviceId, deviceName, updatedAt, revision }`
   - `remote`: `{ currentPageIndex, currentChapterIndex, chapterProgressFraction, progressPercent, status, deviceId, deviceName, updatedAt, revision }`
3. Opening `B` displays a **Conflict Choice Banner** showing both entries `(deviceName, position/%, status, timestamp)`.
4. When the user selects either side:
   - Apply the chosen position + status.
   - Set `progressBaseRevision = max(local.revision, remote.revision)` and `progressRevision = max(local.revision, remote.revision) + 1`, `progressUpdatedAt = now`, `progressDeviceId = localDeviceId`, `progressDeviceName = localDeviceName`.
   - Set `hasLocalUnsyncedProgress = true`, clear the `ProgressConflict`, persist locally, and push (following pull-before-push) so all devices see causal descent and converge cleanly.

### 6.4 Metadata, Shelves, Bookmarks, WebSources, Tombstones & ReadingSessions Merge

- **Book metadata** (`title`, `author`, `isFavorite`, `shelfIDs`, `hasThumbnail`, `thumbnailBlobId`): Last-Write-Wins (LWW) by `metadataUpdatedAt` (tie-break: lexicographically higher `changeId`). A book tombstone (`deletedAt != null`) is terminal for that `book.id`.
- **Shelves, Bookmarks, Custom WebSources**: LWW by `updatedAt` (tie-break: higher `changeId`). Tombstone (`deletedAt != null`) removes the entity across devices.
- **Persistent tombstone retention**: Clients MUST retain tombstones durably on disk (e.g., `deletedEntities: Map<(entityType, entityId), { deletedAt, changeId, mergedIntoBookId? }>`) even after hiding/removing deleted entities from active UI collections. Delayed or out-of-order LWW updates with older `updatedAt` / `metadataUpdatedAt` (or any non-tombstone `BookSyncRecord` for a tombstoned `book.id`) MUST be ignored so deleted entities are never resurrected.
- **ReadingSessions**: Set union by `session.id`. Timing fields (`startedAt`, `endedAt`, `activeDurationSeconds`) are immutable and sessions are **never** tombstoned or deleted when a book is deleted so cumulative reading duration and streaks remain accurate. When an updated `ReadingSessionSyncRecord` arrives for an existing `session.id` with a remapped `bookID` (from canonical offline same-`sha256` book deduplication, §6.1), or when a `BookSyncRecord` tombstone arrives with `mergedIntoBookId = W.id`, clients MUST update `session.bookID` from `L.id` to `W.id` (preserving immutable timing fields) and remap any unsynced local `Bookmark`s from `L.id` to `W.id`.

### 6.5 Local Eviction (`evictedBookIDs`) & Deletion Lifecycle

- **Background Auto-Download**:
  - When sync sees an active remote book whose local `.enc` file is absent:
    - If `book.id ∈ evictedBookIDs`: **skip** background download.
    - Otherwise: download `book.blobId`, decrypt with `blobKey` + AAD `liseuse:sync:v1:blob:<blobId>`, verify `SHA-256(plaintext) == book.sha256`, and save into the local encrypted vault.
- **Libérer l'espace sur cet appareil** (local eviction):
  - Deletes local encrypted book `.enc` file only; preserves catalog entry + local thumbnail; adds `book.id` to `evictedBookIDs` (persisted locally across restarts); shows cloud/download badge; emits **no** sync change.
  - Opening an evicted book **online**: downloads on demand, verifies `sha256`, removes `book.id` from `evictedBookIDs`, and opens.
  - Opening an evicted book **offline**: displays a clear French message explaining an internet connection is required.
- **Supprimer partout** (global deletion):
  - Offered alongside eviction when a local file exists; the **only** delete option when a book is already evicted.
  - Removes local `.enc` file + local thumbnail, clears `evictedBookIDs`, removes book from active library, **preserves all `ReadingSession` rows**, tombstones the book's bookmarks, and pushes a tombstoned `BookSyncRecord` (`deletedAt = now`) with `blobRefsRemove: [book.blobId]` (plus `book.thumbnailBlobId` if non-null).
  - VPS removes `(book.id, blobId)` and deletes the encrypted blob file from disk as soon as active ref count drops to `0`.
