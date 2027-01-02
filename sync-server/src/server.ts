import crypto from "node:crypto";
import fs from "node:fs";
import fsp from "node:fs/promises";
import http, { type IncomingMessage, type ServerResponse } from "node:http";
import type { AddressInfo } from "node:net";
import { createBearerAuthenticator } from "./auth.js";
import type { SyncServerConfig } from "./config.js";
import { extractClientIp, RateLimiter } from "./rateLimit.js";
import {
  MissingBlobError,
  SyncStorage,
  VaultAlreadyInitializedError,
  VaultNotInitializedError
} from "./storage.js";
import {
  isValidBlobId,
  isValidSha256Hex,
  MIN_AEAD_COMBINED_BYTES,
  PROTOCOL_VERSION,
  validateChangesPostRequest,
  validateChangesQuery,
  validateVaultPutRequest
} from "./validation.js";

export interface SyncServerOptions {
  onBeforeZeroRefCleanup?: (blobId: string, expectedGeneration: number) => Promise<void>;
  now?: () => number;
}

export interface SyncServerAddress {
  host: string;
  port: number;
  url: string;
}

export interface SyncServerHandle {
  server: http.Server;
  storage: SyncStorage;
  config: SyncServerConfig;
  listen(): Promise<SyncServerAddress>;
  close(): Promise<void>;
  cleanupOrphanBlobs(nowMs?: number): Promise<string[]>;
}

class PayloadTooLargeError extends Error {
  constructor(message = "Request payload exceeds maximum allowed size") {
    super(message);
    this.name = "PayloadTooLargeError";
  }
}

class BadJsonError extends Error {
  constructor(message = "Request body must be valid JSON") {
    super(message);
    this.name = "BadJsonError";
  }
}

function sendJson(
  res: ServerResponse,
  statusCode: number,
  body: unknown,
  extraHeaders?: Record<string, string>
): void {
  if (res.headersSent) {
    return;
  }
  const payload = Buffer.from(JSON.stringify(body), "utf8");
  res.writeHead(statusCode, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": String(payload.length),
    "X-Content-Type-Options": "nosniff",
    "Cache-Control": "no-store",
    ...extraHeaders
  });
  res.end(payload);
}

function sendError(
  res: ServerResponse,
  statusCode: number,
  error: string,
  message: string,
  extraBody?: Record<string, unknown>,
  extraHeaders?: Record<string, string>
): void {
  sendJson(res, statusCode, { error, message, ...extraBody }, extraHeaders);
}

async function readJsonBody(req: IncomingMessage, maxBytes: number): Promise<unknown> {
  const contentLengthHeader = req.headers["content-length"];
  if (typeof contentLengthHeader === "string" && /^\d+$/.test(contentLengthHeader.trim())) {
    const declared = Number.parseInt(contentLengthHeader.trim(), 10);
    if (declared > maxBytes) {
      req.resume();
      throw new PayloadTooLargeError();
    }
  }

  return new Promise<unknown>((resolve, reject) => {
    const chunks: Buffer[] = [];
    let totalBytes = 0;
    let settled = false;

    const fail = (err: Error) => {
      if (!settled) {
        settled = true;
        reject(err);
      }
    };

    req.on("data", (chunk: Buffer) => {
      if (settled) {
        return;
      }
      totalBytes += chunk.length;
      if (totalBytes > maxBytes) {
        req.pause();
        fail(new PayloadTooLargeError());
        return;
      }
      chunks.push(chunk);
    });

    req.on("end", () => {
      if (settled) {
        return;
      }
      settled = true;
      const text = Buffer.concat(chunks, totalBytes).toString("utf8");
      if (text.trim().length === 0) {
        reject(new BadJsonError("Request body is empty"));
        return;
      }
      try {
        resolve(JSON.parse(text));
      } catch {
        reject(new BadJsonError("Request body is not valid JSON"));
      }
    });

    req.on("error", (err) => {
      fail(err);
    });

    req.on("aborted", () => {
      fail(new Error("Request stream aborted"));
    });
  });
}

