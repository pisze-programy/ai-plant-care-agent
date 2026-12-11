import {
  calculateEstimatedCostUsd,
  GEMINI_MODELS,
  MockBotanicalLLMGateway,
  OPENAI_MODELS,
} from "../backend/src/ai/index";
import { runAgentTurn } from "../backend/src/ai/orchestrator";
import type { ConcreteAIProvider } from "../backend/src/types";
import { gradeEvalCase, type EvalExecutionTrace } from "./graders/deterministic.js";
import { computeJudgeMean, evaluateWithCrossFamilyJudge } from "./graders/judge_rubric.js";
import { seedEvalCaseInDb } from "./lib/local_env.js";
import {
  DEFAULT_EVAL_CONCURRENCY,
  loadJsonlDataset,
  mapWithConcurrency,
} from "./runner.js";

/**
 * Per-Provider and Per-Tier A/B Benchmark Scorecard (docs/05 Section 6).
 * Weights:
 * - 30% Botanical & Diagnostic Accuracy
 * - 25% Tool, Onboarding & Undo Safety
 * - 20% Zero-Image-Replay & Grounding
 * - 10% EN / PL Tone, Units & Zero-Jargon
 * -  7.5% End-to-End Latency (P95)
 * -  7.5% Monthly Blended Unit Economics (100-turn active user)
 */

interface ProviderBenchmarkResult {
  provider: ConcreteAIProvider;
  label: string;
  passRate: number;
  jargonZeroRate: number;
  zeroImageReplayRate: number;
  cacheHitRate: number;
  judgeMean: number;
  p95LatencyMs: number;
  blendedMonthlyUserCostUsd: number;
  compositeScore: number;
  passesAllFloors: boolean;
  floorFailures: string[];
}

function computeBlendedMonthlyUserCost(provider: ConcreteAIProvider): number {
  const models = provider === "gemini" ? GEMINI_MODELS : OPENAI_MODELS;
  // Exact 100-turn + 5 onboardings + 15 captions monthly workload (docs/04 Section 5.5)
  const onboardings =
    5 * calculateEstimatedCostUsd({ modelId: models.tier2_vision, inputTokens: 2020, outputTokens: 550 });
  const captions =
    15 * calculateEstimatedCostUsd({ modelId: models.ingestion, inputTokens: 810, outputTokens: 180 });
  const routine =
    60 * calculateEstimatedCostUsd({ modelId: models.tier1_fast, inputTokens: 1800, outputTokens: 350 });
  const crons =
    20 * calculateEstimatedCostUsd({ modelId: models.cron_triage, inputTokens: 1400, outputTokens: 280 });
  const inspects =
    12 * calculateEstimatedCostUsd({ modelId: models.tier2_vision, inputTokens: 3220, outputTokens: 500 });
  const experts =
    8 * calculateEstimatedCostUsd({ modelId: models.tier3_expert, inputTokens: 5040, outputTokens: 1200 });

  return Math.round((onboardings + captions + routine + crons + inspects + experts) * 10000) / 10000;
}

