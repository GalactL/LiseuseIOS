export const PROTOCOL_VERSION = 1 as const;
export const KDF_ALGORITHM = "pbkdf2-hmac-sha256" as const;
export const KDF_DK_LEN = 32 as const;
export const MIN_KDF_ITERATIONS = 600_000;
export const MAX_KDF_ITERATIONS = 10_000_000;
export const MIN_AEAD_COMBINED_BYTES = 28;
export const MIN_AEAD_BASE64_LENGTH = 40;
export const VAULT_SALT_BYTES = 32;
export const VAULT_SALT_BASE64_LENGTH = 44;
export const MAX_CHANGES_PER_BATCH = 200;
export const MIN_CHANGES_LIMIT = 1;
export const MAX_CHANGES_LIMIT = 500;
export const DEFAULT_CHANGES_LIMIT = 200;

export const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export const BLOB_ID_REGEX = /^[0-9a-f]{64}$/;
export const SHA256_HEX_REGEX = /^[0-9a-f]{64}$/;
export const BASE64_STANDARD_REGEX =
  /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{4}|[A-Za-z0-9+/]{3}=|[A-Za-z0-9+/]{2}==)$/;

export const ENTITY_TYPES = [
  "book",
  "shelf",
  "bookmark",
  "reading_session",
  "web_source"
] as const;

export type EntityType = (typeof ENTITY_TYPES)[number];

const ENTITY_TYPE_SET = new Set<string>(ENTITY_TYPES);

export interface ValidatedKdfParams {
  algorithm: typeof KDF_ALGORITHM;
  iterations: number;
  dkLen: typeof KDF_DK_LEN;
}

export interface ValidatedVaultPutRequest {
  protocolVersion: typeof PROTOCOL_VERSION;
  vaultId: string;
  vaultSaltBase64: string;
  kdf: ValidatedKdfParams;
  sentinelCiphertextBase64: string;
}

export interface ValidatedChangeUploadItem {
  changeId: string;
  deviceId: string;
  entityType: EntityType;
  entityId: string;
  ciphertextBase64: string;
  blobRefsAdd: string[];
  blobRefsRemove: string[];
}

export interface ValidatedChangesPostRequest {
  changes: ValidatedChangeUploadItem[];
}

export interface ValidatedChangesQuery {
  since: number;
  limit: number;
}

export type ValidationResult<T> =
  | { ok: true; value: T }
  | { ok: false; error: string; message: string };

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function hasOnlyAllowedKeys(obj: Record<string, unknown>, allowed: ReadonlySet<string>): string | null {
  for (const key of Object.keys(obj)) {
    if (!allowed.has(key)) {
      return key;
    }
  }
  return null;
}

export function decodeStrictBase64(value: unknown): Buffer | null {
  if (typeof value !== "string" || value.length < 4 || !BASE64_STANDARD_REGEX.test(value)) {
    return null;
  }
  const decoded = Buffer.from(value, "base64");
  if (decoded.toString("base64") !== value) {
    return null;
  }
  return decoded;
}

export function isValidUuid(value: unknown): value is string {
  return typeof value === "string" && UUID_REGEX.test(value);
}

export function isValidBlobId(value: unknown): value is string {
  return typeof value === "string" && BLOB_ID_REGEX.test(value);
}

export function isValidSha256Hex(value: unknown): value is string {
  return typeof value === "string" && SHA256_HEX_REGEX.test(value);
}

export function formatUtcTimestamp(date: Date = new Date()): string {
  return date.toISOString();
}

const VAULT_PUT_ALLOWED_KEYS = new Set([
  "protocolVersion",
  "vaultId",
  "vaultSaltBase64",
  "kdf",
  "sentinelCiphertextBase64"
]);

const KDF_ALLOWED_KEYS = new Set(["algorithm", "iterations", "dkLen"]);

