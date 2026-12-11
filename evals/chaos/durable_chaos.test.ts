import { describe, expect, it } from "vitest";
import {
  executeCanonicalTool,
  createInitialToolRunCounters,
  LLMGatewayError,
  MockBotanicalLLMGateway,
  runAgentTurn,
  type LLMGateway,
  type LlmGatewayRequest,
  type LlmGatewayResponse,
} from "../../backend/src/ai/index";
import {
  MAX_TOOL_ITERATIONS_PER_RUN,
  MIN_PROACTIVE_SPACING_MS,
  type SaviaAIService,
} from "../../backend/src/ai/contracts";
import { runProactiveSweep } from "../../backend/src/cron/proactive-sweep";
import { applyAuditUndo } from "../../backend/src/db/repository";
import {
  checkGlobalBudgetForCron,
  checkUserAndBudgetCircuitBreakers,
  MAX_RUNS_PER_MINUTE,
  OWNER_SAFETY_HARD_CAP_RUNS_PER_DAY,
} from "../../backend/src/guardrails/circuit-breaker";
import { MockAPNsClient } from "../../backend/src/push/mock-apns-client";
import {
  AppError,
  DEFAULT_FEATURE_FLAGS,
  type SaviaAgentContextPack,
  type UserRow,
} from "../../backend/src/types";
import { assertNoEngineeringJargon, extractUserFacingStrings } from "../graders/deterministic.js";
import { createLocalTestEnv, type LocalTestEnv } from "../lib/local_env.js";

async function seedBaseChaosFixture(
  localEnv: LocalTestEnv,
  overrides?: { aiDailyQuota?: number; nowMs?: number },
): Promise<{
  user: UserRow;
  roomId: string;
  plantId: string;
  threadId: string;
  nowMs: number;
}> {
  const nowMs = overrides?.nowMs ?? Date.parse("2026-12-10T10:00:00Z");
  const userId = "usr_chaos_01";
  const roomId = "room_chaos_living";
  const plantId = "plt_chaos_monstera";
  const threadId = "thr_chaos_monstera";

  const user: UserRow = {
    id: userId,
    apple_sub: "apple_chaos_01",
    email_hash: null,
    preferred_language: "en",
    measurement_unit: "metric",
    apple_refresh_token_enc: null,
    storekit_original_tx_id: null,
    ai_daily_quota: overrides?.aiDailyQuota ?? 50,
    feature_overrides_json: "{}",
    reminder_time: "08:30",
    quiet_hours_start: "22:00",
    quiet_hours_end: "08:00",
    timezone: "UTC",
    created_at: nowMs - 86_400_000 * 30,
    updated_at: nowMs,
  };

  await localEnv.env.DB.batch([
    localEnv.env.DB
      .prepare(
        `INSERT INTO users (
          id, apple_sub, preferred_language, measurement_unit, ai_daily_quota,
          feature_overrides_json, reminder_time, quiet_hours_start, quiet_hours_end,
          timezone, created_at, updated_at
        ) VALUES (?, ?, 'en', 'metric', ?, '{}', '08:30', '22:00', '08:00', 'UTC', ?, ?)`,
      )
      .bind(userId, user.apple_sub, user.ai_daily_quota, user.created_at, nowMs),
    localEnv.env.DB
      .prepare(
        `INSERT INTO rooms (id, user_id, name, light_notes, created_at, updated_at)
         VALUES (?, ?, 'Living Room', 'Bright east window', ?, ?)`,
      )
      .bind(roomId, userId, nowMs - 86_400_000 * 10, nowMs),
    localEnv.env.DB
      .prepare(
        `INSERT INTO plants (
          id, user_id, room_id, nickname, species_common, species_scientific,
          pot_type, pot_size_cm, soil_type, care_profile_json, health_status, created_at, updated_at
        ) VALUES (?, ?, ?, 'Window Monstera', 'Monstera', 'Monstera deliciosa',
          'terracotta', 22, 'chunky_aroid', ?, 'healthy', ?, ?)`,
      )
      .bind(
        plantId,
        userId,
        roomId,
        JSON.stringify({
          canopy_size: "large",
          plant_height_cm: 120,
          pot_diameter_cm: 22,
          pot_material: "terracotta",
          has_drainage_hole: true,
          soil_mix: "chunky_aroid",
          growth_stage: "mature",
          light_exposure: "bright_indirect",
          microclimate_notes: "Near east window",
          water_volume_ml: 480,
          base_check_interval_days: 9,
          active_recovery_plan: null,
        }),
        nowMs - 86_400_000 * 10,
        nowMs,
      ),
    localEnv.env.DB
      .prepare(
        `INSERT INTO ai_threads (id, user_id, plant_id, room_id, clinical_memory_json, active_card_version, last_compacted_seq, updated_at)
         VALUES (?, ?, ?, ?, '{}', 0, 0, ?)`,
      )
      .bind(threadId, userId, plantId, roomId, nowMs),
  ]);

  return { user, roomId, plantId, threadId, nowMs };
}