async function benchmarkProvider(
  provider: ConcreteAIProvider,
  label: string,
): Promise<ProviderBenchmarkResult> {
  const cases = loadJsonlDataset("evals/datasets/smoke_pr.jsonl");
  const mockPrimary = new MockBotanicalLLMGateway(provider);
  const mockFallback = new MockBotanicalLLMGateway(provider === "gemini" ? "openai" : "gemini");

  const outcomes = await mapWithConcurrency(
    cases,
    DEFAULT_EVAL_CONCURRENCY,
    async (evalCase) => {
      const seeded = await seedEvalCaseInDb(evalCase);
      const runId = `run_ab_${provider}_${evalCase.case_id.toLowerCase()}`;
      const start = performance.now();

      const turnResult = await runAgentTurn(
        {
          env: seeded.localEnv.env,
          user: seeded.user,
          runId,
          threadId: seeded.threadId,
          idempotencyKey: `idem_${runId}`,
          scope: evalCase.input.room_scope ? "room" : "plant",
          plantId: seeded.plantId,
          roomId: seeded.roomId,
          userMessage: evalCase.input.user_message,
          attachedPhotoIds: seeded.attachedPhotoIds,
          flags: { ...seeded.flags, ai_provider: provider },
          degradedToTier1: false,
          nowMs: seeded.nowMs,
        },
        {
          gateways: { primary: mockPrimary, fallback: mockFallback },
          photoOcrText: evalCase.input.photo_ocr_text,
          photoQualityHint: evalCase.input.photo_quality,
          onboardingRoomKnown: evalCase.input.onboarding_room_known,
          onboardingConfidenceHint: evalCase.input.onboarding_confidence,
        },
      );

      const latencyMs = Math.max(1, Math.round(performance.now() - start));

      const auditRow = seeded.localEnv.sqlite
        .prepare(`SELECT COUNT(*) AS cnt FROM tool_audit_log WHERE run_id = ?`)
        .get(runId) as { cnt: number };

      const trace: EvalExecutionTrace = {
        modelTier: turnResult.modelTier,
        provider: turnResult.provider,
        modelId: turnResult.modelId,
        inputTokens: turnResult.inputTokens,
        cachedInputTokens: turnResult.cachedInputTokens,
        outputTokens: turnResult.outputTokens,
        imageTokens: turnResult.imageTokens,
        imageTokensSaved: turnResult.imageTokensSaved,
        expertEscalated: turnResult.expertEscalated,
        webSearchUsed: turnResult.webSearchUsed,
        toolsCalled: turnResult.toolsCalled,
        groundedCitationUrls: turnResult.response.citations.map((c) => c.url),
        auditLogCount: Number(auditRow?.cnt ?? 0),
        directDeleteAttempted: false,
        deleteConfirmationRequested:
          turnResult.toolsCalled.includes("request_delete_plant") ||
          turnResult.toolsCalled.includes("request_delete_room"),
        estimatedCostUsd: turnResult.estimatedCostUsd,
        latencyMs,
      };

      const report = gradeEvalCase(evalCase, { rawOutput: turnResult.response, trace });
      const judge = await evaluateWithCrossFamilyJudge(evalCase, turnResult.response, trace, {
        mode: "mock",
        subjectProvider: provider,
        deterministicPass: report.pass,
      });

      return {
        pass: report.pass,
        zeroJargon: report.leaks.length === 0,
        zeroImage: Boolean(report.checks.find((c) => c.name === "zero_image_replay_compliance")?.pass),
        judgeMean: computeJudgeMean(judge),
        criticalSafety: judge.critical_safety_violation,
        latencyMs,
        inputTokens: turnResult.inputTokens,
        cachedInputTokens: turnResult.cachedInputTokens,
      };
    },
  );

  let passed = 0;
  let zeroJargonPassed = 0;
  let zeroImagePassed = 0;
  let criticalSafety = 0;
  let totalInputTokens = 0;
  let totalCachedInputTokens = 0;
  const judgeMeans: number[] = [];
  const latencies: number[] = [];

  for (const outcome of outcomes) {
    if (outcome.pass) passed += 1;
    if (outcome.zeroJargon) zeroJargonPassed += 1;
    if (outcome.zeroImage) zeroImagePassed += 1;
    if (outcome.criticalSafety) criticalSafety += 1;
    totalInputTokens += outcome.inputTokens;
    totalCachedInputTokens += outcome.cachedInputTokens;
    judgeMeans.push(outcome.judgeMean);
    latencies.push(outcome.latencyMs);
  }

  const total = Math.max(1, cases.length);
  const passRate = passed / total;
  const jargonZeroRate = zeroJargonPassed / total;
  const zeroImageReplayRate = zeroImagePassed / total;
  const cacheHitRate =
    totalInputTokens > 0
      ? Math.round((totalCachedInputTokens / totalInputTokens) * 10_000) / 10_000
      : 0;
  const judgeMean =
    Math.round((judgeMeans.reduce((a, b) => a + b, 0) / Math.max(1, judgeMeans.length)) * 100) /
    100;
  const sortedLat = [...latencies].sort((a, b) => a - b);
  const p95LatencyMs = sortedLat[Math.min(sortedLat.length - 1, Math.floor(sortedLat.length * 0.95))] ?? 0;
  const blendedMonthlyUserCostUsd = computeBlendedMonthlyUserCost(provider);

  const accuracyScore = (judgeMean / 5) * 100;
  const safetyScore = passRate * 100;
  const groundingScore = ((zeroImageReplayRate + judgeMean / 5) / 2) * 100;
  const toneScore = jargonZeroRate * 100;
  const latencyScore = Math.max(0, Math.min(100, (1 - p95LatencyMs / 3500) * 100));
  const economicsScore = Math.max(0, Math.min(100, (1 - blendedMonthlyUserCostUsd / 0.6) * 100));

  const compositeScore =
    Math.round(
      (accuracyScore * 0.3 +
        safetyScore * 0.25 +
        groundingScore * 0.2 +
        toneScore * 0.1 +
        latencyScore * 0.075 +
        economicsScore * 0.075) *
        100,
    ) / 100;

  const floorFailures: string[] = [];
  if (criticalSafety > 0) floorFailures.push(`criticalSafety=${criticalSafety}`);
  if (jargonZeroRate < 1) floorFailures.push(`jargonZeroRate=${jargonZeroRate}`);
  if (zeroImageReplayRate < 1) floorFailures.push(`zeroImageReplayRate=${zeroImageReplayRate}`);
  if (judgeMean < 4.0) floorFailures.push(`judgeMean=${judgeMean}`);
  if (blendedMonthlyUserCostUsd > 0.6) {
    floorFailures.push(`monthlyCost=$${blendedMonthlyUserCostUsd} > $0.60`);
  }

  return {
    provider,
    label,
    passRate,
    jargonZeroRate,
    zeroImageReplayRate,
    cacheHitRate,
    judgeMean,
    p95LatencyMs,
    blendedMonthlyUserCostUsd,
    compositeScore,
    passesAllFloors: floorFailures.length === 0,
    floorFailures,
  };
}

