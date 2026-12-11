import { AppError } from "../types";
import type {
  AppleTokenExchangeResult,
  SIWAVerifier,
  VerifiedAppleIdentity,
  VerifyIdentityOptions,
} from "./siwa-verifier";

/**
 * Deterministic local/CI Sign in with Apple verifier.
 *
 * Supported test token formats:
 * - `mock-siwa:<appleSub>` (fresh token issued at nowMs)
 * - `mock-siwa:<appleSub>:<issuedAtEpochSec>` (explicit issue timestamp)
 * - `mock-siwa-stale:<appleSub>` (issued 10 minutes ago — fails 5-min freshness check)
 * - `mock-siwa-email:<appleSub>:<email>` (includes email for hash testing)
 */
export class MockSIWAVerifier implements SIWAVerifier {
  private static readonly revokedTokensList: string[] = [];

  public static getRevokedTokens(): readonly string[] {
    return MockSIWAVerifier.revokedTokensList;
  }

  public static clearRevokedTokens(): void {
    MockSIWAVerifier.revokedTokensList.length = 0;
  }

  public async verifyIdentityToken(
    identityToken: string,
    options?: VerifyIdentityOptions,
  ): Promise<VerifiedAppleIdentity> {
    const nowMs = options?.nowMs ?? Date.now();
    const trimmed = identityToken.trim();

    if (!trimmed || trimmed.startsWith("invalid")) {
      throw new AppError({
        status: 401,
        code: "UNAUTHORIZED",
        userMessage: "We could not verify your Apple sign-in. Please try again.",
        internalMessage: "MockSIWAVerifier rejected invalid identityToken.",
      });
    }

    let appleSub = "";
    let email: string | null = null;
    let issuedAtMs = nowMs;

    if (trimmed.startsWith("mock-siwa-stale:")) {
      appleSub = trimmed.slice("mock-siwa-stale:".length).trim();
      issuedAtMs = nowMs - 10 * 60 * 1000;
    } else if (trimmed.startsWith("mock-siwa-email:")) {
      const rest = trimmed.slice("mock-siwa-email:".length);
      const colonIdx = rest.indexOf(":");
      if (colonIdx <= 0) {
        throw new AppError({
          status: 401,
          code: "UNAUTHORIZED",
          userMessage: "We could not verify your Apple sign-in. Please try again.",
          internalMessage: "Malformed mock-siwa-email token.",
        });
      }
      appleSub = rest.slice(0, colonIdx).trim();
      email = rest.slice(colonIdx + 1).trim() || null;
    } else if (trimmed.startsWith("mock-siwa:")) {
      const parts = trimmed.split(":");
      appleSub = (parts[1] ?? "").trim();
      if (parts[2]) {
        const parsedSec = Number.parseInt(parts[2], 10);
        if (Number.isFinite(parsedSec) && parsedSec > 0) {
          issuedAtMs = parsedSec * 1000;
        }
      }
    } else {
      throw new AppError({
        status: 401,
        code: "UNAUTHORIZED",
        userMessage: "We could not verify your Apple sign-in. Please try again.",
        internalMessage: "Unrecognized mock identityToken format.",
      });
    }

    if (!appleSub) {
      throw new AppError({
        status: 401,
        code: "UNAUTHORIZED",
        userMessage: "We could not verify your Apple sign-in. Please try again.",
        internalMessage: "Empty appleSub in mock identityToken.",
      });
    }

    const expiresAtMs = issuedAtMs + 10 * 60 * 1000;
    if (options?.maxAgeSeconds !== undefined) {
      const ageSeconds = (nowMs - issuedAtMs) / 1000;
      if (ageSeconds > options.maxAgeSeconds || ageSeconds < -60) {
        throw new AppError({
          status: 401,
          code: "UNAUTHORIZED",
          userMessage: "Please confirm with Sign in with Apple again before deleting your account.",
          internalMessage: `Identity token exceeded freshness window (${ageSeconds}s > ${options.maxAgeSeconds}s).`,
        });
      }
    }

    return {
      appleSub,
      email,
      issuedAtMs,
      expiresAtMs,
    };
  }

  public async exchangeAuthorizationCode(
    authorizationCode: string,
  ): Promise<AppleTokenExchangeResult> {
    const trimmed = authorizationCode.trim();
    if (!trimmed || trimmed.startsWith("invalid")) {
      throw new AppError({
        status: 401,
        code: "UNAUTHORIZED",
        userMessage: "We could not complete Apple sign-in. Please try again.",
        internalMessage: "MockSIWAVerifier rejected authorizationCode.",
      });
    }

    return {
      refreshToken: `mock-apple-rt:${trimmed}`,
      accessToken: `mock-apple-at:${trimmed}`,
    };
  }

  public async revokeRefreshToken(refreshToken: string): Promise<void> {
    if (!refreshToken.trim()) {
      throw new AppError({
        status: 500,
        code: "INTERNAL_ERROR",
        userMessage: "We could not finish closing your account right now. Please try again.",
        internalMessage: "Empty refreshToken supplied to MockSIWAVerifier.revokeRefreshToken.",
      });
    }
    MockSIWAVerifier.revokedTokensList.push(refreshToken);
  }
}
