import {
  SignJWT,
  createLocalJWKSet,
  decodeProtectedHeader,
  importPKCS8,
  jwtVerify,
  type JSONWebKeySet,
} from "jose";
import { getAppleBundleId, type Env } from "../env";
import { AppError } from "../types";
import type {
  AppleTokenExchangeResult,
  SIWAVerifier,
  VerifiedAppleIdentity,
  VerifyIdentityOptions,
} from "./siwa-verifier";

const APPLE_ISSUER = "https://appleid.apple.com";
const APPLE_JWKS_URL = "https://appleid.apple.com/auth/keys";
const APPLE_TOKEN_URL = "https://appleid.apple.com/auth/token";
const APPLE_REVOKE_URL = "https://appleid.apple.com/auth/revoke";
const APPLE_JWKS_KV_KEY = "apple:jwks";
const APPLE_JWKS_TTL_SECONDS = 6 * 60 * 60; // 6 hours
const JWKS_FORCE_REFRESH_COOLDOWN_MS = 60 * 1000; // 60s cooldown guards Free Tier KV write cap

let lastJwksForceRefreshMs = 0;

export function clearAppleJwksCooldownForTests(): void {
  lastJwksForceRefreshMs = 0;
}

interface AppleTokenResponse {
  access_token?: string;
  refresh_token?: string;
  error?: string;
}

/**
 * Production Sign in with Apple verifier (docs/03-cloud-backend.md Section 8 & docs/08 Section 4).
 *
 * - Caches Apple JWKS in KV (`apple:jwks`) for 6 hours and refreshes once on unknown `kid`.
 * - Verifies RS256 signature, issuer, bundle audience, expiration, and optional freshness window.
 * - Signs ES256 Apple `client_secret` JWTs using `APPLE_PRIVATE_KEY_P8`.
 * - Exchanges authorization codes at `/auth/token` and revokes refresh tokens at `/auth/revoke`.
 */
export class LiveAppleSIWAVerifier implements SIWAVerifier {
  private readonly env: Env;
  private readonly fetchImpl: typeof fetch;

  constructor(env: Env, fetchImpl: typeof fetch = fetch) {
    this.env = env;
    this.fetchImpl = fetchImpl;
  }

  public async verifyIdentityToken(
    identityToken: string,
    options?: VerifyIdentityOptions,
  ): Promise<VerifiedAppleIdentity> {
    const nowMs = options?.nowMs ?? Date.now();
    const bundleId = getAppleBundleId(this.env);

    let kid: string | undefined;
    try {
      const header = decodeProtectedHeader(identityToken);
      kid = typeof header.kid === "string" ? header.kid : undefined;
    } catch (err: unknown) {
      throw new AppError({
        status: 401,
        code: "UNAUTHORIZED",
        userMessage: "We could not verify your Apple sign-in. Please try again.",
        internalMessage: err instanceof Error ? err.message : "Invalid JWT header.",
      });
    }

    let jwks = await this.loadAppleJwks(false);
    const hasKid = kid
      ? jwks.keys.some((key) => typeof key.kid === "string" && key.kid === kid)
      : true;

    if (!hasKid) {
      // Refresh cached JWKS once when token presents an unknown key id.
      jwks = await this.loadAppleJwks(true);
    }

    const keySet = createLocalJWKSet(jwks);

    try {
      const { payload } = await jwtVerify(identityToken, keySet, {
        algorithms: ["RS256"],
        issuer: APPLE_ISSUER,
        audience: bundleId,
        currentDate: new Date(nowMs),
      });

      const appleSub = typeof payload.sub === "string" ? payload.sub : "";
      const issuedAtSec = typeof payload.iat === "number" ? payload.iat : 0;
      const expiresAtSec = typeof payload.exp === "number" ? payload.exp : 0;
      const email = typeof payload["email"] === "string" ? payload["email"] : null;

      if (!appleSub || issuedAtSec <= 0 || expiresAtSec <= 0) {
        throw new Error("Apple identity token missing required sub/iat/exp claims.");
      }

      const issuedAtMs = issuedAtSec * 1000;
      const expiresAtMs = expiresAtSec * 1000;

      if (options?.maxAgeSeconds !== undefined) {
        const ageSeconds = (nowMs - issuedAtMs) / 1000;
        if (ageSeconds > options.maxAgeSeconds || ageSeconds < -60) {
          throw new AppError({
            status: 401,
            code: "UNAUTHORIZED",
            userMessage: "Please confirm with Sign in with Apple again before deleting your account.",
            internalMessage: `Apple identity token too old (${ageSeconds}s > ${options.maxAgeSeconds}s).`,
          });
        }
      }

      return {
        appleSub,
        email,
        issuedAtMs,
        expiresAtMs,
      };
    } catch (err: unknown) {
      if (err instanceof AppError) {
        throw err;
      }
      throw new AppError({
        status: 401,
        code: "UNAUTHORIZED",
        userMessage: "We could not verify your Apple sign-in. Please try again.",
        internalMessage: err instanceof Error ? err.message : "Apple SIWA verification failed.",
      });
    }
  }

