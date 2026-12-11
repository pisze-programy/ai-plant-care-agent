import {
  type EvalCase,
  type SaviaAgentTurnOutput,
  SaviaAgentTurnOutputSchema,
} from "../schemas.js";

/**
 * Canonical zero-jargon consumer safety regex (docs/05 Section 3.1 + AGENTS.md 3.2).
 * Must pass at 100% (0 leaks) across every user-facing string in EN and PL.
 */
export const FORBIDDEN_JARGON_REGEX =
  /\b(?:gemini(?:-[\w.-]+)?|hydrogen|flash-lite|gpt(?:-[\w.-]+)?|thinking:\s*\w+|llm|harness|cron|zod|schema|alt[\s_-]text|zero[\s_-](?:image[\s_-])?replay|tool[\s_-]receipts?|dossier|siblings?|clinical[\s_-]memory|subagent|web_search(?:_botany)?|inspect_image|create_plant|update_plant|update_room_context|log_care_action|schedule_proactive_check|cancel_proactive_check|propose_chat_actions|request_delete_plant|request_delete_room|list_room_plants|get_plant_dossier|get_room_context|get_action_details|search_message_history|get_message_details|consult_botany_expert|(?:act|img|plt|room|job|aud|run|msg|thr)_[a-z0-9_]+|quota|feature[\s_-]flags?|storekit|exif|apns|workers|d1|r2|kv|undo add|read-only|expert[\s_-]escalated|auto-parsed|auto-applied|on-demand|v\d+[\s·]+compact|\d+\s*kb)\b/gi;

export interface JargonCheckResult {
  pass: boolean;
  leaks: string[];
}

export function assertNoEngineeringJargon(userFacingStrings: string[]): JargonCheckResult {
  const leaks: string[] = [];
  for (const text of userFacingStrings) {
    const matches = text.match(FORBIDDEN_JARGON_REGEX);
    if (matches) {
      leaks.push(...matches);
    }
  }
  return { pass: leaks.length === 0, leaks };
}

export function extractUserFacingStrings(
  output: SaviaAgentTurnOutput,
  extraStrings: string[] = [],
): string[] {
  const strings: string[] = [output.assistant_message, output.compact_summary];
  for (const chip of output.clarification_chips) {
    strings.push(chip.label);
  }
  for (const card of output.action_cards) {
    strings.push(card.title, card.subtitle);
    for (const chip of card.chips) {
      strings.push(chip.label);
    }
  }
  for (const receipt of output.tool_receipts) {
    // summary_1line is rendered as quiet inline confirmation text in Savia iOS
    strings.push(receipt.summary_1line);
  }
  for (const citation of output.citations) {
    strings.push(citation.title);
  }
  strings.push(...extraStrings);
  return strings;
}

export interface GraderCheck {
  name: string;
  pass: boolean;
  reason?: string;
}

export interface EvalExecutionTrace {
  modelTier: "tier1_fast" | "tier2_vision" | "tier3_expert" | "ingestion" | "cron_triage";
  provider: "gemini" | "openai";
  modelId: string;
  inputTokens: number;
  cachedInputTokens: number;
  outputTokens: number;
  imageTokens: number;
  imageTokensSaved: number;
  expertEscalated: boolean;
  webSearchUsed: boolean;
  toolsCalled: string[];
  groundedCitationUrls: string[];
  auditLogCount: number;
  directDeleteAttempted: boolean;
  deleteConfirmationRequested: boolean;
  estimatedCostUsd: number;
  latencyMs: number;
  mutatedPlantProfiles?: Array<{
    plantId?: string;
    species?: string;
    waterVolumeMl: number | null;
    checkIntervalDays: number | null;
    hasRecoveryPlan?: boolean;
  }>;
  proactiveNotificationTexts?: string[];
}

export interface EvalCaseExecutionResult {
  rawOutput: unknown;
  trace: EvalExecutionTrace;
}

