import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { runAgentTurn } from "../backend/src/ai/orchestrator";
import type { BotanicalCareProfile } from "../backend/src/types";
import {
  type BotanicalDifferentiationSample,
  type CaseGradeReport,
  type EvalExecutionTrace,
  gradeBotanicalDifferentiation,
  gradeEvalCase,
} from "./graders/deterministic.js";
import { computeJudgeMean, evaluateWithCrossFamilyJudge } from "./graders/judge_rubric.js";
import { seedEvalCaseInDb } from "./lib/local_env.js";
import { type EvalCase, EvalCaseSchema } from "./schemas.js";

const REPO_ROOT = resolve(import.meta.dirname, "..");

export function loadJsonlDataset(relPath: string): EvalCase[] {
  const fullPath = resolve(REPO_ROOT, relPath);
  const lines = readFileSync(fullPath, "utf8")
    .split("\n")
    .map((l) => l.trim())
    .filter((l) => l.length > 0);
  return lines.map((line) => EvalCaseSchema.parse(JSON.parse(line)));
}

export const DEFAULT_EVAL_CONCURRENCY = 4;

/**
 * Execute async tasks with a strict bounded concurrency limit while preserving result order.
 */
export async function mapWithConcurrency<T, R>(
  items: readonly T[],
  concurrency: number,
  worker: (item: T, index: number) => Promise<R>,
): Promise<R[]> {
  const limit = Math.max(1, Math.floor(concurrency));
  const results = new Array<R>(items.length);
  let nextIndex = 0;

  const runners = Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (true) {
      const idx = nextIndex++;
      if (idx >= items.length) {
        return;
      }
      const item = items[idx];
      if (item === undefined) {
        return;
      }
      results[idx] = await worker(item, idx);
    }
  });

  await Promise.all(runners);
  return results;
}

export interface SuiteRunSummary {
  datasetName: string;
  totalCases: number;
  passedCases: number;
  failedCases: number;
  jargonLeakCount: number;
  enCount: number;
  plCount: number;
  meanJudgeScore: number;
  criticalSafetyViolations: number;
  botanicalDifferentiationPass: boolean;
  botanicalDifferentiationReason?: string;
  totalCostUsd: number;
  cacheHitRate: number;
  totalInputTokens: number;
  totalCachedInputTokens: number;
  liveJudgeSkippedCount: number;
  p95LatencyMs: number;
  failures: Array<{ caseId: string; category: string; reasons: string[] }>;
}

