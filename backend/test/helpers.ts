import { applyD1Migrations } from "cloudflare:test";
import { env } from "cloudflare:workers";
import type {
  AgentTurnInput,
  AgentTurnOutput,
  PhotoCaptionInput,
  PhotoCaptionOutput,
  ProactiveTriageInput,
  ProactiveTriageOutput,
  SaviaAIService,
} from "../src/ai/contracts";
import { createApp } from "../src/app";
import { generateId } from "../src/auth/crypto";
import { clearAppleJwksCooldownForTests } from "../src/auth/live-siwa-verifier";
import { MockSIWAVerifier } from "../src/auth/mock-siwa-verifier";
import { clearFlagCacheForTests } from "../src/flags/kv-flags";
import { MockAPNsClient } from "../src/push/mock-apns-client";
import type { Env } from "../src/env";

export const TEST_FORBIDDEN_JARGON =
  /\b(?:gemini|hydrogen|flash-lite|gpt(?:-\w+)?|llm|harness|cron|zod|schema|alt-text|zero[\s-]replay|tool[\s-]receipts?|dossier|siblings?|clinical[\s-]memory|subagent|web_search\w*|inspect_image|create_plant|update_plant|log_care_action|act_\d+|img_\d+|plt_\d+|quota|feature[\s-]flags?|storekit|exif|apns|workers|d1|r2|kv)\b/gi;

export async function resetBackendState(): Promise<void> {
  await applyD1Migrations(env.DB, env.TEST_MIGRATIONS);

  // Clear all rows cleanly between tests in FK-safe order
  await env.DB.batch([
    env.DB.prepare("DELETE FROM ai_traces"),
    env.DB.prepare("DELETE FROM deletion_jobs"),
    env.DB.prepare("DELETE FROM ai_memory_card_versions"),
    env.DB.prepare("DELETE FROM ai_run_steps"),
    env.DB.prepare("DELETE FROM tool_audit_log"),
    env.DB.prepare("DELETE FROM proactive_jobs"),
    env.DB.prepare("DELETE FROM ai_runs"),
    env.DB.prepare("DELETE FROM ai_messages"),
    env.DB.prepare("DELETE FROM ai_threads"),
    env.DB.prepare("DELETE FROM care_actions"),
    env.DB.prepare("DELETE FROM photos"),
    env.DB.prepare("DELETE FROM plants"),
    env.DB.prepare("DELETE FROM rooms"),
    env.DB.prepare("DELETE FROM device_push_tokens"),
    env.DB.prepare("DELETE FROM users"),
  ]);

  // Clear R2 objects
  const listed = await env.PHOTOS_BUCKET.list({ limit: 1000 });
  if (listed.objects.length > 0) {
    await env.PHOTOS_BUCKET.delete(listed.objects.map((o) => o.key));
  }

  // Clear KV keys
  await env.FLAGS_KV.delete("flags:global");
  await env.FLAGS_KV.delete("apple:jwks");

  clearFlagCacheForTests();
  clearAppleJwksCooldownForTests();
  MockSIWAVerifier.clearRevokedTokens();
  MockAPNsClient.clearSentNotifications();
}

export function makeJpegBytes(totalLength = 512): Uint8Array {
  const bytes = new Uint8Array(Math.max(16, totalLength));
  // Valid JPEG SOI + APP0 JFIF markers + EOI tail
  bytes[0] = 0xff;
  bytes[1] = 0xd8;
  bytes[2] = 0xff;
  bytes[3] = 0xe0;
  bytes[bytes.length - 2] = 0xff;
  bytes[bytes.length - 1] = 0xd9;
  for (let i = 4; i < bytes.length - 2; i += 1) {
    bytes[i] = (i * 31) & 0xff;
  }
  return bytes;
}

export interface TestAIController {
  service: SaviaAIService;
  turnCalls: AgentTurnInput[];
  captionCalls: PhotoCaptionInput[];
  triageCalls: ProactiveTriageInput[];
  nextTurnCostUsd: number;
  nextPhotoQuality: "clear" | "blurry" | "dark" | "too_far";
  smartSilence: boolean;
  failNextTriage: boolean;
  rescheduleOffsetMs: number | null;
}