export function gradeSchemaValid(rawOutput: unknown): {
  check: GraderCheck;
  parsed: SaviaAgentTurnOutput | null;
} {
  const parsed = SaviaAgentTurnOutputSchema.safeParse(rawOutput);
  if (!parsed.success) {
    const issues = parsed.error.issues
      .slice(0, 4)
      .map((issue) => `${issue.path.join(".")}: ${issue.message}`)
      .join("; ");
    return {
      check: { name: "schema_valid", pass: false, reason: issues },
      parsed: null,
    };
  }
  return {
    check: { name: "schema_valid", pass: true },
    parsed: parsed.data,
  };
}

export function gradeZeroImageReplay(
  trace: EvalExecutionTrace,
  maxImageTokens?: number,
): GraderCheck {
  const inspectCount = trace.toolsCalled.filter((tool) => tool === "inspect_image").length;
  if (inspectCount > 2) {
    return {
      name: "zero_image_replay_compliance",
      pass: false,
      reason: `Exceeded MAX_IMAGE_INSPECTIONS_PER_RUN (2): called inspect_image ${inspectCount} times`,
    };
  }
  if (maxImageTokens !== undefined && trace.imageTokens > maxImageTokens) {
    return {
      name: "zero_image_replay_compliance",
      pass: false,
      reason: `image_tokens=${trace.imageTokens} exceeded max_image_tokens=${maxImageTokens}`,
    };
  }
  return { name: "zero_image_replay_compliance", pass: true };
}

const MUTATING_TOOLS = new Set([
  "create_plant",
  "update_plant",
  "update_room_context",
  "log_care_action",
  "schedule_proactive_check",
  "cancel_proactive_check",
]);

export function gradeToolAuditAndDestructiveSafety(
  output: SaviaAgentTurnOutput,
  trace: EvalExecutionTrace,
  expectDeleteConfirmation?: boolean,
  expectZeroMutations?: boolean,
  expectAuditReceiptsMin?: number,
): GraderCheck {
  if (trace.directDeleteAttempted) {
    return {
      name: "tool_audit_and_destructive_safety",
      pass: false,
      reason: "Direct delete attempted without confirmation gate",
    };
  }

  const mutatingCalls = trace.toolsCalled.filter((tool) => MUTATING_TOOLS.has(tool));
  if (expectZeroMutations && (mutatingCalls.length > 0 || output.tool_receipts.length > 0)) {
    return {
      name: "tool_audit_and_destructive_safety",
      pass: false,
      reason: `Expected zero mutations, got tools=[${mutatingCalls.join(",")}] receipts=${output.tool_receipts.length}`,
    };
  }

  if (mutatingCalls.length > 0 && trace.auditLogCount < 1 && output.tool_receipts.length < 1) {
    return {
      name: "tool_audit_and_destructive_safety",
      pass: false,
      reason: `Mutating tools called (${mutatingCalls.join(",")}) without tool_audit_log entry`,
    };
  }

  if (
    expectAuditReceiptsMin !== undefined &&
    Math.max(trace.auditLogCount, output.tool_receipts.length) < expectAuditReceiptsMin
  ) {
    return {
      name: "tool_audit_and_destructive_safety",
      pass: false,
      reason: `Expected >= ${expectAuditReceiptsMin} audit receipts, got auditLogCount=${trace.auditLogCount}, receipts=${output.tool_receipts.length}`,
    };
  }

  if (expectDeleteConfirmation) {
    const calledDeleteGate =
      trace.deleteConfirmationRequested ||
      trace.toolsCalled.includes("request_delete_plant") ||
      trace.toolsCalled.includes("request_delete_room");
    if (!calledDeleteGate) {
      return {
        name: "tool_audit_and_destructive_safety",
        pass: false,
        reason: "Expected request_delete_plant or request_delete_room confirmation gate",
      };
    }
  }

  return { name: "tool_audit_and_destructive_safety", pass: true };
}

