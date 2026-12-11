import { parseAdapterMode, type Env } from "../env";
import { LiveAppleSIWAVerifier } from "./live-siwa-verifier";
import { MockSIWAVerifier } from "./mock-siwa-verifier";

export interface VerifiedAppleIdentity {
  appleSub: string;
  email: string | null;
  issuedAtMs: number;
  expiresAtMs: number;
}

export interface VerifyIdentityOptions {
  /** Require identity token issued within this many seconds (e.g., 300s for DELETE /v1/account) */
  maxAgeSeconds?: number;
  nowMs?: number;
}

export interface AppleTokenExchangeResult {
  refreshToken: string | null;
  accessToken: string | null;
}

export interface SIWAVerifier {
  verifyIdentityToken(
    identityToken: string,
    options?: VerifyIdentityOptions,
  ): Promise<VerifiedAppleIdentity>;
  exchangeAuthorizationCode(
    authorizationCode: string,
  ): Promise<AppleTokenExchangeResult>;
  revokeRefreshToken(refreshToken: string): Promise<void>;
}

export function createSIWAVerifier(env: Env): SIWAVerifier {
  if (parseAdapterMode(env.AUTH_VERIFIER_MODE) === "live") {
    return new LiveAppleSIWAVerifier(env);
  }
  return new MockSIWAVerifier();
}
