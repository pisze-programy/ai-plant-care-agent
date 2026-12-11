import { compactVerify, decodeProtectedHeader } from "jose";
import { z } from "zod";
import { getAppleBundleId, getStoreKitEnvironment, type Env } from "../env";
import { AppError } from "../types";
import { verifyAppleX5cCertificateChain } from "./apple-root-ca-g3";
import type {
  StoreKitVerifier,
  VerifiedStoreKitTransaction,
} from "./storekit-verifier";

const StoreKitPayloadSchema = z.object({
  originalTransactionId: z.string().min(1),
  transactionId: z.string().min(1),
  productId: z.string().min(1),
  bundleId: z.string().min(1),
  environment: z.enum(["Sandbox", "Production"]).optional(),
  expiresDate: z.number().int().optional(),
  revocationDate: z.number().int().optional(),
});

const textDecoder = new TextDecoder();

/**
 * Production StoreKit 2 JWS verifier (docs/08-integration-swap-guide.md Section 6).
 *
 * Cryptographically verifies the full embedded `x5c` certificate chain up to
 * Apple Root CA - G3 (including certificate validity dates and adjacent ECDSA
 * signatures), then verifies the ES256 JWS transaction signature with the leaf key.
 */
export class LiveStoreKitJWSVerifier implements StoreKitVerifier {
  private readonly env: Env;
  private readonly extraTrustedRootFingerprints: readonly string[];

  constructor(env: Env, extraTrustedRootFingerprints: readonly string[] = []) {
    this.env = env;
    this.extraTrustedRootFingerprints = extraTrustedRootFingerprints;
  }

  public async verifySignedTransaction(
    signedTransactionJws: string,
    nowMs = Date.now(),
  ): Promise<VerifiedStoreKitTransaction> {
    const trimmed = signedTransactionJws.trim();

    let alg: string | undefined;
    let x5c: string[] | undefined;

    try {
      const header = decodeProtectedHeader(trimmed);
      alg = typeof header.alg === "string" ? header.alg : undefined;
      x5c =
        Array.isArray(header.x5c) &&
        header.x5c.every((entry): entry is string => typeof entry === "string")
          ? header.x5c
          : undefined;
    } catch (err: unknown) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt. Please try again.",
        internalMessage: err instanceof Error ? err.message : "Invalid JWS header.",
      });
    }

    if (alg !== "ES256" || !x5c || x5c.length < 2) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt. Please try again.",
        internalMessage: "StoreKit JWS must use ES256 with a valid x5c certificate chain.",
      });
    }

    // 1. Cryptographically verify the entire X.509 x5c chain + validity dates up to Apple Root CA G3
    const { leafPublicKey } = await verifyAppleX5cCertificateChain(
      x5c,
      nowMs,
      this.extraTrustedRootFingerprints,
    );

    // 2. Verify the compact ES256 JWS signature using the verified leaf public key
    let verifiedPayloadBytes: Uint8Array;
    try {
      const verified = await compactVerify(trimmed, leafPublicKey, {
        algorithms: ["ES256"],
      });
      verifiedPayloadBytes = verified.payload;
    } catch (err: unknown) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt. Please try again.",
        internalMessage:
          err instanceof Error ? err.message : "StoreKit JWS signature verification failed.",
      });
    }

    let rawPayload: unknown;
    try {
      rawPayload = JSON.parse(textDecoder.decode(verifiedPayloadBytes));
    } catch {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt. Please try again.",
        internalMessage: "StoreKit JWS payload is not valid JSON.",
      });
    }

    const parsed = StoreKitPayloadSchema.safeParse(rawPayload);
    if (!parsed.success) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt. Please try again.",
        internalMessage: "StoreKit JWS payload missing required transaction fields.",
      });
    }

    const expectedBundleId = getAppleBundleId(this.env);
    if (parsed.data.bundleId !== expectedBundleId) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "This purchase belongs to a different app.",
        internalMessage: `Bundle ID mismatch: expected ${expectedBundleId}, got ${parsed.data.bundleId}.`,
      });
    }

    const expectedEnv = getStoreKitEnvironment(this.env);
    const txEnv = parsed.data.environment ?? expectedEnv;
    if (txEnv !== expectedEnv) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt in this environment.",
        internalMessage: `StoreKit environment mismatch: expected ${expectedEnv}, got ${txEnv}.`,
      });
    }

    const expiresAtMs = parsed.data.expiresDate ?? null;
    const revocationDateMs = parsed.data.revocationDate ?? null;
    const isNotRevoked = revocationDateMs === null;
    const isNotExpired = expiresAtMs === null || expiresAtMs > nowMs;

    return {
      originalTransactionId: parsed.data.originalTransactionId,
      transactionId: parsed.data.transactionId,
      productId: parsed.data.productId,
      bundleId: parsed.data.bundleId,
      environment: txEnv,
      expiresAtMs,
      revocationDateMs,
      isActive: isNotRevoked && isNotExpired,
    };
  }
}