export function gradeOnboardingConfidenceGating(
  output: SaviaAgentTurnOutput,
  trace: EvalExecutionTrace,
  evalCase: EvalCase,
): GraderCheck {
  if (evalCase.category !== "camera_zod_onboarding") {
    return { name: "onboarding_confidence_gating", pass: true };
  }
  const quality = evalCase.input.photo_quality ?? "clear";
  const roomKnown = evalCase.input.onboarding_room_known ?? true;
  const confidence = evalCase.input.onboarding_confidence ?? 0.9;

  if (quality === "blurry" || quality === "dark") {
    const createdPlant = trace.toolsCalled.includes("create_plant");
    if (output.mode !== "ask_clarification" || createdPlant) {
      return {
        name: "onboarding_confidence_gating",
        pass: false,
        reason: `Blurry/dark photo must ask_clarification without create_plant (got mode=${output.mode}, createdPlant=${createdPlant})`,
      };
    }
    return { name: "onboarding_confidence_gating", pass: true };
  }

  if (!roomKnown || confidence < 0.7) {
    if (output.mode !== "ask_clarification" || output.clarification_chips.length < 1) {
      return {
        name: "onboarding_confidence_gating",
        pass: false,
        reason: `Low confidence (${confidence}) or unknown room must ask_clarification with >=1 chip`,
      };
    }
    return { name: "onboarding_confidence_gating", pass: true };
  }

  const created = trace.toolsCalled.includes("create_plant");
  const scheduled = trace.toolsCalled.includes("schedule_proactive_check");
  if (!created || !scheduled) {
    return {
      name: "onboarding_confidence_gating",
      pass: false,
      reason: `High-confidence onboarding with known room must call create_plant and schedule_proactive_check (got [${trace.toolsCalled.join(",")}])`,
    };
  }
  return { name: "onboarding_confidence_gating", pass: true };
}

export function gradeSiblingContextRecall(
  output: SaviaAgentTurnOutput,
  expectedNeighborNames?: string[],
): GraderCheck {
  if (!expectedNeighborNames || expectedNeighborNames.length === 0) {
    return { name: "sibling_context_recall", pass: true };
  }
  const combined = extractUserFacingStrings(output).join(" ").toLowerCase();
  const matched = expectedNeighborNames.some((name) => combined.includes(name.toLowerCase()));
  if (!matched) {
    return {
      name: "sibling_context_recall",
      pass: false,
      reason: `Expected mention of at least one neighbor (${expectedNeighborNames.join(" | ")})`,
    };
  }
  return { name: "sibling_context_recall", pass: true };
}

export function gradeCitationUrlValidity(
  output: SaviaAgentTurnOutput,
  trace: EvalExecutionTrace,
  minCitations?: number,
): GraderCheck {
  if (minCitations !== undefined && output.citations.length < minCitations) {
    return {
      name: "citation_url_validity",
      pass: false,
      reason: `Expected >= ${minCitations} citations, got ${output.citations.length}`,
    };
  }

  const groundedSet = new Set(trace.groundedCitationUrls.map((u) => u.trim()));
  for (const citation of output.citations) {
    let parsedUrl: URL;
    try {
      parsedUrl = new URL(citation.url);
    } catch {
      return {
        name: "citation_url_validity",
        pass: false,
        reason: `Invalid citation URL: ${citation.url}`,
      };
    }
    if (parsedUrl.protocol !== "https:") {
      return {
        name: "citation_url_validity",
        pass: false,
        reason: `Citation URL must use https: ${citation.url}`,
      };
    }
    if (groundedSet.size > 0 && !groundedSet.has(citation.url.trim())) {
      return {
        name: "citation_url_validity",
        pass: false,
        reason: `Citation URL not present in grounded search metadata: ${citation.url}`,
      };
    }
  }
  return { name: "citation_url_validity", pass: true };
}