  public async exchangeAuthorizationCode(
    authorizationCode: string,
  ): Promise<AppleTokenExchangeResult> {
    const clientSecret = await this.createAppleClientSecret();
    const bundleId = getAppleBundleId(this.env);

    const body = new URLSearchParams({
      client_id: bundleId,
      client_secret: clientSecret,
      code: authorizationCode,
      grant_type: "authorization_code",
    });

    const response = await this.fetchImpl(APPLE_TOKEN_URL, {
      method: "POST",
      headers: {
        "content-type": "application/x-www-form-urlencoded",
      },
      body: body.toString(),
    });

    if (!response.ok) {
      throw new AppError({
        status: 401,
        code: "UNAUTHORIZED",
        userMessage: "We could not complete Apple sign-in. Please try again.",
        internalMessage: `Apple /auth/token returned HTTP ${response.status}.`,
      });
    }

    const json = (await response.json()) as AppleTokenResponse;
    if (json.error) {
      throw new AppError({
        status: 401,
        code: "UNAUTHORIZED",
        userMessage: "We could not complete Apple sign-in. Please try again.",
        internalMessage: `Apple /auth/token error: ${json.error}`,
      });
    }

    return {
      refreshToken: typeof json.refresh_token === "string" ? json.refresh_token : null,
      accessToken: typeof json.access_token === "string" ? json.access_token : null,
    };
  }

  public async revokeRefreshToken(refreshToken: string): Promise<void> {
    const clientSecret = await this.createAppleClientSecret();
    const bundleId = getAppleBundleId(this.env);

    const body = new URLSearchParams({
      client_id: bundleId,
      client_secret: clientSecret,
      token: refreshToken,
      token_type_hint: "refresh_token",
    });

    const response = await this.fetchImpl(APPLE_REVOKE_URL, {
      method: "POST",
      headers: {
        "content-type": "application/x-www-form-urlencoded",
      },
      body: body.toString(),
    });

    if (!response.ok) {
      throw new AppError({
        status: 502,
        code: "INTERNAL_ERROR",
        userMessage: "We could not finish closing your account right now. Please try again.",
        internalMessage: `Apple /auth/revoke returned HTTP ${response.status}.`,
      });
    }
  }

  private async loadAppleJwks(forceRefresh: boolean): Promise<JSONWebKeySet> {
    const cached = await this.env.FLAGS_KV.get(APPLE_JWKS_KV_KEY);
    let cachedParsed: JSONWebKeySet | null = null;
    if (cached) {
      try {
        const parsed = JSON.parse(cached) as JSONWebKeySet;
        if (Array.isArray(parsed.keys) && parsed.keys.length > 0) {
          cachedParsed = parsed;
        }
      } catch {
        cachedParsed = null;
      }
    }

    if (!forceRefresh && cachedParsed) {
      return cachedParsed;
    }

    const nowMs = Date.now();
    if (
      forceRefresh &&
      cachedParsed &&
      nowMs - lastJwksForceRefreshMs < JWKS_FORCE_REFRESH_COOLDOWN_MS
    ) {
      // Prevent unknown-kid floods from burning Free Tier KV writes or Apple requests.
      return cachedParsed;
    }

    const response = await this.fetchImpl(APPLE_JWKS_URL, {
      method: "GET",
      headers: { accept: "application/json" },
    });

    if (!response.ok) {
      throw new AppError({
        status: 503,
        code: "SERVICE_BUSY",
        userMessage: "Sign in with Apple is temporarily unavailable. Please try again.",
        internalMessage: `Failed to fetch Apple JWKS (HTTP ${response.status}).`,
      });
    }

    const jwks = (await response.json()) as JSONWebKeySet;
    if (!Array.isArray(jwks.keys) || jwks.keys.length === 0) {
      throw new AppError({
        status: 503,
        code: "SERVICE_BUSY",
        userMessage: "Sign in with Apple is temporarily unavailable. Please try again.",
        internalMessage: "Apple JWKS response did not contain any keys.",
      });
    }

    if (forceRefresh) {
      lastJwksForceRefreshMs = nowMs;
    }

    const serialized = JSON.stringify(jwks);
    if (serialized !== cached) {
      await this.env.FLAGS_KV.put(APPLE_JWKS_KV_KEY, serialized, {
        expirationTtl: APPLE_JWKS_TTL_SECONDS,
      });
    }

    return jwks;
  }

  private async createAppleClientSecret(): Promise<string> {
    const privateKeyPem = this.env.APPLE_PRIVATE_KEY_P8?.trim();
    const teamId = this.env.APPLE_TEAM_ID?.trim();
    const keyId = this.env.APPLE_KEY_ID?.trim();
    const bundleId = getAppleBundleId(this.env);

    if (!privateKeyPem || !teamId || !keyId) {
      throw new AppError({
        status: 500,
        code: "INTERNAL_ERROR",
        userMessage: "Unable to complete Apple sign-in right now.",
        internalMessage: "Missing APPLE_PRIVATE_KEY_P8, APPLE_TEAM_ID, or APPLE_KEY_ID.",
      });
    }

    const signingKey = await importPKCS8(privateKeyPem, "ES256");
    const nowSec = Math.floor(Date.now() / 1000);

    return new SignJWT({})
      .setProtectedHeader({ alg: "ES256", kid: keyId })
      .setIssuer(teamId)
      .setIssuedAt(nowSec)
      .setExpirationTime(nowSec + 5 * 60)
      .setAudience(APPLE_ISSUER)
      .setSubject(bundleId)
      .sign(signingKey);
  }
}