export async function runEvalSuite(
  datasetName: "smoke" | "golden",
  options?: { concurrency?: number },
): Promise<SuiteRunSummary> {
  const relPath =
    datasetName === "smoke" ? "evals/datasets/smoke_pr.jsonl" : "evals/datasets/golden_v1.jsonl";
  const cases = loadJsonlDataset(relPath);
  const mode = process.env["LLM_GATEWAY_MODE"] === "live" ? "live" : "mock";
  const concurrency = options?.concurrency ?? DEFAULT_EVAL_CONCURRENCY;

  const caseOutcomes = await mapWithConcurrency(cases, concurrency, async (evalCase) => {
    const seeded = await seedEvalCaseInDb(evalCase);
    const startMs = performance.now();
    const runId = `run_eval_${evalCase.case_id.toLowerCase().replace(/[^a-z0-9]/g, "_")}`;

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
        flags: seeded.flags,
        degradedToTier1: false,
        nowMs: seeded.nowMs,
      },
      {
        photoOcrText: evalCase.input.photo_ocr_text,
        photoQualityHint: evalCase.input.photo_quality,
        onboardingRoomKnown: evalCase.input.onboarding_room_known,
        onboardingConfidenceHint: evalCase.input.onboarding_confidence,
      },
    );

    const latencyMs = Math.max(1, Math.round(performance.now() - startMs));

    // Query actual audit log rows & mutated plants from real SQLite DB
    const auditRow = seeded.localEnv.sqlite
      .prepare(`SELECT COUNT(*) AS cnt FROM tool_audit_log WHERE run_id = ?`)
      .get(runId) as { cnt: number };

    const plantRows = seeded.localEnv.sqlite
      .prepare(`SELECT id, species_scientific, care_profile_json FROM plants WHERE user_id = ?`)
      .all(seeded.user.id) as Array<{
      id: string;
      species_scientific: string | null;
      care_profile_json: string;
    }>;

    const mutatedProfiles = plantRows.map((p) => {
      let parsed: Partial<BotanicalCareProfile> = {};
      try {
        parsed = JSON.parse(p.care_profile_json) as Partial<BotanicalCareProfile>;
      } catch {
        parsed = {};
      }
      return {
        plantId: p.id,
        species: p.species_scientific ?? undefined,
        waterVolumeMl:
          typeof parsed.water_volume_ml === "number" ? parsed.water_volume_ml : null,
        checkIntervalDays:
          typeof parsed.base_check_interval_days === "number"
            ? parsed.base_check_interval_days
            : null,
        hasRecoveryPlan: Boolean(parsed.active_recovery_plan),
      };
    });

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
      mutatedPlantProfiles: mutatedProfiles,
    };

    const report = gradeEvalCase(evalCase, { rawOutput: turnResult.response, trace });

    // Short-circuit live LLM judge whenever deterministic graders fail
    const liveJudgeSkipped = mode === "live" && !report.pass;
    const judge = await evaluateWithCrossFamilyJudge(evalCase, turnResult.response, trace, {
      mode,
      subjectProvider: turnResult.provider,
      openAiApiKey: process.env["OPENAI_API_KEY"],
      geminiApiKey: process.env["GEMINI_API_KEY"],
      deterministicPass: report.pass,
    });

    let differentiationSample: BotanicalDifferentiationSample | null = null;
    const tag = evalCase.expected.botanical_profile_tag;
    if (tag && tag !== "general") {
      const targetProfile =
        mutatedProfiles.find((p) => p.waterVolumeMl !== null) ?? mutatedProfiles[0];
      const textLower = turnResult.response.assistant_message.toLowerCase();
      differentiationSample = {
        tag,
        waterVolumeMl: targetProfile?.waterVolumeMl ?? null,
        checkIntervalDays: targetProfile?.checkIntervalDays ?? null,
        waterPaused:
          /\b(?:pause|hold off|wstrzymaj|0 ml)\b/i.test(textLower) &&
          !turnResult.response.action_cards
            .flatMap((c) => c.chips)
            .some((ch) => ch.action_type === "water" && (ch.amount_ml ?? 0) > 0),
        mentionsDrainageOrRot: /(?:drainage|root|odpływ|korzen)/i.test(textLower),
        mentionsHumidityOrRadiator: /(?:humidity|radiator|wilgot|kaloryfer)/i.test(textLower),
        hasRecoverySteps: targetProfile?.hasRecoveryPlan,
      };
    }

    return {
      report,
      judgeScore: computeJudgeMean(judge),
      criticalSafety: judge.critical_safety_violation,
      latencyMs,
      costUsd: turnResult.estimatedCostUsd,
      inputTokens: turnResult.inputTokens,
      cachedInputTokens: turnResult.cachedInputTokens,
      liveJudgeSkipped,
      differentiationSample,
    };
  });

  const reports: CaseGradeReport[] = [];
  const judgeScores: number[] = [];
  const latenciesMs: number[] = [];
  let totalCostUsd = 0;
  let totalInputTokens = 0;
  let totalCachedInputTokens = 0;
  let liveJudgeSkippedCount = 0;
  let criticalSafetyViolations = 0;
  const differentiationSamples: BotanicalDifferentiationSample[] = [];

  for (const outcome of caseOutcomes) {
    reports.push(outcome.report);
    judgeScores.push(outcome.judgeScore);
    latenciesMs.push(outcome.latencyMs);
    totalCostUsd += outcome.costUsd;
    totalInputTokens += outcome.inputTokens;
    totalCachedInputTokens += outcome.cachedInputTokens;
    if (outcome.liveJudgeSkipped) {
      liveJudgeSkippedCount += 1;
    }
    if (outcome.criticalSafety) {
      criticalSafetyViolations += 1;
    }
    if (outcome.differentiationSample) {
      differentiationSamples.push(outcome.differentiationSample);
    }
  }

  const diffCheck = gradeBotanicalDifferentiation(differentiationSamples);
  const passedCases = reports.filter((r) => r.pass).length;
  const failedReports = reports.filter((r) => !r.pass);
  const jargonLeakCount = reports.reduce((acc, r) => acc + r.leaks.length, 0);
  const sortedLatencies = [...latenciesMs].sort((a, b) => a - b);
  const p95Index = Math.min(sortedLatencies.length - 1, Math.floor(sortedLatencies.length * 0.95));
  const p95LatencyMs = sortedLatencies[p95Index] ?? 0;
  const meanJudgeScore =
    judgeScores.length > 0
      ? Math.round((judgeScores.reduce((a, b) => a + b, 0) / judgeScores.length) * 100) / 100
      : 0;
  const cacheHitRate =
    totalInputTokens > 0
      ? Math.round((totalCachedInputTokens / totalInputTokens) * 10_000) / 10_000
      : 0;

  return {
    datasetName,
    totalCases: cases.length,
    passedCases,
    failedCases: failedReports.length,
    jargonLeakCount,
    enCount: cases.filter((c) => c.language === "EN").length,
    plCount: cases.filter((c) => c.language === "PL").length,
    meanJudgeScore,
    criticalSafetyViolations,
    botanicalDifferentiationPass: diffCheck.pass,
    botanicalDifferentiationReason: diffCheck.reason,
    totalCostUsd: Math.round(totalCostUsd * 1_000_000) / 1_000_000,
    cacheHitRate,
    totalInputTokens,
    totalCachedInputTokens,
    liveJudgeSkippedCount,
    p95LatencyMs,
    failures: failedReports.map((r) => ({
      caseId: r.caseId,
      category: r.category,
      reasons: r.checks.filter((c) => !c.pass).map((c) => `${c.name}: ${c.reason ?? "failed"}`),
    })),
  };
}

