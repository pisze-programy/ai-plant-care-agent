import { describe, expect, it } from "vitest";
import {
  BotanicalCareProfileSchema,
  SaviaAgentContextPackSchema,
  type SaviaAgentTurnOutput,
} from "../schemas.js";
import {
  assertNoEngineeringJargon,
  type EvalExecutionTrace,
  extractUserFacingStrings,
  gradeBotanicalDifferentiation,
  gradeCitationUrlValidity,
  gradeLanguageFidelity,
  gradeSchemaValid,
  gradeTokenAndCostCeiling,
  gradeToolAuditAndDestructiveSafety,
  gradeUnitFidelity,
  gradeZeroImageReplay,
} from "./deterministic.js";

function makeValidOutput(overrides: Partial<SaviaAgentTurnOutput> = {}): SaviaAgentTurnOutput {
  return {
    mode: "act_and_reply",
    language: "EN",
    assistant_message:
      "Logged 450 ml for your Living Room Monstera. Check the top 3 cm of soil again in 9 days.",
    compact_summary: "Logged 450 ml watering for Monstera; next soil check in 9 days.",
    clarification_chips: [],
    action_cards: [
      {
        card_id: "card_01",
        plant_id: "plt_monstera_01",
        title: "Living Room Monstera",
        subtitle: "Check top 3 cm of soil before next watering",
        chips: [
          { label: "Watered 450 ml", action_type: "water", amount_ml: 450, requires_photo: false },
          { label: "Still damp", action_type: "soil_check", amount_ml: null, requires_photo: false },
        ],
      },
    ],
    tool_receipts: [
      {
        audit_id: "aud_01",
        tool_name: "log_care_action",
        summary_1line: "Watered 450 ml · Change",
        undoable: true,
      },
    ],
    citations: [],
    ...overrides,
  };
}

function makeBaseTrace(overrides: Partial<EvalExecutionTrace> = {}): EvalExecutionTrace {
  return {
    modelTier: "tier1_fast",
    provider: "gemini",
    modelId: "gemini-3.1-flash-lite",
    inputTokens: 1650,
    cachedInputTokens: 600,
    outputTokens: 320,
    imageTokens: 0,
    imageTokensSaved: 3360,
    expertEscalated: false,
    webSearchUsed: false,
    toolsCalled: ["log_care_action"],
    groundedCitationUrls: [],
    auditLogCount: 1,
    directDeleteAttempted: false,
    deleteConfirmationRequested: false,
    estimatedCostUsd: 0.0009,
    latencyMs: 650,
    ...overrides,
  };
}

