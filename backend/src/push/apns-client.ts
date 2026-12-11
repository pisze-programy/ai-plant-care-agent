import { parseAdapterMode, type ApnsEnvironment, type Env } from "../env";
import { LiveAPNsClient } from "./live-apns-client";
import { MockAPNsClient } from "./mock-apns-client";

export interface APNsPushPayload {
  title: string;
  body: string;
  category?: string;
  threadId?: string;
  roomId?: string;
  plantIds?: string[];
  badge?: number;
  customData?: Record<string, string | number | boolean>;
}

export interface APNsSendResult {
  ok: boolean;
  status: number;
  apnsId: string | null;
  reason: string | null;
  shouldInvalidateToken: boolean;
}

export interface APNsClient {
  sendNotification(
    deviceToken: string,
    apnsEnv: ApnsEnvironment,
    payload: APNsPushPayload,
  ): Promise<APNsSendResult>;
}

export function createAPNsClient(env: Env): APNsClient {
  if (parseAdapterMode(env.APNS_MODE) === "live") {
    return new LiveAPNsClient(env);
  }
  return new MockAPNsClient();
}