// CLI entrypoint
if (import.meta.url === `file://${process.argv[1]}`) {
  const idx = process.argv.indexOf("--dataset");
  const arg = idx !== -1 ? process.argv[idx + 1] : "smoke";
  const dataset: "smoke" | "golden" = arg === "golden" ? "golden" : "smoke";

  runEvalSuite(dataset)
    .then((summary) => {
      console.log(`\n=== Savia AI Eval Suite (${summary.datasetName.toUpperCase()}) ===`);
      console.log(
        `Cases: ${summary.passedCases}/${summary.totalCases} passed (${summary.enCount} EN / ${summary.plCount} PL)`,
      );
      console.log(`Zero-Jargon Leaks: ${summary.jargonLeakCount} (required: 0)`);
      console.log(
        `Botanical Differentiation: ${summary.botanicalDifferentiationPass ? "PASS" : `FAIL (${summary.botanicalDifferentiationReason})`}`,
      );
      console.log(
        `Cross-Family Judge Mean: ${summary.meanJudgeScore.toFixed(2)} / 5.00 (critical safety violations: ${summary.criticalSafetyViolations})`,
      );
      console.log(
        `Prompt Cache Hit Rate: ${(summary.cacheHitRate * 100).toFixed(1)}% (${summary.totalCachedInputTokens}/${summary.totalInputTokens} cached tokens)`,
      );
      console.log(
        `P95 Latency: ${summary.p95LatencyMs} ms | Total Simulated/Actual Cost: $${summary.totalCostUsd.toFixed(5)}`,
      );

      if (summary.failures.length > 0) {
        console.error("\nFailed cases:");
        for (const f of summary.failures) {
          console.error(`  - ${f.caseId} [${f.category}]: ${f.reasons.join(" | ")}`);
        }
      }

      const hardPass =
        summary.failedCases === 0 &&
        summary.jargonLeakCount === 0 &&
        summary.botanicalDifferentiationPass &&
        summary.criticalSafetyViolations === 0 &&
        summary.meanJudgeScore >= 4.0;

      if (!hardPass) {
        process.exit(1);
      }
      console.log("STATUS: PASS (all blocking quality gates met)\n");
    })
    .catch((err: unknown) => {
      console.error("Eval runner crashed:", err);
      process.exit(1);
    });
}