export function validateVaultPutRequest(body: unknown): ValidationResult<ValidatedVaultPutRequest> {
  if (!isPlainObject(body)) {
    return { ok: false, error: "bad_request", message: "Request body must be a JSON object" };
  }
  const extraKey = hasOnlyAllowedKeys(body, VAULT_PUT_ALLOWED_KEYS);
  if (extraKey !== null) {
    return { ok: false, error: "bad_request", message: `Unexpected property: ${extraKey}` };
  }

  if (body.protocolVersion !== PROTOCOL_VERSION) {
    return { ok: false, error: "bad_request", message: "protocolVersion must be 1" };
  }

  if (!isValidUuid(body.vaultId)) {
    return {
      ok: false,
      error: "bad_request",
      message: "vaultId must be a lowercase canonical RFC 4122 UUID"
    };
  }

  if (
    typeof body.vaultSaltBase64 !== "string" ||
    body.vaultSaltBase64.length !== VAULT_SALT_BASE64_LENGTH
  ) {
    return {
      ok: false,
      error: "bad_request",
      message: "vaultSaltBase64 must be a 44-character standard Base64 encoding of 32 bytes"
    };
  }
  const saltBytes = decodeStrictBase64(body.vaultSaltBase64);
  if (!saltBytes || saltBytes.length !== VAULT_SALT_BYTES) {
    return {
      ok: false,
      error: "bad_request",
      message: "vaultSaltBase64 must be strict RFC 4648 standard Base64 decoding to 32 bytes"
    };
  }

  if (!isPlainObject(body.kdf)) {
    return { ok: false, error: "bad_request", message: "kdf must be an object" };
  }
  const extraKdfKey = hasOnlyAllowedKeys(body.kdf, KDF_ALLOWED_KEYS);
  if (extraKdfKey !== null) {
    return { ok: false, error: "bad_request", message: `Unexpected kdf property: ${extraKdfKey}` };
  }
  if (body.kdf.algorithm !== KDF_ALGORITHM) {
    return {
      ok: false,
      error: "bad_request",
      message: `kdf.algorithm must be "${KDF_ALGORITHM}"`
    };
  }
  if (
    typeof body.kdf.iterations !== "number" ||
    !Number.isSafeInteger(body.kdf.iterations) ||
    body.kdf.iterations < MIN_KDF_ITERATIONS ||
    body.kdf.iterations > MAX_KDF_ITERATIONS
  ) {
    return {
      ok: false,
      error: "bad_request",
      message: `kdf.iterations must be an integer between ${MIN_KDF_ITERATIONS} and ${MAX_KDF_ITERATIONS}`
    };
  }
  if (body.kdf.dkLen !== KDF_DK_LEN) {
    return { ok: false, error: "bad_request", message: `kdf.dkLen must be ${KDF_DK_LEN}` };
  }

  if (
    typeof body.sentinelCiphertextBase64 !== "string" ||
    body.sentinelCiphertextBase64.length < MIN_AEAD_BASE64_LENGTH
  ) {
    return {
      ok: false,
      error: "bad_request",
      message: "sentinelCiphertextBase64 must be valid standard Base64 of at least 28 bytes"
    };
  }
  const sentinelBytes = decodeStrictBase64(body.sentinelCiphertextBase64);
  if (!sentinelBytes || sentinelBytes.length < MIN_AEAD_COMBINED_BYTES) {
    return {
      ok: false,
      error: "bad_request",
      message: "sentinelCiphertextBase64 must be strict RFC 4648 Base64 decoding to at least 28 bytes"
    };
  }

  return {
    ok: true,
    value: {
      protocolVersion: PROTOCOL_VERSION,
      vaultId: body.vaultId,
      vaultSaltBase64: body.vaultSaltBase64,
      kdf: {
        algorithm: KDF_ALGORITHM,
        iterations: body.kdf.iterations,
        dkLen: KDF_DK_LEN
      },
      sentinelCiphertextBase64: body.sentinelCiphertextBase64
    }
  };
}

const CHANGES_POST_ALLOWED_KEYS = new Set(["changes"]);
const CHANGE_ITEM_ALLOWED_KEYS = new Set([
  "changeId",
  "deviceId",
  "entityType",
  "entityId",
  "ciphertextBase64",
  "blobRefsAdd",
  "blobRefsRemove"
]);

function validateBlobRefArray(
  value: unknown,
  fieldName: string,
  index: number
): ValidationResult<string[]> {
  if (value === undefined) {
    return { ok: true, value: [] };
  }
  if (!Array.isArray(value)) {
    return {
      ok: false,
      error: "bad_request",
      message: `changes[${index}].${fieldName} must be an array of 64-hex blobIds`
    };
  }
  const seen = new Set<string>();
  const result: string[] = [];
  for (let i = 0; i < value.length; i += 1) {
    const item = value[i];
    if (!isValidBlobId(item)) {
      return {
        ok: false,
        error: "bad_request",
        message: `changes[${index}].${fieldName}[${i}] must be a 64-character lowercase hex blobId`
      };
    }
    if (seen.has(item)) {
      return {
        ok: false,
        error: "bad_request",
        message: `changes[${index}].${fieldName} must not contain duplicate blobIds`
      };
    }
    seen.add(item);
    result.push(item);
  }
  return { ok: true, value: result };
}