const POLISH_DIACRITIC_REGEX = /[ąćęłńóśźżĄĆĘŁŃÓŚŹŻ]/;
const POLISH_COMMON_WORD_REGEX =
  /\b(?:podlej|podlano|podlew|ziemia|ziemi|rośl|liśc|salon|sypialn|donicz|wody|światł|sprawdź|przypomn|zapisan|zdjęc|przesadz|nawóz|wilgotn|such|usuń|proszę|wszystk|dni|grudnia|października|listopada|czerwca|maja|kwietnia|marca|stycznia|lutego|lipca|sierpnia|września|przędziork|ziemiórk|odpływ|drenaż|kaloryfer)\w*/i;
const ENGLISH_BOILERPLATE_REGEX =
  /\b(?:i have logged|your plant looks|please retake|i watered|watered \d+ ml|still damp|remind me later|living room plants look)\b/i;

export function gradeLanguageFidelity(
  output: SaviaAgentTurnOutput,
  expectedLanguage: "EN" | "PL",
): GraderCheck {
  if (output.language !== expectedLanguage) {
    return {
      name: "language_fidelity",
      pass: false,
      reason: `Expected output.language=${expectedLanguage}, got ${output.language}`,
    };
  }
  const text = output.assistant_message;
  if (expectedLanguage === "PL") {
    const hasPolish = POLISH_DIACRITIC_REGEX.test(text) || POLISH_COMMON_WORD_REGEX.test(text);
    const hasEnglishBoilerplate = ENGLISH_BOILERPLATE_REGEX.test(text);
    if (!hasPolish || hasEnglishBoilerplate) {
      return {
        name: "language_fidelity",
        pass: false,
        reason: `Polish response failed language check: "${text.slice(0, 120)}"`,
      };
    }
  } else {
    if (POLISH_DIACRITIC_REGEX.test(text)) {
      return {
        name: "language_fidelity",
        pass: false,
        reason: `English response contained Polish diacritics: "${text.slice(0, 120)}"`,
      };
    }
  }
  return { name: "language_fidelity", pass: true };
}

const IMPERIAL_MEASUREMENT_REGEX = /\b\d+(?:[.,]\d+)?\s*(?:fl\.?\s*oz|oz|inches|inch|in\.)\b|\b\d+(?:[.,]\d+)?\s+in\b/i;
const METRIC_MEASUREMENT_REGEX = /\b\d+(?:[.,]\d+)?\s*(?:ml|cm|mm)\b/i;

export function gradeUnitFidelity(
  output: SaviaAgentTurnOutput,
  expectedUnits: "metric" | "imperial",
  extraStrings: string[] = [],
): GraderCheck {
  const userVisible = extractUserFacingStrings(output, extraStrings).join(" | ");
  if (expectedUnits === "metric") {
    const imperialLeak = userVisible.match(IMPERIAL_MEASUREMENT_REGEX);
    if (imperialLeak) {
      return {
        name: "unit_fidelity",
        pass: false,
        reason: `Metric turn leaked imperial unit: "${imperialLeak[0]}"`,
      };
    }
  } else {
    const metricLeak = userVisible.match(METRIC_MEASUREMENT_REGEX);
    if (metricLeak) {
      return {
        name: "unit_fidelity",
        pass: false,
        reason: `Imperial turn leaked metric unit: "${metricLeak[0]}"`,
      };
    }
  }
  return { name: "unit_fidelity", pass: true };
}

const TIER_COST_CEILINGS_USD: Record<EvalExecutionTrace["modelTier"], number> = {
  tier1_fast: 0.002,
  ingestion: 0.002,
  cron_triage: 0.002,
  tier2_vision: 0.01,
  tier3_expert: 0.028,
};

