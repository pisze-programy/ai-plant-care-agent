import type { ApnsEnvironment } from "../env";
import type { APNsClient, APNsPushPayload, APNsSendResult } from "./apns-client";

export interface RecordedMockPush {
  deviceToken: string;
  apnsEnv: ApnsEnvironment;
  payload: APNsPushPayload;
  sentAtMs: number;
}

/**
 * Deterministic local/CI APNs push client (docs/08-integration-swap-guide.md Section 5).
 */
export class MockAPNsClient implements APNsClient {
  private static readonly sentRecords: RecordedMockPush[] = [];

  public static getSentNotifications(): readonly RecordedMockPush[] {
    return MockAPNsClient.sentRecords;
  }

  public static clearSentNotifications(): void {
    MockAPNsClient.sentRecords.length = 0;
  }

  public async sendNotification(
    deviceToken: string,
    apnsEnv: ApnsEnvironment,
    payload: APNsPushPayload,
  ): Promise<APNsSendResult> {
    if (deviceToken.startsWith("invalid-apns-")) {
      return {
        ok: false,
        status: 410,
        apnsId: null,
        reason: "Unregistered",
        shouldInvalidateToken: true,
      };
    }

    if (deviceToken.startsWith("fail-apns-")) {
      return {
        ok: false,
        status: 503,
        apnsId: null,
        reason: "ServiceUnavailable",
        shouldInvalidateToken: false,
      };
    }

    MockAPNsClient.sentRecords.push({
      deviceToken,
      apnsEnv,
      payload,
      sentAtMs: Date.now(),
    });

    return {
      ok: true,
      status: 200,
      apnsId: `mock-apns-${crypto.randomUUID()}`,
      reason: null,
      shouldInvalidateToken: false,
    };
  }
}
