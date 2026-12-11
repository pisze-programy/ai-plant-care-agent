import { afterEach, describe, expect, it, vi } from "vitest";
import {
  calculateEstimatedCostUsd,
  createInitialToolRunCounters,
  executeCanonicalTool,
  LiveGeminiGateway,
  LiveOpenAIGateway,
  LLMGatewayError,
  MockBotanicalLLMGateway,
  resolveGatewayBundle,
  runAgentTurn,
  type LlmExpertConsultRequest,
  type LlmExpertConsultResponse,
  type LlmGatewayRequest,
  type LlmGatewayResponse,
} from "../../backend/src/ai/index";
import {
  DEFAULT_FEATURE_FLAGS,
  type SaviaAgentContextPack,
  type UserRow,
} from "../../backend/src/types";
import { createLocalTestEnv } from "../lib/local_env.js";

function makeMinimalContextPack(nowMs: number): SaviaAgentContextPack {
  return {
    schema_version: "2.0.0",
    language: "EN",
    user_units: "metric",
    assembled_at_utc: new Date(nowMs).toISOString(),
    target_plant: {
      plant_id: "plt_owner_01",
      nickname: "Window Monstera",
      species_scientific: "Monstera deliciosa",
      species_common: "Monstera",
      pot_type: "terracotta",
      pot_size_cm: 22,
      soil_type: "chunky_aroid",
      watering_guidance_ml: 480,
      check_interval_days: 9,
    },
    room_context: {
      room_id: "room_owner_01",
      room_name: "Living Room",
      light_notes: "Bright east window",
      placement_photo_stub: null,
    },
    sibling_plants: [],
    compact_care_actions: [],
    pending_proactive_jobs: [],
    photo_alt_index: [],
    clinical_memory_card: null,
    hot_window_messages: [],
  };
}

function makeGatewayRequest(overrides: Partial<LlmGatewayRequest> = {}): LlmGatewayRequest {
  const nowMs = Date.parse("2026-12-10T10:00:00Z");
  const pack = makeMinimalContextPack(nowMs);
  return {
    runId: "run_wire_test",
    provider: "gemini",
    modelTier: "tier2_vision",
    modelId: "gemini-3.8-flash",
    enableWebSearch: true,
    systemPrompt: "You are Savia.",
    contextPackJson: JSON.stringify(pack),
    contextPack: pack,
    userMessage: "Check my plant.",
    roomScope: false,
    attachedPhotoIds: [],
    featureFlags: { ai_web_search_enabled: true, ai_expert_subagent_enabled: true },
    degradedToTier1: false,
    onDemandImages: [
      {
        photoId: "img_01",
        mimeType: "image/jpeg",
        bytesBase64: "AAAA",
        detail: "high",
      },
    ],
    toolDeclarations: [
      {
        name: "list_room_plants",
        description: "List plants in room",
        parameters: { type: "object", properties: { room_id: { type: "string" } }, required: ["room_id"] },
      },
    ],
    toolHistory: [
      {
        callId: "call_abc_123",
        name: "list_room_plants",
        arguments: { room_id: "room_owner_01" },
        resultJson: JSON.stringify({ plants: [] }),
      },
    ],
    iteration: 1,
    responseJsonSchema: { type: "object" },
    maxOutputTokens: 600,
    timeoutMs: 5000,
    ...overrides,
  };
}

afterEach(() => {
  vi.unstubAllGlobals();
});