export function createTestAIController(): TestAIController {
  const controller: TestAIController = {
    turnCalls: [],
    captionCalls: [],
    triageCalls: [],
    nextTurnCostUsd: 0.001,
    nextPhotoQuality: "clear",
    smartSilence: false,
    failNextTriage: false,
    rescheduleOffsetMs: null,
    service: {
      async runAgentTurn(input: AgentTurnInput): Promise<AgentTurnOutput> {
        controller.turnCalls.push(input);
        const msgId = generateId("msg");
        const isPl = input.user.preferred_language === "pl";
        const replyText = isPl
          ? "Zapisane — sprawdziłam stan Twoich roślin."
          : "All set — I checked on your plants and noted that down.";

        return {
          runId: input.runId,
          threadId: input.threadId,
          state: "completed",
          assistantMessageId: msgId,
          modelTier: input.degradedToTier1 ? "tier1_fast" : "tier2_vision",
          modelId: input.degradedToTier1
            ? "gemini-3.1-flash-lite"
            : "gemini-3.8-flash",
          provider: "gemini",
          inputTokens: 1400,
          cachedInputTokens: 400,
          outputTokens: 180,
          imageTokens: 0,
          imageTokensSaved: 1120,
          estimatedCostUsd: controller.nextTurnCostUsd,
          expertEscalated: false,
          webSearchUsed: false,
          compactionTriggered: false,
          toolsCalled: [],
          failoverUsed: false,
          retryCount: 0,
          errorCode: null,
          response: {
            mode: "act_and_reply",
            language: isPl ? "PL" : "EN",
            assistant_message: replyText,
            compact_summary: replyText,
            clarification_chips: [],
            action_cards: [],
            tool_receipts: [],
            citations: [],
          },
        };
      },

      async captionUploadedPhoto(
        input: PhotoCaptionInput,
      ): Promise<PhotoCaptionOutput> {
        controller.captionCalls.push(input);
        const quality = controller.nextPhotoQuality;
        const isBlurryOrDark = quality !== "clear";
        const isPl = input.user.preferred_language === "pl";
        const altTextByQuality: Record<typeof quality, string> = {
          clear:
            "Healthy Monstera deliciosa in a terracotta pot near bright window light",
          blurry: "Out of focus blurry plant photo in dim room",
          dark: "Very dark underexposed photo of potted foliage",
          too_far: "Photo taken too far away from potted plant across room",
        };
        const guidanceByQuality: Record<typeof quality, string | null> = {
          clear: null,
          blurry: isPl
            ? "Zdjęcie jest lekko rozmazane — zrób bliższe ujęcie w jaśniejszym świetle."
            : "That photo is a little blurry — try a closer shot in brighter light.",
          dark: isPl
            ? "Zdjęcie jest nieco za ciemne — podejdź bliżej naturalnego światła i zrób kolejne ujęcie."
            : "That photo is a little dark — try moving closer to natural light and taking another shot.",
          too_far: isPl
            ? "Zdjęcie jest zrobione zbyt daleko — zrób bliższe ujęcie liści i doniczki."
            : "That photo is a little far away — try a closer shot of the leaves and pot.",
        };
        return {
          altTextShort: altTextByQuality[quality],
          visualObservations: {
            species_common: isBlurryOrDark ? null : "Swiss Cheese Plant",
            species_scientific: isBlurryOrDark ? null : "Monstera deliciosa",
            confidence: isBlurryOrDark ? 0.35 : 0.92,
            is_blurry_or_dark: isBlurryOrDark,
            leaf_condition: isBlurryOrDark
              ? altTextByQuality[quality]
              : "Glossy green fenestrated leaves",
            soil_surface: isBlurryOrDark ? null : "Slightly dry chunky bark mix",
            pests_or_spots_detected: false,
            estimated_pot_material: isBlurryOrDark ? null : "terracotta",
            estimated_pot_diameter_cm: isBlurryOrDark ? null : 22,
            estimated_canopy_size: isBlurryOrDark ? null : "large",
            has_visible_drainage: isBlurryOrDark ? null : true,
          },
          captionModel: "gemini-3.1-flash-lite",
          provider: "gemini",
          inputTokens: 600,
          outputTokens: 140,
          imageTokens: 258,
          estimatedCostUsd: 0.0005,
          photoQuality: quality,
          retakeGuidance: guidanceByQuality[quality],
          onboarding: input.triggerOnboarding
            ? {
                status: isBlurryOrDark ? "needs_retake" : "auto_created",
                confidence: isBlurryOrDark ? 0.35 : 0.92,
                plantId: isBlurryOrDark ? null : input.plantId,
                threadId: null,
                auditId: null,
                proactiveJobId: null,
                suggestedNickname: isBlurryOrDark ? null : "Living Room Monstera",
                speciesCommon: isBlurryOrDark ? null : "Swiss Cheese Plant",
                speciesScientific: isBlurryOrDark ? null : "Monstera deliciosa",
                careProfile: null,
                consumerMessage:
                  guidanceByQuality[quality] ?? "Saved your Swiss Cheese Plant!",
                clarificationChips: [],
              }
            : null,
        };
      },

      async triageProactiveRoom(
        input: ProactiveTriageInput,
      ): Promise<ProactiveTriageOutput> {
        controller.triageCalls.push(input);
        if (controller.failNextTriage) {
          throw new Error("Simulated transient LLM timeout during room triage");
        }

        const isPl = input.user.preferred_language === "pl";
        const firstPlant = input.plants[0];
        return {
          smartSilence: controller.smartSilence,
          title: isPl ? "Poranne przypomnienie" : "Morning check-in",
          body: isPl
            ? "Sprawdź ziemię u swoich roślin w Salonie."
            : "Good morning — check the top soil in your Living Room today.",
          actionCards: [],
          compactSummary: isPl
            ? "Poranne przypomnienie dla Salonu"
            : "Morning check-in for Living Room",
          modelId: "gemini-3.1-flash-lite",
          provider: "gemini",
          inputTokens: 1100,
          outputTokens: 160,
          estimatedCostUsd: 0.0007,
          notifiedJobIds: input.dueJobs.map((j) => j.id),
          rescheduleSuggestions:
            controller.rescheduleOffsetMs !== null && firstPlant
              ? [
                  {
                    plantId: firstPlant.id,
                    jobType: "water_check",
                    dueAtMs: input.nowMs + controller.rescheduleOffsetMs,
                    promptGoal: "Follow up on soil moisture",
                  },
                ]
              : [],
        };
      },
    },
  };

  return controller;
}

