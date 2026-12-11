import { parseAdapterMode, type Env, type StoreKitEnvironment } from "../env";
import { LiveStoreKitJWSVerifier } from "./live-storekit-verifier";
import { MockStoreKitVerifier } from "./mock-storekit-verifier";

export const FREE_USER_DAILY_QUOTA = 20;
export const PRO_SUBSCRIBER_DAILY_QUOTA = 120;

export interface VerifiedStoreKitTransaction {
  originalTransactionId: string;
  transactionId: string;
  productId: string;
  bundleId: string;
  environment: StoreKitEnvironment;
  expiresAtMs: number | null;
  revocationDateMs: number | null;
  isActive: boolean;
}

export interface StoreKitVerifier {
  verifySignedTransaction(
    signedTransactionJws: string,
    nowMs?: number,
  ): Promise<VerifiedStoreKitTransaction>;
}

export function createStoreKitVerifier(env: Env): StoreKitVerifier {
  if (parseAdapterMode(env.STOREKIT_VERIFIER_MODE) === "live") {
    return new LiveStoreKitJWSVerifier(env);
  }
  return new MockStoreKitVerifier(env);
}