class FaultyGateway extends MockBotanicalLLMGateway {
  public callCount = 0;
  private readonly handler: (
    callIndex: number,
    req: LlmGatewayRequest,
    base: MockBotanicalLLMGateway,
  ) => Promise<LlmGatewayResponse>;

  constructor(
    provider: "gemini" | "openai",
    handler: (
      callIndex: number,
      req: LlmGatewayRequest,
      base: MockBotanicalLLMGateway,
    ) => Promise<LlmGatewayResponse>,
  ) {
    super(provider);
    this.handler = handler;
  }

  public override async generateTurnStep(req: LlmGatewayRequest): Promise<LlmGatewayResponse> {
    this.callCount += 1;
    return this.handler(this.callCount, req, new MockBotanicalLLMGateway(this.provider));
  }
}

describe("Layer 4: Durable Execution, Anti-Loop, Budget Breaker, Cron & Undo Chaos Suite", () => {
  it("CHAOS-01: Mid-LLM timeout retries cleanly and commits exactly 1 assistant message", async () => {
    const localEnv = createLocalTestEnv();
    const { user, roomId, plantId, threadId, nowMs } = await seedBaseChaosFixture(localEnv);

    const flakyGemini = new FaultyGateway("gemini", async (attempt, req, base) => {
      if (attempt === 1) {
        throw new LLMGatewayError({
          message: "Simulated upstream timeout",
          statusCode: 408,
          provider: "gemini",
          code: "GEMINI_TIMEOUT",
          retryable: true,
        });
      }
      return base.generateTurnStep(req);
    });

    const result = await runAgentTurn(
      {
        env: localEnv.env,
        user,
        runId: "run_chaos_01",
        threadId,
        idempotencyKey: "idem_chaos_01_timeout",
        scope: "plant",
        plantId,
        roomId,
        userMessage: "How much water does my Monstera need?",
        attachedPhotoIds: [],
        flags: DEFAULT_FEATURE_FLAGS,
        degradedToTier1: false,
        nowMs,
      },
      { gateways: { primary: flakyGemini, fallback: new MockBotanicalLLMGateway("openai") } },
    );

    expect(result.state).toBe("completed");
    expect(result.retryCount).toBe(1);
    expect(flakyGemini.callCount).toBe(2);

    const assistantRows = localEnv.sqlite
      .prepare(`SELECT COUNT(*) AS cnt FROM ai_messages WHERE thread_id = ? AND role = 'assistant'`)
      .get(threadId) as { cnt: number };
    expect(assistantRows.cnt).toBe(1);
    expect(assertNoEngineeringJargon(extractUserFacingStrings(result.response)).pass).toBe(true);
  });

  it("CHAOS-02: 5 concurrent requests with identical Idempotency-Key invoke LLM exactly once", async () => {
    const localEnv = createLocalTestEnv();
    const { user, roomId, plantId, threadId, nowMs } = await seedBaseChaosFixture(localEnv);

    let llmCalls = 0;
    const countedGateway = new FaultyGateway("gemini", async (_attempt, req, base) => {
      llmCalls += 1;
      return base.generateTurnStep(req);
    });

    const idemKey = "idem_chaos_02_duplicate_race";

    // Simulate 5 concurrent client retries hitting UNIQUE(user_id, idempotency_key) claim lock
    const attemptTurn = async (clientIndex: number): Promise<string> => {
      const candidateRunId = `run_chaos_02_c${clientIndex}`;
      try {
        await localEnv.env.DB.prepare(
          `INSERT INTO ai_runs (id, user_id, thread_id, idempotency_key, state, created_at)
           VALUES (?, ?, ?, ?, 'queued', ?)`,
        )
          .bind(candidateRunId, user.id, threadId, idemKey, nowMs)
          .run();
      } catch {
        const winner = await localEnv.env.DB.prepare(
          `SELECT id FROM ai_runs WHERE user_id = ? AND idempotency_key = ?`,
        )
          .bind(user.id, idemKey)
          .first<{ id: string }>();
        return winner?.id ?? "";
      }

      const res = await runAgentTurn(
        {
          env: localEnv.env,
          user,
          runId: candidateRunId,
          threadId,
          idempotencyKey: idemKey,
          scope: "plant",
          plantId,
          roomId,
          userMessage: "How much water does my Monstera need?",
          attachedPhotoIds: [],
          flags: DEFAULT_FEATURE_FLAGS,
          degradedToTier1: false,
          nowMs,
        },
        { gateways: { primary: countedGateway, fallback: new MockBotanicalLLMGateway("openai") } },
      );
      return res.runId;
    };

    const runIds = await Promise.all([0, 1, 2, 3, 4].map((i) => attemptTurn(i)));
    expect(llmCalls).toBe(1);
    expect(new Set(runIds).size).toBe(1);
    expect(runIds[0]).toMatch(/^run_chaos_02_c/);
  });

  it("CHAOS-03: Post-LLM crash resumes from ai_run_steps checkpoint without re-calling LLM", async () => {
    const localEnv = createLocalTestEnv();
    const { user, roomId, plantId, threadId, nowMs } = await seedBaseChaosFixture(localEnv);

    let llmCalls = 0;
    const countedGateway = new FaultyGateway("gemini", async (_attempt, req, base) => {
      llmCalls += 1;
      return base.generateTurnStep(req);
    });

    // Attempt 1: Fatal crash right after llm_call checkpoint is saved to ai_run_steps
    await expect(
      runAgentTurn(
        {
          env: localEnv.env,
          user,
          runId: "run_chaos_03",
          threadId,
          idempotencyKey: "idem_chaos_03_crash",
          scope: "plant",
          plantId,
          roomId,
          userMessage: "How much water does my Monstera need?",
          attachedPhotoIds: [],
          flags: DEFAULT_FEATURE_FLAGS,
          degradedToTier1: false,
          nowMs,
        },
        {
          gateways: { primary: countedGateway, fallback: new MockBotanicalLLMGateway("openai") },
          onAfterLlmCheckpoint: () => {
            throw new Error("Simulated Worker isolate crash after LLM checkpoint");
          },
        },
      ),
    ).rejects.toThrow("Simulated Worker isolate crash");

    expect(llmCalls).toBe(1);

    // Attempt 2: Durable resume reads checkpoint from ai_run_steps -> 0 extra LLM calls!
    const resumed = await runAgentTurn(
      {
        env: localEnv.env,
        user,
        runId: "run_chaos_03",
        threadId,
        idempotencyKey: "idem_chaos_03_crash",
        scope: "plant",
        plantId,
        roomId,
        userMessage: "How much water does my Monstera need?",
        attachedPhotoIds: [],
        flags: DEFAULT_FEATURE_FLAGS,
        degradedToTier1: false,
        nowMs,
      },
      { gateways: { primary: countedGateway, fallback: new MockBotanicalLLMGateway("openai") } },
    );

    expect(resumed.state).toBe("completed");
    expect(llmCalls).toBe(1); // Strictly NO duplicate LLM call / billing!
    const msgCount = localEnv.sqlite
      .prepare(`SELECT COUNT(*) AS cnt FROM ai_messages WHERE thread_id = ? AND role = 'assistant'`)
      .get(threadId) as { cnt: number };
    expect(msgCount.cnt).toBe(1);
  });

  it("CHAOS-04: Overlapping Cron ticks claim each due job atomically once (1 message, 1 push)", async () => {
    const localEnv = createLocalTestEnv();
    const { user, roomId, plantId, nowMs } = await seedBaseChaosFixture(localEnv);

    await localEnv.env.DB.batch([
      localEnv.env.DB
        .prepare(
          `INSERT INTO proactive_jobs (
            id, user_id, room_id, plant_id, job_type, due_at, suggested_action_json,
            prompt_goal, status, retry_count, created_at, updated_at
          ) VALUES ('job_chaos_04', ?, ?, ?, 'water_check', ?, '{}', 'Check soil on Monstera', 'pending', 0, ?, ?)`,
        )
        .bind(user.id, roomId, plantId, nowMs - 60_000, nowMs - 86_400_000, nowMs - 86_400_000),
      localEnv.env.DB
        .prepare(
          `INSERT INTO device_push_tokens (
            id, user_id, device_name, apns_token, apns_env, refresh_token_hash, refresh_expires_at, created_at, updated_at
          ) VALUES ('dev_01', ?, 'iPhone 17', 'apns_tok_123', 'sandbox', 'hash_dev_01', ?, ?, ?)`,
        )
        .bind(user.id, nowMs + 86_400_000 * 30, nowMs, nowMs),
    ]);

    const gateway = new MockBotanicalLLMGateway("gemini");
    let triageCalls = 0;
    const aiService: SaviaAIService = {
      runAgentTurn,
      captionUploadedPhoto: async () => {
        throw new Error("unused");
      },
      triageProactiveRoom: async (input) => {
        triageCalls += 1;
        const tri = await gateway.triageProactiveRoom({
          language: "EN",
          userUnits: input.user.measurement_unit,
          room: input.room,
          plants: input.plants,
          dueJobs: input.dueJobs,
          nowMs: input.nowMs,
          timeoutMs: 5000,
        });
        return {
          smartSilence: tri.smartSilence,
          title: tri.title,
          body: tri.body,
          actionCards: tri.actionCards,
          compactSummary: tri.compactSummary,
          modelId: tri.modelId,
          provider: tri.provider,
          inputTokens: tri.usage.inputTokens,
          outputTokens: tri.usage.outputTokens,
          estimatedCostUsd: tri.usage.estimatedCostUsd,
          notifiedJobIds: input.dueJobs.map((j) => j.id),
          rescheduleSuggestions: [],
        };
      },
    };

    const mockApns = new MockAPNsClient();
    const [tick1, tick2] = await Promise.all([
      runProactiveSweep(localEnv.env, aiService, { nowMs, apnsClient: mockApns }),
      runProactiveSweep(localEnv.env, aiService, { nowMs, apnsClient: mockApns }),
    ]);

    expect(triageCalls).toBe(1);
    expect(tick1.messagesSent + tick2.messagesSent).toBe(1);
    expect(tick1.pushesDispatched + tick2.pushesDispatched).toBe(1);
  });

  it("CHAOS-05: 429 auto-failover switches to secondary provider & concurrent Undo taps execute idempotently once", async () => {
    const localEnv = createLocalTestEnv();
    const { user, roomId, plantId, threadId, nowMs } = await seedBaseChaosFixture(localEnv);

    const rateLimitedGemini = new FaultyGateway("gemini", async () => {
      throw new LLMGatewayError({
        message: "HTTP 429 Too Many Requests",
        statusCode: 429,
        provider: "gemini",
        code: "GEMINI_HTTP_429",
        retryable: true,
      });
    });
    const healthyOpenAI = new MockBotanicalLLMGateway("openai");

    const turnRes = await runAgentTurn(
      {
        env: localEnv.env,
        user,
        runId: "run_chaos_05",
        threadId,
        idempotencyKey: "idem_chaos_05_failover",
        scope: "plant",
        plantId,
        roomId,
        userMessage: "I just repotted my Monstera into a 26 cm terracotta pot with a drainage hole.",
        attachedPhotoIds: [],
        flags: { ...DEFAULT_FEATURE_FLAGS, ai_provider: "auto_failover" },
        degradedToTier1: false,
        nowMs,
      },
      { gateways: { primary: rateLimitedGemini, fallback: healthyOpenAI } },
    );

    expect(turnRes.failoverUsed).toBe(true);
    expect(turnRes.provider).toBe("openai");
    expect(turnRes.response.tool_receipts.length).toBeGreaterThanOrEqual(1);

    // Find update_plant audit log and fire 5 concurrent Undo calls!
    const auditRow = localEnv.sqlite
      .prepare(`SELECT id FROM tool_audit_log WHERE run_id = 'run_chaos_05' AND tool_name = 'update_plant' LIMIT 1`)
      .get() as { id: string };
    expect(auditRow).toBeDefined();

    const undoResults = await Promise.all(
      [0, 1, 2, 3, 4].map(() =>
        applyAuditUndo(localEnv.env.DB, user.id, auditRow.id, nowMs + 5000, "en"),
      ),
    );

    const firstUndos = undoResults.filter((r) => !r.already_undone);
    const repeatUndos = undoResults.filter((r) => r.already_undone);
    expect(firstUndos.length).toBe(1);
    expect(repeatUndos.length).toBe(4);

    // Verify plant pot_size_cm was cleanly restored from 26 cm back to 22 cm!
    const restoredPlant = localEnv.sqlite
      .prepare(`SELECT pot_size_cm FROM plants WHERE id = ?`)
      .get(plantId) as { pot_size_cm: number };
    expect(restoredPlant.pot_size_cm).toBe(22);
  });

  it("CHAOS-06: Infinite tool-call loop hard aborts at MAX_TOOL_ITERATIONS_PER_RUN (5)", async () => {
    const localEnv = createLocalTestEnv();
    const { user, roomId, plantId, threadId, nowMs } = await seedBaseChaosFixture(localEnv);

    const infiniteLoopGateway = new FaultyGateway("gemini", async (attempt) => ({
      provider: "gemini",
      modelId: "gemini-3.1-flash-lite",
      toolCalls: [
        {
          callId: `loop_call_${attempt}`,
          name: "search_message_history",
          arguments: { thread_id: threadId, query: `unique_query_${attempt}`, limit: 2 },
        },
      ],
      finalOutput: null,
      groundedCitations: [],
      usage: { inputTokens: 400, cachedInputTokens: 0, outputTokens: 80, imageTokens: 0, estimatedCostUsd: 0.0002 },
    }));

    const res = await runAgentTurn(
      {
        env: localEnv.env,
        user,
        runId: "run_chaos_06_loop",
        threadId,
        idempotencyKey: "idem_chaos_06_loop",
        scope: "plant",
        plantId,
        roomId,
        userMessage: "Tell me everything about my plant.",
        attachedPhotoIds: [],
        flags: DEFAULT_FEATURE_FLAGS,
        degradedToTier1: false,
        nowMs,
      },
      { gateways: { primary: infiniteLoopGateway, fallback: new MockBotanicalLLMGateway("openai") } },
    );

    expect(infiniteLoopGateway.callCount).toBe(MAX_TOOL_ITERATIONS_PER_RUN);
    expect(res.errorCode).toBe("TOOL_LOOP_CAP_EXCEEDED");
    expect(assertNoEngineeringJargon(extractUserFacingStrings(res.response)).pass).toBe(true);
  });

  it("CHAOS-07: Duplicate (toolName, canonicalArgsHash) aborts loop IMMEDIATELY on iteration 2", async () => {
    const localEnv = createLocalTestEnv();
    const { user, roomId, plantId, threadId, nowMs } = await seedBaseChaosFixture(localEnv);

    const duplicateToolGateway = new FaultyGateway("gemini", async (attempt) => ({
      provider: "gemini",
      modelId: "gemini-3.1-flash-lite",
      toolCalls: [
        {
          callId: `dup_call_${attempt}`,
          name: "search_message_history",
          // Reordered object keys on attempt 2 must still hash identically!
          arguments:
            attempt === 1
              ? { thread_id: threadId, query: "watering", limit: 5 }
              : { limit: 5, query: "watering", thread_id: threadId },
        },
      ],
      finalOutput: null,
      groundedCitations: [],
      usage: { inputTokens: 350, cachedInputTokens: 0, outputTokens: 60, imageTokens: 0, estimatedCostUsd: 0.0002 },
    }));

    const res = await runAgentTurn(
      {
        env: localEnv.env,
        user,
        runId: "run_chaos_07_dup",
        threadId,
        idempotencyKey: "idem_chaos_07_dup",
        scope: "plant",
        plantId,
        roomId,
        userMessage: "Check my older messages.",
        attachedPhotoIds: [],
        flags: DEFAULT_FEATURE_FLAGS,
        degradedToTier1: false,
        nowMs,
      },
      { gateways: { primary: duplicateToolGateway, fallback: new MockBotanicalLLMGateway("openai") } },
    );

    expect(duplicateToolGateway.callCount).toBe(2); // Stopped IMMEDIATELY on duplicate, not 5!
    expect(res.errorCode).toBe("DUPLICATE_TOOL_CALL_ABORT");
    expect(assertNoEngineeringJargon(extractUserFacingStrings(res.response)).pass).toBe(true);
  });

  it("CHAOS-08: Failing Cron job transitions to dead_letter permanently after retry_count = 2", async () => {
    const localEnv = createLocalTestEnv();
    const { user, roomId, plantId, nowMs } = await seedBaseChaosFixture(localEnv);

    await localEnv.env.DB.prepare(
      `INSERT INTO proactive_jobs (
        id, user_id, room_id, plant_id, job_type, due_at, suggested_action_json,
        prompt_goal, status, retry_count, created_at, updated_at
      ) VALUES ('job_chaos_08', ?, ?, ?, 'water_check', ?, '{}', 'Check Monstera', 'pending', 0, ?, ?)`,
    )
      .bind(user.id, roomId, plantId, nowMs - 60_000, nowMs - 86_400_000, nowMs - 86_400_000)
      .run();

    const failingAiService: SaviaAIService = {
      runAgentTurn,
      captionUploadedPhoto: async () => {
        throw new Error("unused");
      },
      triageProactiveRoom: async () => {
        throw new Error("Simulated upstream LLM outage during Cron");
      },
    };

    // Fail 1 -> retry_count = 1, still pending
    await runProactiveSweep(localEnv.env, failingAiService, { nowMs });
    let row = localEnv.sqlite
      .prepare(`SELECT status, retry_count, last_error FROM proactive_jobs WHERE id = 'job_chaos_08'`)
      .get() as { status: string; retry_count: number; last_error: string };
    expect(row.status).toBe("pending");
    expect(row.retry_count).toBe(1);

    // Fail 2 -> retry_count = 2, still pending
    await runProactiveSweep(localEnv.env, failingAiService, { nowMs: nowMs + 60_000 });
    row = localEnv.sqlite
      .prepare(`SELECT status, retry_count, last_error FROM proactive_jobs WHERE id = 'job_chaos_08'`)
      .get() as { status: string; retry_count: number; last_error: string };
    expect(row.status).toBe("pending");
    expect(row.retry_count).toBe(2);

    // Fail 3 -> retry_count = 3 (> 2) => permanently dead_letter!
    await runProactiveSweep(localEnv.env, failingAiService, { nowMs: nowMs + 120_000 });
    row = localEnv.sqlite
      .prepare(`SELECT status, retry_count, last_error FROM proactive_jobs WHERE id = 'job_chaos_08'`)
      .get() as { status: string; retry_count: number; last_error: string };
    expect(row.status).toBe("dead_letter");
    expect(row.retry_count).toBe(3);
    expect(row.last_error).toContain("Simulated upstream LLM outage");

    // Tick 4 -> permanently ignored (0 batches claimed!)
    const tick4 = await runProactiveSweep(localEnv.env, failingAiService, {
      nowMs: nowMs + 180_000,
    });
    expect(tick4.batchesClaimed).toBe(0);
  });

  it("CHAOS-09: schedule_proactive_check rejects due_at < now + 12h and accepts >= +12h", async () => {
    const localEnv = createLocalTestEnv();
    const { user, roomId, plantId, threadId, nowMs } = await seedBaseChaosFixture(localEnv);

    await localEnv.env.DB.prepare(
      `INSERT INTO ai_runs (id, user_id, thread_id, idempotency_key, state, created_at)
       VALUES ('run_chaos_09', ?, ?, 'idem_chaos_09', 'executing_tools', ?)`,
    )
      .bind(user.id, threadId, nowMs)
      .run();

    const dummyContextPack: SaviaAgentContextPack = {
      schema_version: "2.0.0",
      language: "EN",
      user_units: "metric",
      assembled_at_utc: new Date(nowMs).toISOString(),
      target_plant: {
        plant_id: plantId,
        nickname: "Window Monstera",
        species_scientific: "Monstera deliciosa",
        species_common: "Monstera",
        pot_type: "terracotta",
        pot_size_cm: 22,
        soil_type: "chunky_aroid",
        watering_guidance_ml: 480,
        check_interval_days: 9,
      },
      room_context: { room_id: roomId, room_name: "Living Room", light_notes: null, placement_photo_stub: null },
      sibling_plants: [],
      compact_care_actions: [],
      pending_proactive_jobs: [],
      photo_alt_index: [],
      clinical_memory_card: null,
      hot_window_messages: [],
    };

    const toolCtx = {
      env: localEnv.env,
      userId: user.id,
      runId: "run_chaos_09",
      threadId,
      language: "EN" as const,
      userUnits: "metric" as const,
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs,
      contextPack: dummyContextPack,
      gateway: new MockBotanicalLLMGateway("gemini"),
      counters: createInitialToolRunCounters(),
    };

    // 2 hours ahead (< 12h) MUST BE REJECTED!
    const rejected = await executeCanonicalTool(
      "schedule_proactive_check",
      {
        plant_id: plantId,
        room_id: roomId,
        job_type: "water_check",
        due_at: nowMs + 2 * 3_600_000,
        suggested_action_json: {},
        prompt_goal: "Spammy 2-hour reminder",
      },
      toolCtx,
    );
    expect(rejected.ok).toBe(false);
    expect(rejected.errorCode).toBe("PROACTIVE_SPACING_TOO_SHORT");

    // 13 hours ahead (>= 12h) succeeds cleanly!
    const accepted = await executeCanonicalTool(
      "schedule_proactive_check",
      {
        plant_id: plantId,
        room_id: roomId,
        job_type: "water_check",
        due_at: nowMs + MIN_PROACTIVE_SPACING_MS + 3_600_000,
        suggested_action_json: {},
        prompt_goal: "Check topsoil tomorrow morning",
      },
      toolCtx,
    );
    expect(accepted.ok).toBe(true);
  });

  it("CHAOS-10: Enforces 80% USD degrade, 100% hard-stop, 6/min burst cap, and owner 250/day hard cap", async () => {
    const localEnv = createLocalTestEnv({ AI_DAILY_BUDGET_USD: "5.00" });
    const { user, threadId, nowMs } = await seedBaseChaosFixture(localEnv, { aiDailyQuota: -1 });

    // Seed $4.10 daily spend (82% of $5.00 budget)
    await localEnv.env.DB.prepare(
      `INSERT INTO ai_runs (id, user_id, thread_id, idempotency_key, state, estimated_cost_usd, created_at)
       VALUES ('run_spend_80', ?, ?, 'idem_spend_80', 'completed', 4.10, ?)`,
    )
      .bind(user.id, threadId, nowMs - 300_000)
      .run();

    const breaker80 = await checkUserAndBudgetCircuitBreakers(
      localEnv.env.DB,
      localEnv.env,
      user,
      nowMs,
    );
    expect(breaker80.degradedToTier1).toBe(true);

    const cronBudget80 = await checkGlobalBudgetForCron(localEnv.env.DB, localEnv.env, nowMs);
    expect(cronBudget80.allowProactiveCron).toBe(false);

    // Push spend to $5.05 (101% of $5.00 budget) -> hard-stop 503 with calm zero-jargon message!
    await localEnv.env.DB.prepare(
      `INSERT INTO ai_runs (id, user_id, thread_id, idempotency_key, state, estimated_cost_usd, created_at)
       VALUES ('run_spend_100', ?, ?, 'idem_spend_100', 'completed', 0.95, ?)`,
    )
      .bind(user.id, threadId, nowMs - 240_000)
      .run();

    let caughtBudgetErr: unknown = null;
    try {
      await checkUserAndBudgetCircuitBreakers(localEnv.env.DB, localEnv.env, user, nowMs);
    } catch (err) {
      caughtBudgetErr = err;
    }
    expect(caughtBudgetErr).toBeInstanceOf(AppError);
    const budgetAppErr = caughtBudgetErr as AppError;
    expect(budgetAppErr.status).toBe(503);
    expect(budgetAppErr.code).toBe("SERVICE_BUSY");
    expect(assertNoEngineeringJargon([budgetAppErr.userMessage]).pass).toBe(true);

    // Burst cap: 6 runs inside last 60s -> 7th run rejected with HTTP 429
    const burstEnv = createLocalTestEnv({ AI_DAILY_BUDGET_USD: "100.00" });
    const burstSeed = await seedBaseChaosFixture(burstEnv, { aiDailyQuota: 50 });
    for (let i = 0; i < MAX_RUNS_PER_MINUTE; i++) {
      await burstEnv.env.DB.prepare(
        `INSERT INTO ai_runs (id, user_id, thread_id, idempotency_key, state, estimated_cost_usd, created_at)
         VALUES (?, ?, ?, ?, 'completed', 0.001, ?)`,
      )
        .bind(`run_burst_${i}`, burstSeed.user.id, burstSeed.threadId, `idem_burst_${i}`, burstSeed.nowMs - 5_000)
        .run();
    }
    await expect(
      checkUserAndBudgetCircuitBreakers(burstEnv.env.DB, burstEnv.env, burstSeed.user, burstSeed.nowMs),
    ).rejects.toMatchObject({ status: 429, code: "RATE_LIMITED" });

    // Owner safety hard cap: even ai_daily_quota = -1 caps at 250 runs/day!
    const ownerEnv = createLocalTestEnv({ AI_DAILY_BUDGET_USD: "100.00" });
    const ownerSeed = await seedBaseChaosFixture(ownerEnv, { aiDailyQuota: -1 });
    const insertStmt = ownerEnv.sqlite.prepare(
      `INSERT INTO ai_runs (id, user_id, thread_id, idempotency_key, state, estimated_cost_usd, created_at)
       VALUES (?, ?, ?, ?, 'completed', 0.001, ?)`,
    );
    ownerEnv.sqlite.exec("BEGIN");
    for (let i = 0; i < OWNER_SAFETY_HARD_CAP_RUNS_PER_DAY; i++) {
      insertStmt.run(
        `run_owner_${i}`,
        ownerSeed.user.id,
        ownerSeed.threadId,
        `idem_owner_${i}`,
        ownerSeed.nowMs - 7_200_000, // 2h ago so minute/hour burst caps don't trigger first
      );
    }
    ownerEnv.sqlite.exec("COMMIT");

    await expect(
      checkUserAndBudgetCircuitBreakers(ownerEnv.env.DB, ownerEnv.env, ownerSeed.user, ownerSeed.nowMs),
    ).rejects.toMatchObject({ status: 429, code: "DAILY_LIMIT_REACHED" });
  });
});