async function streamBlobToTempFile(
  req: IncomingMessage,
  tempFilePath: string,
  maxBytes: number
): Promise<{ sizeBytes: number; sha256Hex: string }> {
  const contentLengthHeader = req.headers["content-length"];
  if (typeof contentLengthHeader === "string" && /^\d+$/.test(contentLengthHeader.trim())) {
    const declared = Number.parseInt(contentLengthHeader.trim(), 10);
    if (declared > maxBytes) {
      req.resume();
      throw new PayloadTooLargeError();
    }
  }

  const hash = crypto.createHash("sha256");
  const writeStream = fs.createWriteStream(tempFilePath, { flags: "wx", mode: 0o600 });

  return new Promise<{ sizeBytes: number; sha256Hex: string }>((resolve, reject) => {
    let sizeBytes = 0;
    let settled = false;

    const cleanupAndReject = (err: Error) => {
      if (settled) {
        return;
      }
      settled = true;
      req.unpipe();
      writeStream.destroy();
      const unlinkAndReject = async () => {
        if (!writeStream.closed) {
          await new Promise<void>((resolveClose) => {
            writeStream.once("close", () => resolveClose());
          });
        }
        await fsp.unlink(tempFilePath).catch(() => {});
        reject(err);
      };
      void unlinkAndReject();
    };

    writeStream.on("error", (err) => {
      cleanupAndReject(err);
    });

    req.on("data", (chunk: Buffer) => {
      if (settled) {
        return;
      }
      sizeBytes += chunk.length;
      if (sizeBytes > maxBytes) {
        req.pause();
        cleanupAndReject(new PayloadTooLargeError());
        return;
      }
      hash.update(chunk);
      if (!writeStream.write(chunk)) {
        req.pause();
        writeStream.once("drain", () => {
          if (!settled) {
            req.resume();
          }
        });
      }
    });

    req.on("end", () => {
      if (settled) {
        return;
      }
      writeStream.end(() => {
        if (settled) {
          return;
        }
        settled = true;
        resolve({
          sizeBytes,
          sha256Hex: hash.digest("hex")
        });
      });
    });

    req.on("error", (err) => {
      cleanupAndReject(err);
    });

    req.on("aborted", () => {
      cleanupAndReject(new Error("Upload stream aborted by client"));
    });
  });
}

function getSingleHeader(
  req: IncomingMessage,
  name: string
): string | undefined {
  const value = req.headers[name.toLowerCase()];
  if (typeof value === "string") {
    return value;
  }
  return undefined;
}

