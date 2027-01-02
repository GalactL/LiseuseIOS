import type { IncomingMessage } from "node:http";

export interface RateLimitResult {
  allowed: boolean;
  limit: number;
  remaining: number;
  retryAfterSeconds: number;
  resetAtMs: number;
}

interface Bucket {
  count: number;
  resetAtMs: number;
}

export class RateLimiter {
  private readonly windowMs: number;
  private readonly maxRequests: number;
  private readonly maxTrackedKeys: number;
  private readonly buckets = new Map<string, Bucket>();

  constructor(windowMs: number, maxRequests: number, maxTrackedKeys = 10_000) {
    if (!Number.isSafeInteger(windowMs) || windowMs < 1) {
      throw new Error("windowMs must be a positive integer");
    }
    if (!Number.isSafeInteger(maxRequests) || maxRequests < 1) {
      throw new Error("maxRequests must be a positive integer");
    }
    this.windowMs = windowMs;
    this.maxRequests = maxRequests;
    this.maxTrackedKeys = maxTrackedKeys;
  }

  consume(key: string, nowMs = Date.now()): RateLimitResult {
    const existing = this.buckets.get(key);
    if (!existing || nowMs >= existing.resetAtMs) {
      if (!existing && this.buckets.size >= this.maxTrackedKeys) {
        this.evictExpiredOrOldest(nowMs);
      }
      const resetAtMs = nowMs + this.windowMs;
      this.buckets.set(key, { count: 1, resetAtMs });
      return {
        allowed: true,
        limit: this.maxRequests,
        remaining: Math.max(0, this.maxRequests - 1),
        retryAfterSeconds: 0,
        resetAtMs
      };
    }

    if (existing.count < this.maxRequests) {
      existing.count += 1;
      return {
        allowed: true,
        limit: this.maxRequests,
        remaining: Math.max(0, this.maxRequests - existing.count),
        retryAfterSeconds: 0,
        resetAtMs: existing.resetAtMs
      };
    }

    const retryAfterSeconds = Math.max(1, Math.ceil((existing.resetAtMs - nowMs) / 1000));
    return {
      allowed: false,
      limit: this.maxRequests,
      remaining: 0,
      retryAfterSeconds,
      resetAtMs: existing.resetAtMs
    };
  }

  private evictExpiredOrOldest(nowMs: number): void {
    for (const [k, bucket] of this.buckets) {
      if (nowMs >= bucket.resetAtMs) {
        this.buckets.delete(k);
      }
    }
    if (this.buckets.size >= this.maxTrackedKeys) {
      const oldestKey = this.buckets.keys().next().value;
      if (oldestKey !== undefined) {
        this.buckets.delete(oldestKey);
      }
    }
  }
}

export function extractClientIp(req: IncomingMessage, trustProxy: boolean): string {
  if (trustProxy) {
    const rawHeader = req.headers["x-forwarded-for"];
    const joined = Array.isArray(rawHeader) ? rawHeader.join(",") : rawHeader;
    if (typeof joined === "string" && joined.trim().length > 0) {
      const parts = joined
        .split(",")
        .map((part) => part.trim())
        .filter((part) => part.length > 0);
      if (parts.length > 0) {
        // Rightmost entry is appended by the immediate trusted reverse proxy (e.g. Caddy),
        // preventing clients from spoofing rate-limit keys via forged leftmost X-Forwarded-For values.
        return parts[parts.length - 1]!;
      }
    }
  }
  return req.socket.remoteAddress ?? "unknown";
}
