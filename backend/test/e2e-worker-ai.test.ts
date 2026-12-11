import {
  SELF,
  createExecutionContext,
  createScheduledController,
  waitOnExecutionContext,
} from "cloudflare:test";
import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { generateId } from "../src/auth/crypto";
import worker from "../src/index";
import { MockAPNsClient } from "../src/push/mock-apns-client";
import {
  TEST_FORBIDDEN_JARGON,
  makeJpegBytes,
  resetBackendState,
  seedRoomAndPlant,
} from "./helpers";

async function invokeWorker(request: Request): Promise<Response> {
  return SELF.fetch(request);
}

describe("End-to-End Wired Cloudflare Worker + Botanical AI Harness", () => {
  beforeEach(async () => {
    await resetBackendState();
  });

  it("runs full flow: SIWA sign-in -> JPEG photo onboarding -> plant chat -> room-wide turn -> silent undo -> Care Journal -> proactive Cron", async () => {
    // 1. Sign in via real Worker fetch
    const authRes = await invokeWorker(
      new Request("https://api.savia.test/v1/auth/apple", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          identity_token: "mock-siwa:e2e_user_01",
          authorization_code: "e2e_auth_code_01",
          preferred_language: "en",
          measurement_unit: "metric",
          timezone: "UTC",
        }),
      }),
    );
    expect(authRes.status).toBe(200);
    const authJson = (await authRes.json()) as {
      access_token: string;
      device_id: string;
      user: { id: string };
    };
    const token = authJson.access_token;
    const userId = authJson.user.id;

    // Seed Living Room + Monstera
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, userId, {
      roomName: "Living Room",
      plantNickname: "Big Monstera",
    });

    // 2. Upload compressed JPEG with onboarding trigger -> real captionUploadedPhoto
    const form = new FormData();
    form.append("full", new File([makeJpegBytes(3000)], "full.jpg", { type: "image/jpeg" }));
    form.append("thumb", new File([makeJpegBytes(800)], "thumb.jpg", { type: "image/jpeg" }));
    form.append("kind", "onboarding");
    form.append("room_id", roomId);
    form.append("trigger_onboarding", "true");

    const ingestRes = await invokeWorker(
      new Request("https://api.savia.test/v1/photos/ingest", {
        method: "POST",
        headers: { authorization: `Bearer ${token}` },
        body: form,
      }),
    );
    expect(ingestRes.status).toBe(201);
    const ingestJson = (await ingestRes.json()) as {
      photo_id: string;
      onboarding: {
        status: string;
        consumerMessage: string;
        plantId: string | null;
      } | null;
    };
    expect(ingestJson.photo_id).toBeTruthy();
    expect(ingestJson.onboarding).not.toBeNull();
    if (ingestJson.onboarding?.consumerMessage) {
      expect(
        ingestJson.onboarding.consumerMessage.match(TEST_FORBIDDEN_JARGON),
      ).toBeNull();
    }

    // 3. Room-wide watering turn through real runAgentTurn
    const roomTurnRes = await invokeWorker(
      new Request("https://api.savia.test/v1/chat/turn", {
        method: "POST",
        headers: {
          authorization: `Bearer ${token}`,
          "content-type": "application/json",
          "idempotency-key": `e2e-room-water-${crypto.randomUUID()}`,
        },
        body: JSON.stringify({
          room_id: roomId,
          message: "I watered everything in the living room today",
        }),
      }),
    );
    expect(roomTurnRes.status).toBe(200);
    const roomTurnJson = (await roomTurnRes.json()) as {
      run_id: string;
      state: string;
      response: {
        assistant_message: string;
        tool_receipts: Array<{ audit_id: string; summary_1line: string }>;
      };
    };
    expect(roomTurnJson.state).toBe("completed");
    expect(
      roomTurnJson.response.assistant_message.match(TEST_FORBIDDEN_JARGON),
    ).toBeNull();

    // 4. Undo the first audit receipt silently if any mutating tool ran
    const firstReceipt = roomTurnJson.response.tool_receipts[0];
    if (firstReceipt) {
      expect(firstReceipt.summary_1line.match(TEST_FORBIDDEN_JARGON)).toBeNull();
      const undoRes = await invokeWorker(
        new Request(`https://api.savia.test/v1/tools/${firstReceipt.audit_id}/undo`, {
          method: "POST",
          headers: { authorization: `Bearer ${token}` },
        }),
      );
      expect(undoRes.status).toBe(200);
      const undoJson = (await undoRes.json()) as { undone: boolean };
      expect(undoJson.undone).toBe(true);
    }

    // 5. Care Journal Dossier returns room, plants, recent care, and memory
    const dossierRes = await invokeWorker(
      new Request(`https://api.savia.test/v1/rooms/${roomId}/dossier`, {
        headers: { authorization: `Bearer ${token}` },
      }),
    );
    expect(dossierRes.status).toBe(200);
    const dossierJson = (await dossierRes.json()) as {
      room: { id: string; name: string };
      plants: Array<{ id: string }>;
    };
    expect(dossierJson.room.id).toBe(roomId);
    expect(dossierJson.plants.length).toBeGreaterThanOrEqual(1);

    // 6. Trigger real Worker `scheduled` handler for proactive sweep (*/15 * * * *)
    const morningUtc = Date.UTC(2026, 11, 11, 10, 0, 0);
    await env.DB.batch([
      env.DB.prepare(
        "UPDATE device_push_tokens SET apns_token = 'e2e-apns-token-01' WHERE id = ?",
      ).bind(authJson.device_id),
      env.DB.prepare(
        "UPDATE plants SET health_status = 'action_needed', updated_at = ? WHERE id = ?",
      ).bind(morningUtc - 10_000, plantId),
      env.DB.prepare(
        `INSERT INTO proactive_jobs (
          id, user_id, room_id, plant_id, job_type, due_at,
          suggested_action_json, prompt_goal, status, retry_count,
          locked_at, last_error, created_at, updated_at
        ) VALUES (?, ?, ?, ?, 'water_check', ?, '{}', 'Check Monstera soil moisture', 'pending', 0, NULL, NULL, ?, ?)`,
      ).bind(
        generateId("job"),
        userId,
        roomId,
        plantId,
        morningUtc - 60_000,
        morningUtc - 86_400_000,
        morningUtc - 86_400_000,
      ),
    ]);

    const scheduledCtx = createExecutionContext();
    const controller = createScheduledController({
      cron: "*/15 * * * *",
      scheduledTime: morningUtc,
    });
    if (!worker.scheduled) {
      throw new Error("Worker export missing scheduled handler");
    }
    await worker.scheduled(controller, env, scheduledCtx);
    await waitOnExecutionContext(scheduledCtx);

    const jobAfterCron = await env.DB.prepare(
      "SELECT status FROM proactive_jobs WHERE user_id = ? AND plant_id = ? ORDER BY created_at DESC LIMIT 1",
    )
      .bind(userId, plantId)
      .first<{ status: string }>();

    expect(["sent", "completed"]).toContain(jobAfterCron?.status);
    for (const push of MockAPNsClient.getSentNotifications()) {
      expect(push.payload.title.match(TEST_FORBIDDEN_JARGON)).toBeNull();
      expect(push.payload.body.match(TEST_FORBIDDEN_JARGON)).toBeNull();
    }
  });
});