export function createSyncServer(
  config: SyncServerConfig,
  options: SyncServerOptions = {}
): SyncServerHandle {
  const storage = new SyncStorage({
    dataDir: config.dataDir,
    orphanBlobGraceSeconds: config.orphanBlobGraceSeconds,
    onBeforeZeroRefCleanup: options.onBeforeZeroRefCleanup
  });
  const auth = createBearerAuthenticator(config.accessToken);
  const rateLimiter = new RateLimiter(config.rateLimitWindowMs, config.rateLimitMaxRequests);
  const nowFn = options.now ?? Date.now;

  let gcTimer: NodeJS.Timeout | null = null;
  if (config.orphanGcIntervalMs > 0) {
    gcTimer = setInterval(() => {
      void storage.cleanupOrphanBlobs(nowFn()).catch(() => {});
    }, config.orphanGcIntervalMs);
    gcTimer.unref();
  }

  const handleRequest = async (req: IncomingMessage, res: ServerResponse): Promise<void> => {
    const method = req.method ?? "GET";
    let parsedUrl: URL;
    try {
      parsedUrl = new URL(req.url ?? "/", "http://localhost");
    } catch {
      sendError(res, 400, "bad_request", "Malformed request URL");
      return;
    }

    const pathname = parsedUrl.pathname;

    // Rate limiting applies before auth so unauthenticated brute-force attempts are throttled too.
    const clientIp = extractClientIp(req, config.trustProxy);
    const rateResult = rateLimiter.consume(clientIp, nowFn());
    if (!rateResult.allowed) {
      sendError(
        res,
        429,
        "rate_limited",
        "Too many requests; please retry later",
        undefined,
        {
          "Retry-After": String(rateResult.retryAfterSeconds)
        }
      );
      return;
    }

    // Public health check endpoint
    if (pathname === "/v1/health") {
      if (method !== "GET") {
        sendError(res, 405, "method_not_allowed", "Only GET is supported on /v1/health", undefined, {
          Allow: "GET"
        });
        return;
      }
      sendJson(res, 200, { status: "ok", protocolVersion: PROTOCOL_VERSION });
      return;
    }

    // All other endpoints require valid constant-time Bearer token authentication.
    if (!auth.verifyHeader(req.headers.authorization)) {
      sendError(res, 401, "unauthorized", "Missing or invalid Bearer access token", undefined, {
        "WWW-Authenticate": 'Bearer realm="liseuse-sync"'
      });
      return;
    }

    // /v1/vault
    if (pathname === "/v1/vault") {
      if (method === "GET") {
        const vault = storage.getVault();
        if (!vault) {
          sendError(res, 404, "not_found", "Vault has not been initialized");
          return;
        }
        sendJson(res, 200, vault);
        return;
      }

      if (method === "PUT") {
        const maxVaultBodyBytes = Math.min(config.maxChangesBodyBytes, 1_048_576);
        let body: unknown;
        try {
          body = await readJsonBody(req, maxVaultBodyBytes);
        } catch (err) {
          if (err instanceof PayloadTooLargeError) {
            sendError(res, 413, "payload_too_large", err.message, undefined, {
              Connection: "close"
            });
            return;
          }
          if (err instanceof BadJsonError) {
            sendError(res, 400, "bad_request", err.message);
            return;
          }
          throw err;
        }

        const validation = validateVaultPutRequest(body);
        if (!validation.ok) {
          sendError(res, 400, validation.error, validation.message);
          return;
        }

        try {
          const created = storage.putVault(validation.value);
          sendJson(res, 201, created);
        } catch (err) {
          if (err instanceof VaultAlreadyInitializedError) {
            sendError(res, 409, "vault_already_initialized", err.message);
            return;
          }
          throw err;
        }
        return;
      }

      if (method === "DELETE") {
        const confirmHeader = getSingleHeader(req, "x-liseuse-confirm-reset");
        if (confirmHeader !== "true") {
          sendError(
            res,
            400,
            "missing_confirm_header",
            'Header "X-Liseuse-Confirm-Reset: true" is required to reset the vault'
          );
          return;
        }
        await storage.resetVault();
        sendJson(res, 200, { reset: true });
        return;
      }

      sendError(res, 405, "method_not_allowed", "Method not allowed on /v1/vault", undefined, {
        Allow: "GET, PUT, DELETE"
      });
      return;
    }

    // /v1/changes
    if (pathname === "/v1/changes") {
      if (method === "GET") {
        const queryValidation = validateChangesQuery(parsedUrl.searchParams);
        if (!queryValidation.ok) {
          sendError(res, 400, queryValidation.error, queryValidation.message);
          return;
        }

        try {
          const page = storage.getChanges(queryValidation.value.since, queryValidation.value.limit);
          sendJson(res, 200, page);
        } catch (err) {
          if (err instanceof VaultNotInitializedError) {
            sendError(res, 409, "vault_not_initialized", err.message);
            return;
          }
          throw err;
        }
        return;
      }

      if (method === "POST") {
        let body: unknown;
        try {
          body = await readJsonBody(req, config.maxChangesBodyBytes);
        } catch (err) {
          if (err instanceof PayloadTooLargeError) {
            sendError(res, 413, "payload_too_large", err.message, undefined, {
              Connection: "close"
            });
            return;
          }
          if (err instanceof BadJsonError) {
            sendError(res, 400, "bad_request", err.message);
            return;
          }
          throw err;
        }

        const validation = validateChangesPostRequest(body);
        if (!validation.ok) {
          sendError(res, 400, validation.error, validation.message);
          return;
        }

        try {
          const result = await storage.postChanges(validation.value.changes);
          sendJson(res, 200, result);
        } catch (err) {
          if (err instanceof VaultNotInitializedError) {
            sendError(res, 409, "vault_not_initialized", err.message);
            return;
          }
          if (err instanceof MissingBlobError) {
            sendError(res, 409, "missing_blob", err.message, {
              missingBlobIds: err.missingBlobIds
            });
            return;
          }
          throw err;
        }
        return;
      }

      sendError(res, 405, "method_not_allowed", "Method not allowed on /v1/changes", undefined, {
        Allow: "GET, POST"
      });
      return;
    }

    // /v1/blobs/:blobId
    if (pathname.startsWith("/v1/blobs/")) {
      const blobId = pathname.slice("/v1/blobs/".length);
      if (blobId.includes("/") || !isValidBlobId(blobId)) {
        sendError(
          res,
          400,
          "invalid_blob_id",
          "blobId must be a 64-character lowercase hexadecimal string"
        );
        return;
      }

      if (method === "HEAD") {
        const meta = storage.getBlobMetadata(blobId);
        if (!meta) {
          res.writeHead(404, {
            "X-Content-Type-Options": "nosniff",
            "Cache-Control": "no-store"
          });
          res.end();
          return;
        }
        res.writeHead(200, {
          "Content-Type": "application/octet-stream",
          "Content-Length": String(meta.sizeBytes),
          "X-Blob-Sha256": meta.ciphertextSha256,
          "X-Content-Type-Options": "nosniff",
          "Cache-Control": "no-store"
        });
        res.end();
        return;
      }

      if (method === "GET") {
        const meta = storage.getBlobMetadata(blobId);
        if (!meta) {
          sendError(res, 404, "not_found", "Blob not found");
          return;
        }

        const filePath = storage.getBlobFilePath(blobId);
        let fileHandle: fsp.FileHandle;
        try {
          fileHandle = await fsp.open(filePath, "r");
        } catch (err) {
          const code = (err as NodeJS.ErrnoException).code;
          if (code === "ENOENT") {
            sendError(res, 404, "not_found", "Blob not found");
            return;
          }
          throw err;
        }

        const stat = await fileHandle.stat();
        res.writeHead(200, {
          "Content-Type": "application/octet-stream",
          "Content-Length": String(stat.size),
          "X-Blob-Sha256": meta.ciphertextSha256,
          "X-Content-Type-Options": "nosniff",
          "Cache-Control": "no-store"
        });

        const readStream = fileHandle.createReadStream();
        await new Promise<void>((resolve, reject) => {
          let settled = false;
          const finish = () => {
            if (!settled) {
              settled = true;
              void fileHandle.close().catch(() => {});
              resolve();
            }
          };
          readStream.on("error", (err) => {
            if (!settled) {
              settled = true;
              void fileHandle.close().catch(() => {});
              reject(err);
            }
          });
          res.once("finish", finish);
          res.once("close", () => {
            readStream.destroy();
            finish();
          });
          readStream.pipe(res);
        });
        return;
      }

      if (method === "PUT") {
        if (!storage.isVaultInitialized()) {
          req.resume();
          sendError(res, 409, "vault_not_initialized", "Vault has not been initialized yet");
          return;
        }

        const expectedShaHeader = getSingleHeader(req, "x-blob-sha256");
        if (expectedShaHeader !== undefined && !isValidSha256Hex(expectedShaHeader)) {
          req.resume();
          sendError(
            res,
            400,
            "checksum_mismatch",
            "X-Blob-Sha256 header must be a 64-character lowercase hexadecimal SHA-256 digest"
          );
          return;
        }

        const startEpoch = storage.getVaultEpoch();
        const tempFilePath = storage.createTempBlobPath(blobId);

        let streamed: { sizeBytes: number; sha256Hex: string };
        try {
          streamed = await streamBlobToTempFile(req, tempFilePath, config.maxBlobBytes);
        } catch (err) {
          if (err instanceof PayloadTooLargeError) {
            sendError(res, 413, "payload_too_large", err.message, undefined, {
              Connection: "close"
            });
            return;
          }
          throw err;
        }

        if (streamed.sizeBytes < MIN_AEAD_COMBINED_BYTES) {
          await fsp.unlink(tempFilePath).catch(() => {});
          sendError(
            res,
            400,
            "bad_request",
            `Encrypted blob must be at least ${MIN_AEAD_COMBINED_BYTES} bytes`
          );
          return;
        }

        if (expectedShaHeader !== undefined && streamed.sha256Hex !== expectedShaHeader) {
          await fsp.unlink(tempFilePath).catch(() => {});
          sendError(
            res,
            400,
            "checksum_mismatch",
            "Uploaded blob ciphertext SHA-256 does not match X-Blob-Sha256 header"
          );
          return;
        }

        try {
          const saved = await storage.commitBlob(
            blobId,
            tempFilePath,
            streamed.sizeBytes,
            streamed.sha256Hex,
            startEpoch
          );
          sendJson(res, 200, saved);
        } catch (err) {
          await fsp.unlink(tempFilePath).catch(() => {});
          if (err instanceof VaultNotInitializedError) {
            sendError(res, 409, "vault_not_initialized", err.message);
            return;
          }
          throw err;
        }
        return;
      }

      sendError(
        res,
        405,
        "method_not_allowed",
        "Method not allowed on /v1/blobs/:blobId",
        undefined,
        { Allow: "HEAD, GET, PUT" }
      );
      return;
    }

    sendError(res, 404, "not_found", "Endpoint not found");
  };

  const server = http.createServer((req, res) => {
    void handleRequest(req, res).catch(() => {
      if (!res.headersSent) {
        sendError(res, 500, "internal_error", "Internal server error");
      } else if (!res.writableEnded) {
        res.destroy();
      }
    });
  });

  // Prevent slowloris while permitting large blob uploads over modest connections.
  server.headersTimeout = 30_000;
  server.requestTimeout = 0;

  let closed = false;

  return {
    server,
    storage,
    config,
    listen(): Promise<SyncServerAddress> {
      return new Promise<SyncServerAddress>((resolve, reject) => {
        const onError = (err: Error) => {
          server.off("listening", onListening);
          reject(err);
        };
        const onListening = () => {
          server.off("error", onError);
          const addr = server.address() as AddressInfo;
          const host = addr.address.includes(":") ? `[${addr.address}]` : addr.address;
          resolve({
            host: addr.address,
            port: addr.port,
            url: `http://${host}:${addr.port}`
          });
        };
        server.once("error", onError);
        server.once("listening", onListening);
        server.listen(config.port, config.host);
      });
    },
    async close(): Promise<void> {
      if (closed) {
        return;
      }
      closed = true;
      if (gcTimer !== null) {
        clearInterval(gcTimer);
        gcTimer = null;
      }
      if (server.listening) {
        await new Promise<void>((resolve, reject) => {
          server.close((err) => {
            if (err) {
              reject(err);
            } else {
              resolve();
            }
          });
          server.closeIdleConnections();
        });
      }
      storage.close();
    },
    cleanupOrphanBlobs(nowMs?: number): Promise<string[]> {
      return storage.cleanupOrphanBlobs(nowMs);
    }
  };
}
