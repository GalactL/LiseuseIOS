import path from "node:path";

export interface SyncServerConfig {
  port: number;
  host: string;
  dataDir: string;
  accessToken: string;
  maxBlobBytes: number;
  maxChangesBodyBytes: number;
  rateLimitWindowMs: number;
  rateLimitMaxRequests: number;
  orphanBlobGraceSeconds: number;
  orphanGcIntervalMs: number;
  trustProxy: boolean;
}

const DEFAULT_PORT = 8787;
const DEFAULT_HOST = "127.0.0.1";
const DEFAULT_DATA_DIR = "./data";
const DEFAULT_MAX_BLOB_BYTES = 536_870_912; // 512 MiB
const DEFAULT_MAX_CHANGES_BODY_BYTES = 10_485_760; // 10 MiB
const DEFAULT_RATE_LIMIT_WINDOW_MS = 60_000;
const DEFAULT_RATE_LIMIT_MAX_REQUESTS = 600;
const DEFAULT_ORPHAN_BLOB_GRACE_SECONDS = 86_400; // 24 hours
const DEFAULT_ORPHAN_GC_INTERVAL_MS = 3_600_000; // 1 hour
const MIN_PRODUCTION_TOKEN_LENGTH = 32;
const FORBIDDEN_TOKEN_CHARS = /[\s\x00-\x1f\x7f]/;

function parseIntegerEnv(
  env: NodeJS.ProcessEnv,
  name: string,
  defaultValue: number,
  min: number,
  max: number
): number {
  const raw = env[name];
  if (raw === undefined || raw.trim() === "") {
    return defaultValue;
  }
  if (!/^\d+$/.test(raw.trim())) {
    throw new Error(`Invalid integer value for ${name}: expected non-negative integer`);
  }
  const parsed = Number.parseInt(raw.trim(), 10);
  if (!Number.isSafeInteger(parsed) || parsed < min || parsed > max) {
    throw new Error(`Invalid ${name}: must be an integer between ${min} and ${max}`);
  }
  return parsed;
}

function parseBooleanEnv(env: NodeJS.ProcessEnv, name: string, defaultValue: boolean): boolean {
  const raw = env[name];
  if (raw === undefined || raw.trim() === "") {
    return defaultValue;
  }
  const normalized = raw.trim().toLowerCase();
  if (normalized === "true" || normalized === "1") {
    return true;
  }
  if (normalized === "false" || normalized === "0") {
    return false;
  }
  throw new Error(`Invalid boolean value for ${name}: expected true/false or 1/0`);
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): SyncServerConfig {
  const nodeEnv = (env.NODE_ENV ?? "production").trim().toLowerCase();
  const isProduction = nodeEnv !== "test" && nodeEnv !== "development";

  const accessToken = env.LISEUSE_ACCESS_TOKEN ?? "";
  if (accessToken.length === 0) {
    throw new Error("LISEUSE_ACCESS_TOKEN is required");
  }
  if (FORBIDDEN_TOKEN_CHARS.test(accessToken)) {
    throw new Error("LISEUSE_ACCESS_TOKEN must not contain whitespace or control characters");
  }
  if (isProduction && accessToken.length < MIN_PRODUCTION_TOKEN_LENGTH) {
    throw new Error(
      `LISEUSE_ACCESS_TOKEN must be at least ${MIN_PRODUCTION_TOKEN_LENGTH} characters in production`
    );
  }

  const host = (env.HOST ?? DEFAULT_HOST).trim();
  if (host.length === 0) {
    throw new Error("HOST must be a non-empty string");
  }

  const rawDataDir = (env.DATA_DIR ?? DEFAULT_DATA_DIR).trim();
  if (rawDataDir.length === 0) {
    throw new Error("DATA_DIR must be a non-empty path");
  }

  return {
    port: parseIntegerEnv(env, "PORT", DEFAULT_PORT, 0, 65_535),
    host,
    dataDir: path.resolve(rawDataDir),
    accessToken,
    maxBlobBytes: parseIntegerEnv(
      env,
      "MAX_BLOB_BYTES",
      DEFAULT_MAX_BLOB_BYTES,
      28,
      Number.MAX_SAFE_INTEGER
    ),
    maxChangesBodyBytes: parseIntegerEnv(
      env,
      "MAX_CHANGES_BODY_BYTES",
      DEFAULT_MAX_CHANGES_BODY_BYTES,
      1024,
      104_857_600
    ),
    rateLimitWindowMs: parseIntegerEnv(
      env,
      "RATE_LIMIT_WINDOW_MS",
      DEFAULT_RATE_LIMIT_WINDOW_MS,
      100,
      86_400_000
    ),
    rateLimitMaxRequests: parseIntegerEnv(
      env,
      "RATE_LIMIT_MAX_REQUESTS",
      DEFAULT_RATE_LIMIT_MAX_REQUESTS,
      1,
      1_000_000
    ),
    orphanBlobGraceSeconds: parseIntegerEnv(
      env,
      "ORPHAN_BLOB_GRACE_SECONDS",
      DEFAULT_ORPHAN_BLOB_GRACE_SECONDS,
      0,
      31_536_000
    ),
    orphanGcIntervalMs: parseIntegerEnv(
      env,
      "ORPHAN_GC_INTERVAL_MS",
      DEFAULT_ORPHAN_GC_INTERVAL_MS,
      0,
      86_400_000
    ),
    trustProxy: parseBooleanEnv(env, "TRUST_PROXY", false)
  };
}