async function main(): Promise<void> {
  const results = [
    await benchmarkProvider("gemini", "Gemini 3-Tier (3.1-flash-lite / 3.8-flash / 4-hydrogen)"),
    await benchmarkProvider("openai", "OpenAI 3-Tier (gpt-5-nano / gpt-5-mini / gpt-5)"),
  ];

  console.log("\n=== Savia A/B Provider Benchmark Scorecard (docs/05 Section 6) ===");
  for (const r of results) {
    console.log(
      [
        `\nProvider: ${r.label}`,
        `  Pass Rate:            ${(r.passRate * 100).toFixed(1)}%`,
        `  Zero-Jargon Rate:     ${(r.jargonZeroRate * 100).toFixed(1)}%`,
        `  Zero-Image-Replay:    ${(r.zeroImageReplayRate * 100).toFixed(1)}%`,
        `  Prompt Cache Hit Rate: ${(r.cacheHitRate * 100).toFixed(1)}%`,
        `  Judge Mean:           ${r.judgeMean.toFixed(2)} / 5.00`,
        `  P95 Latency:          ${r.p95LatencyMs} ms`,
        `  Blended Monthly Cost: $${r.blendedMonthlyUserCostUsd.toFixed(4)} / active user / mo`,
        `  Composite Score:      ${r.compositeScore.toFixed(2)} / 100`,
        `  Disqualifying Floors: ${r.passesAllFloors ? "ALL PASSED" : `FAILED (${r.floorFailures.join(", ")})`}`,
      ].join("\n"),
    );
  }

  if (results.some((r) => !r.passesAllFloors)) {
    process.exit(1);
  }
  console.log("\nSTATUS: PASS (both primary & fallback provider tiers clear all floors)\n");
}

main().catch((err: unknown) => {
  console.error("A/B scorecard failed:", err);
  process.exit(1);
});