export function validateChangesPostRequest(
  body: unknown
): ValidationResult<ValidatedChangesPostRequest> {
  if (!isPlainObject(body)) {
    return { ok: false, error: "bad_request", message: "Request body must be a JSON object" };
  }
  const extraRootKey = hasOnlyAllowedKeys(body, CHANGES_POST_ALLOWED_KEYS);
  if (extraRootKey !== null) {
    return { ok: false, error: "bad_request", message: `Unexpected property: ${extraRootKey}` };
  }
  if (!Array.isArray(body.changes)) {
    return { ok: false, error: "bad_request", message: "changes must be an array" };
  }
  if (body.changes.length > MAX_CHANGES_PER_BATCH) {
    return {
      ok: false,
      error: "bad_request",
      message: `changes batch exceeds maximum of ${MAX_CHANGES_PER_BATCH} items`
    };
  }

  const validated: ValidatedChangeUploadItem[] = [];
  for (let i = 0; i < body.changes.length; i += 1) {
    const raw = body.changes[i];
    if (!isPlainObject(raw)) {
      return {
        ok: false,
        error: "bad_request",
        message: `changes[${i}] must be an object`
      };
    }
    const extraKey = hasOnlyAllowedKeys(raw, CHANGE_ITEM_ALLOWED_KEYS);
    if (extraKey !== null) {
      return {
        ok: false,
        error: "bad_request",
        message: `changes[${i}] contains unexpected property: ${extraKey}`
      };
    }
    if (!isValidUuid(raw.changeId)) {
      return {
        ok: false,
        error: "bad_request",
        message: `changes[${i}].changeId must be a lowercase canonical UUID`
      };
    }
    if (!isValidUuid(raw.deviceId)) {
      return {
        ok: false,
        error: "bad_request",
        message: `changes[${i}].deviceId must be a lowercase canonical UUID`
      };
    }
    if (typeof raw.entityType !== "string" || !ENTITY_TYPE_SET.has(raw.entityType)) {
      return {
        ok: false,
        error: "bad_request",
        message: `changes[${i}].entityType must be one of: ${ENTITY_TYPES.join(", ")}`
      };
    }
    if (!isValidUuid(raw.entityId)) {
      return {
        ok: false,
        error: "bad_request",
        message: `changes[${i}].entityId must be a lowercase canonical UUID`
      };
    }
    if (
      typeof raw.ciphertextBase64 !== "string" ||
      raw.ciphertextBase64.length < MIN_AEAD_BASE64_LENGTH
    ) {
      return {
        ok: false,
        error: "bad_request",
        message: `changes[${i}].ciphertextBase64 must be valid standard Base64 of at least 28 bytes`
      };
    }
    const cipherBytes = decodeStrictBase64(raw.ciphertextBase64);
    if (!cipherBytes || cipherBytes.length < MIN_AEAD_COMBINED_BYTES) {
      return {
        ok: false,
        error: "bad_request",
        message: `changes[${i}].ciphertextBase64 must be strict RFC 4648 Base64 decoding to at least 28 bytes`
      };
    }

    const addResult = validateBlobRefArray(raw.blobRefsAdd, "blobRefsAdd", i);
    if (!addResult.ok) {
      return addResult;
    }
    const removeResult = validateBlobRefArray(raw.blobRefsRemove, "blobRefsRemove", i);
    if (!removeResult.ok) {
      return removeResult;
    }

    validated.push({
      changeId: raw.changeId,
      deviceId: raw.deviceId,
      entityType: raw.entityType as EntityType,
      entityId: raw.entityId,
      ciphertextBase64: raw.ciphertextBase64,
      blobRefsAdd: addResult.value,
      blobRefsRemove: removeResult.value
    });
  }

  return { ok: true, value: { changes: validated } };
}

export function validateChangesQuery(
  searchParams: URLSearchParams
): ValidationResult<ValidatedChangesQuery> {
  const rawSince = searchParams.get("since");
  let since = 0;
  if (rawSince !== null) {
    if (!/^\d+$/.test(rawSince)) {
      return {
        ok: false,
        error: "bad_request",
        message: "since must be a non-negative integer"
      };
    }
    since = Number.parseInt(rawSince, 10);
    if (!Number.isSafeInteger(since) || since < 0) {
      return {
        ok: false,
        error: "bad_request",
        message: "since must be a non-negative safe integer"
      };
    }
  }

  const rawLimit = searchParams.get("limit");
  let limit = DEFAULT_CHANGES_LIMIT;
  if (rawLimit !== null) {
    if (!/^\d+$/.test(rawLimit)) {
      return {
        ok: false,
        error: "bad_request",
        message: `limit must be an integer between ${MIN_CHANGES_LIMIT} and ${MAX_CHANGES_LIMIT}`
      };
    }
    limit = Number.parseInt(rawLimit, 10);
    if (!Number.isSafeInteger(limit) || limit < MIN_CHANGES_LIMIT || limit > MAX_CHANGES_LIMIT) {
      return {
        ok: false,
        error: "bad_request",
        message: `limit must be an integer between ${MIN_CHANGES_LIMIT} and ${MAX_CHANGES_LIMIT}`
      };
    }
  }

  return { ok: true, value: { since, limit } };
}