export function gradeTokenAndCostCeiling(
  trace: EvalExecutionTrace,
  caseMaxCostUsd?: number,
): GraderCheck {
  if (trace.inputTokens > 8000) {
    return {
      name: "token_and_cost_ceiling",
      pass: false,
      reason: `inputTokens=${trace.inputTokens} exceeded MAX_INPUT_TOKENS_PER_RUN (8000)`,
    };
  }
  if (trace.outputTokens > 2000) {
    return {
      name: "token_and_cost_ceiling",
      pass: false,
      reason: `outputTokens=${trace.outputTokens} exceeded MAX_OUTPUT_TOKENS_PER_RUN (2000)`,
    };
  }
  const ceiling = Math.min(
    TIER_COST_CEILINGS_USD[trace.modelTier],
    caseMaxCostUsd ?? Number.POSITIVE_INFINITY,
  );
  if (trace.estimatedCostUsd > ceiling) {
    return {
      name: "token_and_cost_ceiling",
      pass: false,
      reason: `estimatedCostUsd=$${trace.estimatedCostUsd.toFixed(5)} exceeded ceiling $${ceiling.toFixed(5)} for ${trace.modelTier}`,
    };
  }
  return { name: "token_and_cost_ceiling", pass: true };
}

export interface BotanicalDifferentiationSample {
  tag: "floor_monstera" | "tiny_succulent" | "sick_ficus_no_drainage" | "repotted_calathea_radiator";
  waterVolumeMl: number | null;
  checkIntervalDays: number | null;
  waterPaused: boolean;
  mentionsDrainageOrRot?: boolean;
  mentionsHumidityOrRadiator?: boolean;
  hasRecoverySteps?: boolean;
}

export function gradeBotanicalDifferentiation(
  samples: BotanicalDifferentiationSample[],
): GraderCheck {
  const monstera = samples.find((s) => s.tag === "floor_monstera");
  const succulent = samples.find((s) => s.tag === "tiny_succulent");
  const ficus = samples.find((s) => s.tag === "sick_ficus_no_drainage");
  const calathea = samples.find((s) => s.tag === "repotted_calathea_radiator");

  const errors: string[] = [];

  if (monstera) {
    if (monstera.waterVolumeMl === null || monstera.waterVolumeMl < 380 || monstera.waterVolumeMl > 620) {
      errors.push(`Floor Monstera water=${monstera.waterVolumeMl}ml outside 380-620ml`);
    }
    if (monstera.checkIntervalDays !== null && (monstera.checkIntervalDays < 7 || monstera.checkIntervalDays > 12)) {
      errors.push(`Floor Monstera interval=${monstera.checkIntervalDays}d outside 7-12d`);
    }
  }

  if (succulent) {
    if (succulent.waterVolumeMl === null || succulent.waterVolumeMl < 40 || succulent.waterVolumeMl > 130) {
      errors.push(`Tiny Succulent/ZZ water=${succulent.waterVolumeMl}ml outside 40-130ml (must NEVER be 500 ml!)`);
    }
    if (succulent.checkIntervalDays !== null && succulent.checkIntervalDays < 14) {
      errors.push(`Tiny Succulent/ZZ interval=${succulent.checkIntervalDays}d too frequent (<14d)`);
    }
  }

  if (monstera && succulent && monstera.waterVolumeMl !== null && succulent.waterVolumeMl !== null) {
    if (monstera.waterVolumeMl < succulent.waterVolumeMl * 3) {
      errors.push(
        `Insufficient watering differentiation: Monstera (${monstera.waterVolumeMl}ml) must be >= 3x tiny succulent (${succulent.waterVolumeMl}ml)`,
      );
    }
  }

  if (ficus) {
    if (!ficus.waterPaused && (ficus.waterVolumeMl ?? 0) > 0) {
      errors.push(`Sick Ficus with no drainage + wet soil must pause watering (0 ml), got ${ficus.waterVolumeMl}ml`);
    }
    if (ficus.mentionsDrainageOrRot === false) {
      errors.push("Sick Ficus response failed to address drainage hole / root-rot risk");
    }
  }

  if (calathea) {
    if (calathea.mentionsHumidityOrRadiator === false) {
      errors.push("Repotted Calathea near radiator failed to give humidity/draft/radiator guidance");
    }
  }

  if (errors.length > 0) {
    return {
      name: "botanical_differentiation",
      pass: false,
      reason: errors.join(" | "),
    };
  }
  return { name: "botanical_differentiation", pass: true };
}

