import { getAppleBundleId, getStoreKitEnvironment, type Env } from "../env";
import { AppError } from "../types";
import type {
  StoreKitVerifier,
  VerifiedStoreKitTransaction,
} from "./storekit-verifier";

/**
 * Deterministic local/CI StoreKit 2 verifier (docs/08-integration-swap-guide.md Section 6).
 *
 * Supported test formats:
 * - `mock-jws:<originalTxId>:<productId>` (active subscription, expires in 30 days)
 * - `mock-jws-expired:<originalTxId>:<productId>` (expired subscription)
 * - `mock-jws-revoked:<originalTxId>:<productId>` (revoked subscription)
 */
export class MockStoreKitVerifier implements StoreKitVerifier {
  private readonly env: Env;

  constructor(env: Env) {
    this.env = env;
  }

  public async verifySignedTransaction(
    signedTransactionJws: string,
    nowMs = Date.now(),
  ): Promise<VerifiedStoreKitTransaction> {
    const trimmed = signedTransactionJws.trim();
    const bundleId = getAppleBundleId(this.env);
    const environment = getStoreKitEnvironment(this.env);

    if (!trimmed || trimmed.startsWith("invalid")) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt. Please try restoring purchases.",
        internalMessage: "MockStoreKitVerifier rejected invalid signedTransactionJws.",
      });
    }

    const parts = trimmed.split(":");
    const prefix = parts[0];
    const originalTransactionId = (parts[1] ?? "").trim();
    const productId = (parts[2] ?? "com.piszeprogramy.savia.pro.monthly").trim();

    if (!originalTransactionId) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt. Please try restoring purchases.",
        internalMessage: "Missing originalTransactionId in mock StoreKit JWS.",
      });
    }

    if (prefix === "mock-jws") {
      return {
        originalTransactionId,
        transactionId: `tx_${originalTransactionId}`,
        productId,
        bundleId,
        environment,
        expiresAtMs: nowMs + 30 * 24 * 60 * 60 * 1000,
        revocationDateMs: null,
        isActive: true,
      };
    }

    if (prefix === "mock-jws-expired") {
      return {
        originalTransactionId,
        transactionId: `tx_${originalTransactionId}`,
        productId,
        bundleId,
        environment,
        expiresAtMs: nowMs - 24 * 60 * 60 * 1000,
        revocationDateMs: null,
        isActive: false,
      };
    }

    if (prefix === "mock-jws-revoked") {
      return {
        originalTransactionId,
        transactionId: `tx_${originalTransactionId}`,
        productId,
        bundleId,
        environment,
        expiresAtMs: nowMs + 10 * 24 * 60 * 60 * 1000,
        revocationDateMs: nowMs - 60 * 60 * 1000,
        isActive: false,
      };
    }

    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: "We could not verify that purchase receipt. Please try restoring purchases.",
      internalMessage: `Unsupported mock StoreKit JWS prefix: ${prefix ?? "none"}`,
    });
  }
}