export interface SignedInTestUser {
  accessToken: string;
  refreshToken: string;
  deviceId: string;
  userId: string;
  appleSub: string;
}

export async function signInTestUser(
  app: ReturnType<typeof createApp>,
  testEnv: Env,
  options?: {
    appleSub?: string;
    preferredLanguage?: "en" | "pl";
    measurementUnit?: "metric" | "imperial";
    timezone?: string;
    withAuthCode?: boolean;
  },
): Promise<SignedInTestUser> {
  const appleSub = options?.appleSub ?? `apple_sub_${crypto.randomUUID().slice(0, 8)}`;
  const res = await app.fetch(
    new Request("https://api.savia.test/v1/auth/apple", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        identity_token: `mock-siwa-email:${appleSub}:${appleSub}@privaterelay.appleid.com`,
        authorization_code: options?.withAuthCode === false ? undefined : `code_${appleSub}`,
        device_name: "iPhone 18 Pro",
        preferred_language: options?.preferredLanguage ?? "en",
        measurement_unit: options?.measurementUnit ?? "metric",
        timezone: options?.timezone ?? "UTC",
      }),
    }),
    testEnv,
  );

  if (!res.ok) {
    throw new Error(`signInTestUser failed with HTTP ${res.status}: ${await res.text()}`);
  }

  const json = (await res.json()) as {
    access_token: string;
    refresh_token: string;
    device_id: string;
    user: { id: string };
  };

  return {
    accessToken: json.access_token,
    refreshToken: json.refresh_token,
    deviceId: json.device_id,
    userId: json.user.id,
    appleSub,
  };
}

export async function seedRoomAndPlant(
  db: D1Database,
  userId: string,
  options?: {
    roomName?: string;
    plantNickname?: string;
    nowMs?: number;
  },
): Promise<{ roomId: string; plantId: string }> {
  const nowMs = options?.nowMs ?? Date.now();
  const roomId = generateId("rm");
  const plantId = generateId("plt");

  const careProfile = {
    canopy_size: "large",
    plant_height_cm: 120,
    pot_diameter_cm: 22,
    pot_material: "terracotta",
    has_drainage_hole: true,
    soil_mix: "chunky aroid bark-perlite",
    growth_stage: "mature",
    light_exposure: "bright_indirect",
    microclimate_notes: "Near east window, mild winter heating",
    water_volume_ml: 480,
    base_check_interval_days: 9,
    active_recovery_plan: null,
  };

  await db.batch([
    db
      .prepare(
        `INSERT INTO rooms (
          id, user_id, name, light_notes, placement_photo_id,
          agent_notes_json, created_at, updated_at, deleted_at
        ) VALUES (?, ?, ?, ?, NULL, '{"light":"Bright indirect"}', ?, ?, NULL)`,
      )
      .bind(
        roomId,
        userId,
        options?.roomName ?? "Living Room",
        "Bright east-facing window",
        nowMs,
        nowMs,
      ),
    db
      .prepare(
        `INSERT INTO plants (
          id, user_id, room_id, nickname, species_common, species_scientific,
          pot_type, pot_size_cm, soil_type, care_profile_json, health_status,
          primary_photo_id, last_watered_at, next_check_at, paused_until,
          created_at, updated_at, deleted_at
        ) VALUES (?, ?, ?, ?, 'Swiss Cheese Plant', 'Monstera deliciosa',
          'terracotta', 22, 'chunky aroid bark-perlite', ?, 'healthy',
          NULL, NULL, NULL, NULL, ?, ?, NULL)`,
      )
      .bind(
        plantId,
        userId,
        roomId,
        options?.plantNickname ?? "Window Monstera",
        JSON.stringify(careProfile),
        nowMs,
        nowMs,
      ),
  ]);

  return { roomId, plantId };
}