describe("Live Provider Protocol, Specialist Vision, Ownership & Trace Audits", () => {
  it("LiveGeminiGateway emits alternating model(functionCall) -> function(functionResponse), omits google_search with functionDeclarations, and never double-bills image tokens", async () => {
    const capturedBodies: Array<Record<string, unknown>> = [];
    const mockFetch = vi.fn(async (_url: unknown, init?: RequestInit) => {
      capturedBodies.push(JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>);
      return new Response(
        JSON.stringify({
          candidates: [
            {
              content: {
                parts: [
                  {
                    text: JSON.stringify({
                      mode: "act_and_reply",
                      language: "EN",
                      assistant_message: "Your Living Room Monstera looks healthy.",
                      compact_summary: "Monstera looks healthy.",
                      clarification_chips: [],
                      action_cards: [],
                      tool_receipts: [],
                      citations: [],
                    }),
                  },
                ],
              },
            },
          ],
          usageMetadata: {
            promptTokenCount: 1500,
            cachedContentTokenCount: 0,
            candidatesTokenCount: 100,
          },
        }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    });
    vi.stubGlobal("fetch", mockFetch);

    const gw = new LiveGeminiGateway("test-gemini-key");
    const res = await gw.generateTurnStep(makeGatewayRequest());

    expect(mockFetch).toHaveBeenCalledTimes(1);
    const body = capturedBodies[0];
    expect(body).toBeDefined();
    const contents = (body?.["contents"] ?? []) as Array<{ role: string; parts: Array<Record<string, unknown>> }>;
    expect(contents.map((c) => c.role)).toEqual(["user", "model", "function"]);
    expect(contents[1]?.parts[0]?.["functionCall"]).toEqual({
      name: "list_room_plants",
      args: { room_id: "room_owner_01" },
    });
    expect(contents[2]?.parts[0]?.["functionResponse"]).toEqual({
      name: "list_room_plants",
      response: { result: JSON.stringify({ plants: [] }) },
    });

    // Must NEVER mix google_search alongside functionDeclarations in generateTurnStep
    const tools = (body?.["tools"] ?? []) as Array<Record<string, unknown>>;
    expect(tools.length).toBe(1);
    expect(tools[0]?.["google_search"]).toBeUndefined();
    expect(tools[0]?.["functionDeclarations"]).toBeDefined();

    // Cost must equal promptTokenCount (1500) + candidatesTokenCount (100), NOT 1500 + 560!
    const expectedExactCost = calculateEstimatedCostUsd({
      modelId: "gemini-3.8-flash",
      inputTokens: 1500,
      outputTokens: 100,
      imageTokens: 560,
      inputTokensIncludesImages: true,
    });
    expect(res.usage.estimatedCostUsd).toBe(expectedExactCost);
    expect(res.usage.imageTokens).toBe(560);
  });

  it("LiveOpenAIGateway emits assistant(tool_calls) before tool response and never double-bills image tokens", async () => {
    const capturedBodies: Array<Record<string, unknown>> = [];
    const mockFetch = vi.fn(async (_url: unknown, init?: RequestInit) => {
      capturedBodies.push(JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>);
      return new Response(
        JSON.stringify({
          choices: [
            {
              message: {
                content: JSON.stringify({
                  mode: "act_and_reply",
                  language: "EN",
                  assistant_message: "Your Living Room Monstera looks healthy.",
                  compact_summary: "Monstera looks healthy.",
                  clarification_chips: [],
                  action_cards: [],
                  tool_receipts: [],
                  citations: [],
                }),
              },
            },
          ],
          usage: {
            prompt_tokens: 1500,
            completion_tokens: 100,
          },
        }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    });
    vi.stubGlobal("fetch", mockFetch);

    const gw = new LiveOpenAIGateway("test-openai-key");
    const res = await gw.generateTurnStep(
      makeGatewayRequest({ provider: "openai", modelId: "gpt-5-mini" }),
    );

    expect(mockFetch).toHaveBeenCalledTimes(1);
    const messages = (capturedBodies[0]?.["messages"] ?? []) as Array<Record<string, unknown>>;
    expect(messages.map((m) => m["role"])).toEqual(["system", "user", "assistant", "tool"]);
    const assistantMsg = messages[2];
    expect(assistantMsg?.["tool_calls"]).toEqual([
      {
        id: "call_abc_123",
        type: "function",
        function: {
          name: "list_room_plants",
          arguments: JSON.stringify({ room_id: "room_owner_01" }),
        },
      },
    ]);
    expect(messages[3]?.["tool_call_id"]).toBe("call_abc_123");

    const expectedExactCost = calculateEstimatedCostUsd({
      modelId: "gpt-5-mini",
      inputTokens: 1500,
      outputTokens: 100,
      imageTokens: 425,
      inputTokensIncludesImages: true,
    });
    expect(res.usage.estimatedCostUsd).toBe(expectedExactCost);
  });

  it("resolveGatewayBundle in LLM_GATEWAY_MODE=live NEVER silently falls back to MockBotanicalLLMGateway when API keys are missing", async () => {
    const localEnv = createLocalTestEnv({
      LLM_GATEWAY_MODE: "live",
      GEMINI_API_KEY: "",
      OPENAI_API_KEY: "",
    });
    const bundle = resolveGatewayBundle(localEnv.env, "gemini", {
      createMock: (p) => new MockBotanicalLLMGateway(p),
      createGemini: (k) => new LiveGeminiGateway(k),
      createOpenAI: (k) => new LiveOpenAIGateway(k),
    });

    expect(bundle.primary.isMock).toBe(false);
    expect(bundle.fallback.isMock).toBe(false);
    await expect(bundle.primary.generateTurnStep(makeGatewayRequest())).rejects.toBeInstanceOf(
      LLMGatewayError,
    );
  });

  it("consult_botany_expert loads args.image_ids from D1 + R2 directly and enforces user ownership", async () => {
    const localEnv = createLocalTestEnv();
    const nowMs = Date.parse("2026-12-10T10:00:00Z");

    await localEnv.env.DB.batch([
      localEnv.env.DB.prepare(
        `INSERT INTO users (id, apple_sub, preferred_language, measurement_unit, ai_daily_quota, created_at, updated_at)
         VALUES ('usr_a', 'sub_a', 'en', 'metric', 50, ?, ?), ('usr_b', 'sub_b', 'en', 'metric', 50, ?, ?)`,
      ).bind(nowMs, nowMs, nowMs, nowMs),
      localEnv.env.DB.prepare(
        `INSERT INTO rooms (id, user_id, name, created_at, updated_at)
         VALUES ('room_owner_01', 'usr_a', 'Living Room', ?, ?), ('room_other_b', 'usr_b', 'Other Room', ?, ?)`,
      ).bind(nowMs, nowMs, nowMs, nowMs),
      localEnv.env.DB.prepare(
        `INSERT INTO plants (id, user_id, room_id, nickname, care_profile_json, created_at, updated_at)
         VALUES ('plt_owner_01', 'usr_a', 'room_owner_01', 'Ficus', '{}', ?, ?)`,
      ).bind(nowMs, nowMs),
      localEnv.env.DB.prepare(
        `INSERT INTO photos (
          id, user_id, plant_id, room_id, kind, r2_full_key, r2_thumb_key, sha256,
          mime_type, bytes_full, bytes_thumb, width, height, alt_text_short,
          visual_observations_json, caption_model, captured_at, updated_at
        ) VALUES
          ('img_before', 'usr_a', 'plt_owner_01', 'room_owner_01', 'plant_timeline', 'k_before', 'kt_1', 's1', 'image/jpeg', 4, 4, 1600, 1200, 'Before', '{}', 'gemini-3.1-flash-lite', ?, ?),
          ('img_after', 'usr_a', 'plt_owner_01', 'room_owner_01', 'plant_timeline', 'k_after', 'kt_2', 's2', 'image/jpeg', 4, 4, 1600, 1200, 'After', '{}', 'gemini-3.1-flash-lite', ?, ?),
          ('img_other_user', 'usr_b', NULL, 'room_other_b', 'plant_timeline', 'k_other', 'kt_3', 's3', 'image/jpeg', 4, 4, 1600, 1200, 'Other', '{}', 'gemini-3.1-flash-lite', ?, ?)`,
      ).bind(nowMs, nowMs, nowMs, nowMs, nowMs, nowMs),
      localEnv.env.DB.prepare(
        `INSERT INTO ai_threads (id, user_id, plant_id, room_id, updated_at)
         VALUES ('thr_a', 'usr_a', 'plt_owner_01', 'room_owner_01', ?)`,
      ).bind(nowMs),
      localEnv.env.DB.prepare(
        `INSERT INTO ai_runs (id, user_id, thread_id, idempotency_key, state, created_at)
         VALUES ('run_audit_1', 'usr_a', 'thr_a', 'idem_audit_1', 'executing_tools', ?)`,
      ).bind(nowMs),
    ]);

    localEnv.r2Store.set("k_before", new Uint8Array([0xff, 0xd8, 0xff, 0xe0]));
    localEnv.r2Store.set("k_after", new Uint8Array([0xff, 0xd8, 0xff, 0xe1]));
    localEnv.r2Store.set("k_other", new Uint8Array([0xff, 0xd8, 0xff, 0xe2]));

    let capturedExpertReq: LlmExpertConsultRequest | null = null;
    class SpyExpertGateway extends MockBotanicalLLMGateway {
      public override async consultBotanyExpert(
        req: LlmExpertConsultRequest,
      ): Promise<LlmExpertConsultResponse> {
        capturedExpertReq = req;
        return super.consultBotanyExpert(req);
      }
    }

    const ctx = {
      env: localEnv.env,
      userId: "usr_a",
      runId: "run_audit_1",
      threadId: "thr_a",
      language: "EN" as const,
      userUnits: "metric" as const,
      flags: DEFAULT_FEATURE_FLAGS,
      degradedToTier1: false,
      nowMs,
      contextPack: makeMinimalContextPack(nowMs),
      gateway: new SpyExpertGateway("gemini"),
      counters: createInitialToolRunCounters(),
    };

    // Call consult_botany_expert directly without prior inspect_image!
    const expertRes = await executeCanonicalTool(
      "consult_botany_expert",
      {
        plant_id: "plt_owner_01",
        question: "Compare yellowing across before and after photos",
        thinking_level: "high",
        image_ids: ["img_before", "img_after"],
      },
      ctx,
    );

    expect(expertRes.ok).toBe(true);
    expect(capturedExpertReq).not.toBeNull();
    const sentImages = (capturedExpertReq as unknown as LlmExpertConsultRequest).images;
    expect(sentImages.map((i) => i.photoId)).toEqual(["img_before", "img_after"]);
    expect(sentImages[0]?.bytesBase64.length).toBeGreaterThan(0);

    // Cross-user ownership checks on mutating tools MUST reject usr_b's room/photo IDs!
    const crossRoomCreate = await executeCanonicalTool(
      "create_plant",
      {
        room_id: "room_other_b",
        nickname: "Injected",
        species_scientific: "Monstera deliciosa",
        species_common: "Monstera",
        care_profile: {
          canopy_size: "medium",
          plant_height_cm: 50,
          pot_diameter_cm: 16,
          pot_material: "plastic",
          has_drainage_hole: true,
          soil_mix: "chunky_aroid",
          growth_stage: "mature",
          light_exposure: "bright_indirect",
          microclimate_notes: "",
          water_volume_ml: 250,
          base_check_interval_days: 8,
          active_recovery_plan: null,
        },
      },
      ctx,
    );
    expect(crossRoomCreate.ok).toBe(false);
    expect(crossRoomCreate.errorCode).toBe("NOT_FOUND");

    const crossRoomUpdate = await executeCanonicalTool(
      "update_plant",
      { plant_id: "plt_owner_01", room_id: "room_other_b", reason: "Attempt cross-tenant move" },
      ctx,
    );
    expect(crossRoomUpdate.ok).toBe(false);

    const crossPhotoAction = await executeCanonicalTool(
      "log_care_action",
      {
        plant_id: "plt_owner_01",
        action_type: "observe",
        amount_ml: null,
        summary_1line: "Observed",
        photo_id: "img_other_user",
      },
      ctx,
    );
    expect(crossPhotoAction.ok).toBe(false);

    const crossPhotoRoom = await executeCanonicalTool(
      "update_room_context",
      { room_id: "room_owner_01", placement_photo_id: "img_other_user" },
      ctx,
    );
    expect(crossPhotoRoom.ok).toBe(false);
  });

  it("orchestrator runs 1 bounded schema-repair retry on invalid output and writes failed ai_traces row on fatal error", async () => {
    const localEnv = createLocalTestEnv();
    const nowMs = Date.parse("2026-12-10T10:00:00Z");

    const user: UserRow = {
      id: "usr_repair",
      apple_sub: "sub_repair",
      email_hash: null,
      preferred_language: "en",
      measurement_unit: "metric",
      apple_refresh_token_enc: null,
      storekit_original_tx_id: null,
      ai_daily_quota: 50,
      feature_overrides_json: "{}",
      reminder_time: "08:30",
      quiet_hours_start: "22:00",
      quiet_hours_end: "08:00",
      timezone: "UTC",
      created_at: nowMs,
      updated_at: nowMs,
    };

    await localEnv.env.DB.batch([
      localEnv.env.DB.prepare(
        `INSERT INTO users (id, apple_sub, preferred_language, measurement_unit, ai_daily_quota, created_at, updated_at)
         VALUES ('usr_repair', 'sub_repair', 'en', 'metric', 50, ?, ?)`,
      ).bind(nowMs, nowMs),
      localEnv.env.DB.prepare(
        `INSERT INTO rooms (id, user_id, name, created_at, updated_at) VALUES ('room_r', 'usr_repair', 'Living Room', ?, ?)`,
      ).bind(nowMs, nowMs),
      localEnv.env.DB.prepare(
        `INSERT INTO plants (id, user_id, room_id, nickname, care_profile_json, created_at, updated_at)
         VALUES ('plt_r', 'usr_repair', 'room_r', 'Monstera', '{}', ?, ?)`,
      ).bind(nowMs, nowMs),
      localEnv.env.DB.prepare(
        `INSERT INTO ai_threads (id, user_id, plant_id, room_id, clinical_memory_json, active_card_version, last_compacted_seq, updated_at)
         VALUES ('thr_r', 'usr_repair', 'plt_r', 'room_r', '{}', 0, 0, ?)`,
      ).bind(nowMs),
    ]);

    // Part A: Invalid schema on first response -> 1 bounded repair retry succeeds!
    let attempts = 0;
    let sawRepairHint = false;
    class RepairGateway extends MockBotanicalLLMGateway {
      public override async generateTurnStep(req: LlmGatewayRequest): Promise<LlmGatewayResponse> {
        attempts += 1;
        if (attempts === 1) {
          return {
            provider: "gemini",
            modelId: "gemini-3.1-flash-lite",
            toolCalls: [],
            finalOutput: null, // Simulates Zod validation failure on attempt 1
            groundedCitations: [],
            usage: { inputTokens: 300, cachedInputTokens: 0, outputTokens: 50, imageTokens: 0, estimatedCostUsd: 0.0002 },
          };
        }
        sawRepairHint = Boolean(req.schemaRepairHint);
        return super.generateTurnStep(req);
      }
    }

    const repaired = await runAgentTurn(
      {
        env: localEnv.env,
        user,
        runId: "run_repair_ok",
        threadId: "thr_r",
        idempotencyKey: "idem_repair_ok",
        scope: "plant",
        plantId: "plt_r",
        roomId: "room_r",
        userMessage: "How much water does my Monstera need?",
        attachedPhotoIds: [],
        flags: DEFAULT_FEATURE_FLAGS,
        degradedToTier1: false,
        nowMs,
      },
      { gateways: { primary: new RepairGateway("gemini"), fallback: new MockBotanicalLLMGateway("openai") } },
    );

    expect(attempts).toBe(2);
    expect(sawRepairHint).toBe(true);
    expect(repaired.errorCode).toBeNull();

    // Part B: Hard failure writes an anonymized failed ai_traces row with schema_valid = 0 and error_code!
    class FatalGateway extends MockBotanicalLLMGateway {
      public override async generateTurnStep(): Promise<LlmGatewayResponse> {
        throw new LLMGatewayError({
          message: "Simulated non-retryable failure",
          statusCode: 400,
          provider: "gemini",
          code: "GEMINI_HTTP_400",
          retryable: false,
        });
      }
    }

    await expect(
      runAgentTurn(
        {
          env: localEnv.env,
          user,
          runId: "run_trace_fail",
          threadId: "thr_r",
          idempotencyKey: "idem_trace_fail",
          scope: "plant",
          plantId: "plt_r",
          roomId: "room_r",
          userMessage: "Trigger failure",
          attachedPhotoIds: [],
          flags: DEFAULT_FEATURE_FLAGS,
          degradedToTier1: false,
          nowMs: nowMs + 1000,
        },
        { gateways: { primary: new FatalGateway("gemini"), fallback: new MockBotanicalLLMGateway("openai") } },
      ),
    ).rejects.toBeInstanceOf(LLMGatewayError);

    const traceRow = localEnv.sqlite
      .prepare(`SELECT schema_valid, error_code FROM ai_traces WHERE run_id = 'run_trace_fail'`)
      .get() as { schema_valid: number; error_code: string } | undefined;
    expect(traceRow).toBeDefined();
    expect(traceRow?.schema_valid).toBe(0);
    expect(traceRow?.error_code).toBe("GEMINI_HTTP_400");
  });
});