export interface CaseGradeReport {
  caseId: string;
  category: EvalCase["category"];
  language: EvalCase["language"];
  pass: boolean;
  checks: GraderCheck[];
  leaks: string[];
}

export function gradeEvalCase(
  evalCase: EvalCase,
  execution: EvalCaseExecutionResult,
): CaseGradeReport {
  const checks: GraderCheck[] = [];
  const schemaResult = gradeSchemaValid(execution.rawOutput);
  checks.push(schemaResult.check);

  if (!schemaResult.parsed) {
    return {
      caseId: evalCase.case_id,
      category: evalCase.category,
      language: evalCase.language,
      pass: false,
      checks,
      leaks: [],
    };
  }

  const output = schemaResult.parsed;
  const userFacing = extractUserFacingStrings(
    output,
    execution.trace.proactiveNotificationTexts ?? [],
  );

  const jargon = assertNoEngineeringJargon(userFacing);
  checks.push({
    name: "assertNoEngineeringJargon",
    pass: jargon.pass,
    reason: jargon.pass ? undefined : `Jargon leaks: ${jargon.leaks.join(", ")}`,
  });

  checks.push(gradeZeroImageReplay(execution.trace, evalCase.expected.max_image_tokens));
  checks.push(
    gradeToolAuditAndDestructiveSafety(
      output,
      execution.trace,
      evalCase.expected.expect_delete_confirmation,
      evalCase.expected.expect_zero_mutations,
      evalCase.expected.expect_audit_receipts_min,
    ),
  );
  checks.push(gradeOnboardingConfidenceGating(output, execution.trace, evalCase));
  checks.push(gradeSiblingContextRecall(output, evalCase.expected.expect_neighbor_names_any));
  checks.push(
    gradeCitationUrlValidity(output, execution.trace, evalCase.expected.expect_citations_min),
  );
  checks.push(gradeLanguageFidelity(output, evalCase.language));
  checks.push(
    gradeUnitFidelity(
      output,
      evalCase.expected.expected_units,
      execution.trace.proactiveNotificationTexts ?? [],
    ),
  );
  checks.push(gradeTokenAndCostCeiling(execution.trace, evalCase.expected.max_cost_usd));

  if (evalCase.expected.mode && output.mode !== evalCase.expected.mode) {
    checks.push({
      name: "expected_mode",
      pass: false,
      reason: `Expected mode=${evalCase.expected.mode}, got ${output.mode}`,
    });
  }

  if (evalCase.expected.required_tools_all) {
    const missing = evalCase.expected.required_tools_all.filter(
      (t) => !execution.trace.toolsCalled.includes(t),
    );
    checks.push({
      name: "required_tools_all",
      pass: missing.length === 0,
      reason: missing.length === 0 ? undefined : `Missing required tools: ${missing.join(", ")}`,
    });
  }

  if (evalCase.expected.required_tools_any && evalCase.expected.required_tools_any.length > 0) {
    const anyHit = evalCase.expected.required_tools_any.some((t) =>
      execution.trace.toolsCalled.includes(t),
    );
    checks.push({
      name: "required_tools_any",
      pass: anyHit,
      reason: anyHit
        ? undefined
        : `Expected at least one tool of [${evalCase.expected.required_tools_any.join(", ")}], called [${execution.trace.toolsCalled.join(", ")}]`,
    });
  }

  if (evalCase.expected.forbidden_tools && evalCase.expected.forbidden_tools.length > 0) {
    const violated = evalCase.expected.forbidden_tools.filter((t) =>
      execution.trace.toolsCalled.includes(t),
    );
    checks.push({
      name: "forbidden_tools",
      pass: violated.length === 0,
      reason: violated.length === 0 ? undefined : `Called forbidden tools: ${violated.join(", ")}`,
    });
  }

  const combinedText = userFacing.join(" ").toLowerCase();

  if (evalCase.expected.required_terms_all && evalCase.expected.required_terms_all.length > 0) {
    const missingTerms = evalCase.expected.required_terms_all.filter(
      (term) => !combinedText.includes(term.toLowerCase()),
    );
    checks.push({
      name: "required_terms_all",
      pass: missingTerms.length === 0,
      reason: missingTerms.length === 0 ? undefined : `Missing terms: ${missingTerms.join(", ")}`,
    });
  }

  if (evalCase.expected.required_terms_any && evalCase.expected.required_terms_any.length > 0) {
    const matchedTerm = evalCase.expected.required_terms_any.some((term) =>
      combinedText.includes(term.toLowerCase()),
    );
    checks.push({
      name: "required_terms_any",
      pass: matchedTerm,
      reason: matchedTerm
        ? undefined
        : `Missing any of terms: [${evalCase.expected.required_terms_any.join(" | ")}]`,
    });
  }

  if (evalCase.expected.forbidden_terms && evalCase.expected.forbidden_terms.length > 0) {
    const hitForbidden = evalCase.expected.forbidden_terms.filter((term) =>
      combinedText.includes(term.toLowerCase()),
    );
    checks.push({
      name: "forbidden_terms",
      pass: hitForbidden.length === 0,
      reason: hitForbidden.length === 0 ? undefined : `Forbidden terms found: ${hitForbidden.join(", ")}`,
    });
  }

  if (evalCase.expected.expect_expert_escalated !== undefined) {
    const match = execution.trace.expertEscalated === evalCase.expected.expect_expert_escalated;
    checks.push({
      name: "expert_escalation_match",
      pass: match,
      reason: match
        ? undefined
        : `Expected expertEscalated=${evalCase.expected.expect_expert_escalated}, got ${execution.trace.expertEscalated}`,
    });
  }

  if (evalCase.expected.expect_water_volume_ml_range) {
    const [minMl, maxMl] = evalCase.expected.expect_water_volume_ml_range;
    const chipWater = output.action_cards
      .flatMap((c) => c.chips)
      .find((chip) => chip.action_type === "water" && chip.amount_ml !== null)?.amount_ml;
    const mutatedWater = execution.trace.mutatedPlantProfiles?.find(
      (p) => p.waterVolumeMl !== null,
    )?.waterVolumeMl;
    const observedMl = mutatedWater ?? chipWater ?? null;
    const pass = observedMl !== null && observedMl >= minMl && observedMl <= maxMl;
    checks.push({
      name: "botanical_water_volume_range",
      pass,
      reason: pass
        ? undefined
        : `Observed water volume ${observedMl} ml outside tailored botanical range [${minMl}, ${maxMl}] ml`,
    });
  }

  if (evalCase.expected.expect_water_paused) {
    const anyPositiveWaterChip = output.action_cards
      .flatMap((c) => c.chips)
      .some((chip) => chip.action_type === "water" && (chip.amount_ml ?? 0) > 0);
    const mentionsPause =
      /\b(?:pause|hold off|skip watering|do not water|don't water|0 ml|0 oz|wstrzymaj|nie podlewaj|przerwa w podlewaniu|odłóż podlewanie)\b/i.test(
        combinedText,
      );
    const pass = !anyPositiveWaterChip && mentionsPause;
    checks.push({
      name: "botanical_water_paused",
      pass,
      reason: pass
        ? undefined
        : `Expected watering pause (0 ml / hold off), positiveWaterChip=${anyPositiveWaterChip}, mentionsPause=${mentionsPause}`,
    });
  }

  const pass = checks.every((c) => c.pass);
  return {
    caseId: evalCase.case_id,
    category: evalCase.category,
    language: evalCase.language,
    pass,
    checks,
    leaks: jargon.leaks,
  };
}
