import crypto from "node:crypto";

const BEARER_PREFIX = "Bearer ";

export interface BearerAuthenticator {
  verifyHeader(authorizationHeader: string | string[] | undefined): boolean;
}

function sha256Digest(value: string): Buffer {
  return crypto.createHash("sha256").update(value, "utf8").digest();
}

export function createBearerAuthenticator(expectedToken: string): BearerAuthenticator {
  if (typeof expectedToken !== "string" || expectedToken.length === 0) {
    throw new Error("Expected bearer access token must be a non-empty string");
  }
  const expectedDigest = sha256Digest(expectedToken);

  return {
    verifyHeader(authorizationHeader: string | string[] | undefined): boolean {
      if (typeof authorizationHeader !== "string" || !authorizationHeader.startsWith(BEARER_PREFIX)) {
        return false;
      }
      const providedToken = authorizationHeader.slice(BEARER_PREFIX.length);
      if (providedToken.length === 0) {
        return false;
      }
      const providedDigest = sha256Digest(providedToken);
      return crypto.timingSafeEqual(expectedDigest, providedDigest);
    }
  };
}