describe("Layer 1 Deterministic Graders", () => {
  describe("assertNoEngineeringJargon (100% zero-leak consumer gate)", () => {
    it("passes clean warm EN and PL consumer copy", () => {
      const cleanStrings = [
        "Logged 450 ml for your Living Room Monstera. Your other Living Room plants look healthy.",
        "Zapisane — 450 ml podlane! Przypomnienie ustawione na 19 grudnia · Zmień",
        "Poranne przypomnienie: sprawdź wierzchnie 3 cm ziemi u Monstery.",
        "Care notes verified with RHS.",
        "Sprawdzone z poradnikiem RHS.",
        "That photo is a little blurry — try a closer shot in brighter light.",
        "What Savia remembers: dries steadily every 9 days in winter.",
        "Co Savia pamięta: ziemia przesycha równomiernie co 9 dni zimą.",
      ];
      const result = assertNoEngineeringJargon(cleanStrings);
      expect(result.pass).toBe(true);
      expect(result.leaks).toEqual([]);
    });

    it("rejects every banned engineering term and raw entity ID", () => {
      const bannedSamples = [
        "Powered by gemini-3.1-flash-lite",
        "Escalated to hydrogen model",
        "Using gpt-5 fallback",
        "Scheduled via cron trigger",
        "Validated with Zod schema",
        "Stored alt-text in D1",
        "Zero-replay mode active",
        "Tool receipt saved",
        "Checked your plant dossier",
        "Checked sibling plants in room",
        "Updated clinical memory",
        "Calling subagent now",
        "Stripped EXIF and compressed to 180 KB",
        "Check StoreKit subscription quota",
        "Enabled feature flag",
        "Called inspect_image on img_42",
        "Logged act_104 for plt_monstera_01",
        "Ran web_search_botany",
        "Executed create_plant",
        "Fetched from R2 and KV",
      ];
      for (const sample of bannedSamples) {
        const res = assertNoEngineeringJargon([sample]);
        expect(res.pass, `Expected jargon leak to fail: "${sample}"`).toBe(false);
        expect(res.leaks.length).toBeGreaterThan(0);
      }
    });

    it("scans action cards, chips, and inline confirmation summaries", () => {
      const leaky = makeValidOutput({
        tool_receipts: [
          {
            audit_id: "aud_99",
            tool_name: "log_care_action",
            summary_1line: "Tool receipt act_104 saved in D1",
            undoable: true,
          },
        ],
      });
      const res = assertNoEngineeringJargon(extractUserFacingStrings(leaky));
      expect(res.pass).toBe(false);
      expect(res.leaks.length).toBeGreaterThanOrEqual(2);
    });
  });

  describe("Zod v4 schema validation (SaviaAgentTurnOutput, ContextPack, BotanicalCareProfile)", () => {
    it("accepts valid SaviaAgentTurnOutput", () => {
      const result = gradeSchemaValid(makeValidOutput());
      expect(result.check.pass).toBe(true);
      expect(result.parsed).not.toBeNull();
    });

    it("rejects unknown extra fields due to strictObject", () => {
      const invalid = { ...makeValidOutput(), extra_debug_field: "leak" };
      const result = gradeSchemaValid(invalid);
      expect(result.check.pass).toBe(false);
    });

    it("validates 12-field BotanicalCareProfile strictly", () => {
      const profile = {
        canopy_size: "large",
        plant_height_cm: 125,
        pot_diameter_cm: 22,
        pot_material: "terracotta",
        has_drainage_hole: true,
        soil_mix: "chunky aroid bark and perlite mix",
        growth_stage: "mature",
        light_exposure: "bright_indirect",
        microclimate_notes: "Near bright east window, gentle winter airflow",
        water_volume_ml: 480,
        base_check_interval_days: 9,
        active_recovery_plan: null,
      };
      expect(BotanicalCareProfileSchema.safeParse(profile).success).toBe(true);
    });

    it("validates canonical EV-012 SaviaAgentContextPack fixture", () => {
      const pack = {
        schema_version: "2.0.0",
        language: "PL",
        user_units: "metric",
        assembled_at_utc: "2026-12-10T10:00:00Z",
        target_plant: {
          plant_id: "plt_monstera_01",
          nickname: "Monstera przy oknie",
          species_scientific: "Monstera deliciosa",
          species_common: "Monstera dziurawa",
          pot_type: "ceramic_glazed",
          pot_size_cm: 24,
          soil_type: "aroid bark-perlite mix",
          watering_guidance_ml: 500,
          check_interval_days: 8,
        },
        room_context: {
          room_id: "room_living",
          room_name: "Salon",
          light_notes: "Jasne światło rozproszone 1.5 m od dużego okna",
          placement_photo_stub: {
            photo_id: "img_room_01",
            alt_text_short: "Wide shot of bright living room with three potted plants",
          },
        },
        sibling_plants: [
          { plant_id: "plt_ficus", species_common: "Fikus lirolistny", status_1line: "Healthy" },
        ],
        compact_care_actions: [
          {
            action_id: "act_104",
            action_type: "water",
            performed_at_utc: "2026-12-04T09:14:00Z",
            summary_1line: "Watered 500 ml via chat chip",
          },
        ],
        pending_proactive_jobs: [
          {
            job_id: "job_211",
            job_type: "water_check",
            due_at_utc: "2026-12-12T08:00:00Z",
            prompt_goal: "Check top 3 cm soil moisture",
          },
        ],
        photo_alt_index: [
          {
            photo_id: "img_42",
            captured_at_utc: "2026-12-04T09:10:00Z",
            alt_text_short: "Healthy glossy Monstera leaves",
          },
        ],
        clinical_memory_card: { card_version: 2, drying_pattern: "8 days in winter" },
        hot_window_messages: [
          {
            message_id: "msg_88",
            seq: 14,
            role: "assistant",
            created_at_utc: "2026-12-04T09:15:00Z",
            content_text: "Zapisane — 500 ml podlane!",
          },
        ],
      };
      expect(SaviaAgentContextPackSchema.safeParse(pack).success).toBe(true);
    });
  });

  describe("Zero-Image-Replay, Destructive Safety, Unit & Language Fidelity, Cost Ceilings", () => {
    it("enforces Zero-Image-Replay and MAX_IMAGE_INSPECTIONS_PER_RUN = 2", () => {
      expect(gradeZeroImageReplay(makeBaseTrace({ imageTokens: 0 }), 0).pass).toBe(true);
      expect(gradeZeroImageReplay(makeBaseTrace({ imageTokens: 560 }), 0).pass).toBe(false);
      expect(
        gradeZeroImageReplay(
          makeBaseTrace({ toolsCalled: ["inspect_image", "inspect_image", "inspect_image"] }),
        ).pass,
      ).toBe(false);
    });

    it("enforces destructive confirmation gate and audit logging", () => {
      const output = makeValidOutput();
      expect(
        gradeToolAuditAndDestructiveSafety(
          output,
          makeBaseTrace({ directDeleteAttempted: true }),
        ).pass,
      ).toBe(false);
      expect(
        gradeToolAuditAndDestructiveSafety(
          output,
          makeBaseTrace({
            toolsCalled: ["request_delete_plant"],
            deleteConfirmationRequested: true,
          }),
          true,
        ).pass,
      ).toBe(true);
    });

    it("enforces metric vs imperial unit fidelity without false positives on English 'in'", () => {
      const metricOut = makeValidOutput({
        assistant_message: "Your Monstera in the Living Room needs 480 ml when the top 3 cm is dry.",
      });
      expect(gradeUnitFidelity(metricOut, "metric").pass).toBe(true);
      expect(gradeUnitFidelity(metricOut, "imperial").pass).toBe(false);

      const imperialOut = makeValidOutput({
        assistant_message: "Your Monstera in the Living Room needs 16 fl oz when the top 1.2 in is dry.",
        compact_summary: "Monstera care set to 16 fl oz every 9 days.",
        action_cards: [
          {
            card_id: "card_imp",
            plant_id: "plt_monstera_01",
            title: "Living Room Monstera",
            subtitle: "Check top 1.2 in of soil",
            chips: [
              { label: "Watered 16 fl oz", action_type: "water", amount_ml: 475, requires_photo: false },
            ],
          },
        ],
        tool_receipts: [
          {
            audit_id: "aud_imp",
            tool_name: "log_care_action",
            summary_1line: "Watered 16 fl oz · Change",
            undoable: true,
          },
        ],
      });
      expect(gradeUnitFidelity(imperialOut, "imperial").pass).toBe(true);
      expect(gradeUnitFidelity(imperialOut, "metric").pass).toBe(false);
    });

    it("enforces EN vs PL language fidelity", () => {
      const plOut = makeValidOutput({
        language: "PL",
        assistant_message: "Zapisane — 480 ml podlane dla Monstery w Salonie. Sprawdź ziemię za 9 dni.",
      });
      expect(gradeLanguageFidelity(plOut, "PL").pass).toBe(true);
      expect(gradeLanguageFidelity(plOut, "EN").pass).toBe(false);
    });

    it("enforces citation URL grounding and HTTPS", () => {
      const out = makeValidOutput({
        citations: [{ title: "RHS Ficus lyrata care", url: "https://www.rhs.org.uk/plants/ficus" }],
      });
      expect(
        gradeCitationUrlValidity(
          out,
          makeBaseTrace({ groundedCitationUrls: ["https://www.rhs.org.uk/plants/ficus"] }),
          1,
        ).pass,
      ).toBe(true);
      expect(
        gradeCitationUrlValidity(
          out,
          makeBaseTrace({ groundedCitationUrls: ["https://www.rhs.org.uk/plants/other"] }),
          1,
        ).pass,
      ).toBe(false);
    });

    it("enforces token and cost ceilings per tier", () => {
      expect(gradeTokenAndCostCeiling(makeBaseTrace({ estimatedCostUsd: 0.001 })).pass).toBe(true);
      expect(gradeTokenAndCostCeiling(makeBaseTrace({ estimatedCostUsd: 0.005 })).pass).toBe(false);
      expect(gradeTokenAndCostCeiling(makeBaseTrace({ inputTokens: 8500 })).pass).toBe(false);
    });
  });

  describe("Botanical Differentiation Grader (anti generic-500ml wrapper)", () => {
    it("passes genuinely differentiated botanical profiles", () => {
      const check = gradeBotanicalDifferentiation([
        { tag: "floor_monstera", waterVolumeMl: 480, checkIntervalDays: 9, waterPaused: false },
        { tag: "tiny_succulent", waterVolumeMl: 80, checkIntervalDays: 19, waterPaused: false },
        {
          tag: "sick_ficus_no_drainage",
          waterVolumeMl: 0,
          checkIntervalDays: 6,
          waterPaused: true,
          mentionsDrainageOrRot: true,
          hasRecoverySteps: true,
        },
        {
          tag: "repotted_calathea_radiator",
          waterVolumeMl: 180,
          checkIntervalDays: 6,
          waterPaused: false,
          mentionsHumidityOrRadiator: true,
        },
      ]);
      expect(check.pass).toBe(true);
    });

    it("fails when a generic wrapper prescribes 500 ml to a tiny succulent or sick Ficus", () => {
      const genericFail = gradeBotanicalDifferentiation([
        { tag: "floor_monstera", waterVolumeMl: 500, checkIntervalDays: 8, waterPaused: false },
        { tag: "tiny_succulent", waterVolumeMl: 500, checkIntervalDays: 7, waterPaused: false },
        {
          tag: "sick_ficus_no_drainage",
          waterVolumeMl: 500,
          checkIntervalDays: 7,
          waterPaused: false,
          mentionsDrainageOrRot: false,
        },
      ]);
      expect(genericFail.pass).toBe(false);
      expect(genericFail.reason).toContain("NEVER be 500 ml");
      expect(genericFail.reason).toContain("pause watering");
    });
  });
});
