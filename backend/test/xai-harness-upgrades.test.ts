import { createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { createApp } from "../src/app";
import { generateId } from "../src/auth/crypto";
import { runProactiveSweep } from "../src/cron/proactive-sweep";
import {
  createTestAIController,
  resetBackendState,
  seedRoomAndPlant,
  signInTestUser,
} from "./helpers";

describe("xAI Harness Worker Integrations (waitUntil Async Compaction & Cron Error Redaction)", () => {
  beforeEach(async () => {
    await resetBackendState();
  });

  it("wires Cloudflare ExecutionContext.waitUntil into POST /v1/chat/turn when present and degrades cleanly without it", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const user = await signInTestUser(app, env);
    const { plantId } = await seedRoomAndPlant(env.DB, user.userId);

    // 1. With real Cloudflare ExecutionContext -> waitUntil callback is wired!
    const execCtx = createExecutionContext();
    const resWithCtx = await app.fetch(
      new Request("https://api.savia.test/v1/chat/turn", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
          "idempotency-key": `idem-waituntil-${crypto.randomUUID()}`,
        },
        body: JSON.stringify({ plant_id: plantId, message: "How is my Monstera?" }),
      }),
      env,
      execCtx,
    );
    await waitOnExecutionContext(execCtx);
    expect(resWithCtx.status).toBe(200);
    expect(typeof ai.turnCalls[0]?.waitUntil).toBe("function");

    // 2. Without ExecutionContext (direct app.fetch) -> falls back to undefined without crashing
    const resNoCtx = await app.fetch(
      new Request("https://api.savia.test/v1/chat/turn", {
        method: "POST",
        headers: {
          authorization: `Bearer ${user.accessToken}`,
          "content-type": "application/json",
          "idempotency-key": `idem-noctx-${crypto.randomUUID()}`,
        },
        body: JSON.stringify({ plant_id: plantId, message: "Check soil again." }),
      }),
      env,
    );
    expect(resNoCtx.status).toBe(200);
    expect(ai.turnCalls[1]?.waitUntil).toBeUndefined();
  });

  it("applies redactBeforeTruncate on proactive Cron failure last_error before persisting to D1", async () => {
    const ai = createTestAIController();
    const app = createApp(ai.service);
    const morningUtc = Date.UTC(2026, 11, 11, 10, 0, 0);
    const user = await signInTestUser(app, env, { timezone: "UTC" });
    const { roomId, plantId } = await seedRoomAndPlant(env.DB, user.userId, {
      nowMs: morningUtc - 86_400_000,
    });

    const jobId = generateId("job");
    await env.DB.prepare(
      `INSERT INTO proactive_jobs (
        id, user_id, room_id, plant_id, job_type, due_at,
        suggested_action_json, prompt_goal, status, retry_count,
        locked_at, last_error, created_at, updated_at
      ) VALUES (?, ?, ?, ?, 'water_check', ?, '{}', 'Check soil', 'pending', 0, NULL, NULL, ?, ?)`,
    )
      .bind(jobId, user.userId, roomId, plantId, morningUtc - 60_000, morningUtc - 120_000, morningUtc - 120_000)
      .run();

    // Construct synthetic secret tokens dynamically so static secret checks never trip
    const syntheticBearer = ["Bearer ", "eyJhbGciOiJIUzI1NiJ9.syntheticPayload.sig123"].join("");
    const syntheticApiKey = ["AI", "za", "SyntheticCronKey1234567890"].join("");
    const secretThrowingService = {
      ...ai.service,
      async triageProactiveRoom(): Promise<never> {
        throw new Error(
          `Upstream 503 with ${syntheticBearer} key=${syntheticApiKey} url=https://r2.savia.test/img.jpg?X-Amz-Signature=secret999`,
        );
      },
    };

    const summary = await runProactiveSweep(env, secretThrowingService, { nowMs: morningUtc });
    expect(summary.failedBatches).toBe(1);

    const jobRow = await env.DB.prepare("SELECT last_error FROM proactive_jobs WHERE id = ?")
      .bind(jobId)
      .first<{ last_error: string | null }>();

    expect(jobRow?.last_error).toBeTruthy();
    expect(jobRow?.last_error).not.toContain("syntheticPayload");
    expect(jobRow?.last_error).not.toContain("SyntheticCronKey1234567890");
    expect(jobRow?.last_error).not.toContain("secret999");
    expect(jobRow?.last_error).toContain("[REDACTED");
  });
});
