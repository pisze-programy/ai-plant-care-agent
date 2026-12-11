import {
  ActionCardSchema,
  BotanicalCareProfileSchema,
  SaviaAgentTurnOutputSchema,
  VisualObservationsSchema,
  type Citation,
} from "../types";
import {
  calculateEstimatedCostUsd,
  estimateTextTokens,
  GEMINI_MODELS,
  LLMGatewayError,
  parseExpertConsultPayload,
  type LLMGateway,
  type LlmExpertConsultRequest,
  type LlmExpertConsultResponse,
  type LlmGatewayRequest,
  type LlmGatewayResponse,
  type LlmMemoryMergeRequest,
  type LlmMemoryMergeResponse,
  type LlmPhotoCaptionRequest,
  type LlmPhotoCaptionResponse,
  type LlmProactiveTriageRequest,
  type LlmProactiveTriageResponse,
  type LlmWebSearchRequest,
  type LlmWebSearchResponse,
  type ToolCallRequest,
  type ToolHistoryTurn,
} from "./gateway";
import {
  buildCompactionMergeSystemPrompt,
  buildExpertConsultSystemPrompt,
  buildPhotoCaptionSystemPrompt,
  buildPhotoRetakeGuidance,
  buildProactiveTriageSystemPrompt,
  buildSplitContextPrompt,
  type PhotoQuality,
} from "./prompts";
import { sanitizeJsonSchemaForGemini } from "./tools";
import {
  normalizeCitationUrlKey,
  parseRetryAfterMs,
  redactBeforeTruncate,
  stripRawUrlsFromSummary,
} from "./utils";

interface GeminiGenerateContentResponse {
  candidates?: Array<{
    content?: {
      parts?: Array<{
        text?: string;
        functionCall?: {
          name?: string;
          args?: Record<string, unknown>;
        };
      }>;
    };
    groundingMetadata?: {
      groundingChunks?: Array<{
        web?: {
          title?: string;
          uri?: string;
        };
      }>;
    };
  }>;
  usageMetadata?: {
    promptTokenCount?: number;
    cachedContentTokenCount?: number;
    candidatesTokenCount?: number;
  };
}

/**
 * Primary Live Adapter (`LiveGeminiGateway`) — Cloudflare Workers compatible (Web Fetch only).
 * Supports Gemini 3.1 Flash-Lite, Gemini 3.8 Flash, Gemini 4-Hydrogen with `thinkingConfig`,
 * and Google Search Grounding (`google_search`).
 */
export class LiveGeminiGateway implements LLMGateway {
  public readonly provider = "gemini" as const;
  public readonly isMock = false;
  private readonly apiKey: string;
  private readonly baseUrl: string;

  constructor(apiKey: string, baseUrl = "https://generativelanguage.googleapis.com/v1beta") {
    if (!apiKey.trim()) {
      throw new Error("LiveGeminiGateway requires a non-empty GEMINI_API_KEY.");
    }
    this.apiKey = apiKey.trim();
    this.baseUrl = baseUrl.replace(/\/+$/, "");
  }

  private async postGenerateContent(
    modelId: string,
    body: Record<string, unknown>,
    timeoutMs: number,
  ): Promise<GeminiGenerateContentResponse> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), Math.max(1000, timeoutMs));
    try {
      const response = await fetch(`${this.baseUrl}/models/${encodeURIComponent(modelId)}:generateContent`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-goog-api-key": this.apiKey,
        },
        body: JSON.stringify(body),
        signal: controller.signal,
      });

      if (!response.ok) {
        const errText = await response.text().catch(() => "");
        const redactedErr = redactBeforeTruncate(errText, 200);
        const retryAfterMs = parseRetryAfterMs(response.headers.get("retry-after"));
        const isCtxLen = /(?:context_length_exceeded|maximum context length|exceeds the maximum number of tokens|input token count.*exceeds)/i.test(
          redactedErr,
        );
        throw new LLMGatewayError({
          message: `Gemini API error (${response.status}): ${redactedErr}`,
          statusCode: response.status,
          provider: "gemini",
          code: isCtxLen ? "CONTEXT_LENGTH_EXCEEDED" : `GEMINI_HTTP_${response.status}`,
          retryable: isCtxLen
            ? false
            : response.status === 429 || response.status === 408 || response.status >= 500,
          retryAfterMs,
        });
      }

      return (await response.json()) as GeminiGenerateContentResponse;
    } catch (error) {
      if (error instanceof LLMGatewayError) {
        throw error;
      }
      const isAbort = error instanceof Error && error.name === "AbortError";
      const safeErrMsg = redactBeforeTruncate(
        error instanceof Error ? error.message : String(error),
        200,
      );
      throw new LLMGatewayError({
        message: isAbort
          ? `Gemini request timed out after ${timeoutMs}ms`
          : `Gemini fetch failed: ${safeErrMsg}`,
        statusCode: isAbort ? 408 : 503,
        provider: "gemini",
        code: isAbort ? "GEMINI_TIMEOUT" : "GEMINI_NETWORK_ERROR",
        retryable: true,
      });
    } finally {
      clearTimeout(timer);
    }
  }

  private extractCitations(data: GeminiGenerateContentResponse): Citation[] {
    const chunks = data.candidates?.[0]?.groundingMetadata?.groundingChunks ?? [];
    const seenKeys = new Set<string>();
    const citations: Citation[] = [];
    for (const chunk of chunks) {
      const uri = chunk.web?.uri?.trim();
      const key = uri ? normalizeCitationUrlKey(uri) : null;
      if (!uri || !key || seenKeys.has(key)) {
        continue;
      }
      seenKeys.add(key);
      citations.push({
        title: (chunk.web?.title?.trim() || "Botanical Reference").slice(0, 100),
        url: uri,
      });
      if (citations.length >= 5) break;
    }
    return citations;
  }

  public async generateTurnStep(request: LlmGatewayRequest): Promise<LlmGatewayResponse> {
    const modelId = request.modelId || GEMINI_MODELS[request.modelTier];
    const { stablePrefix, volatileTail } = buildSplitContextPrompt(
      request.contextPack,
      request.userMessage,
      request.photoOcrText,
      request.attachedPhotoNotes,
      {
        scope: request.roomScope ? "room" : "plant",
        nowMs: request.nowMs,
        maxToolRounds: request.maxToolRounds,
        remainingToolRounds: request.remainingToolRounds,
        isFinalSynthesisRound: request.isFinalSynthesisRound,
      },
    );

    const parts: Array<Record<string, unknown>> = [
      { text: stablePrefix },
      { text: volatileTail },
    ];
    for (const img of request.onDemandImages) {
      parts.push({
        inlineData: {
          mimeType: img.mimeType,
          data: img.bytesBase64,
        },
      });
    }

    const contents: Array<Record<string, unknown>> = [{ role: "user", parts }];
    const turns = resolveToolHistoryTurns(request);
    for (const turn of turns) {
      // Emit ONE model turn containing all parallel functionCalls followed by ONE function turn with matching responses
      contents.push({
        role: "model",
        parts: turn.calls.map((c) => ({
          functionCall: {
            name: c.name,
            args: c.arguments,
          },
        })),
      });
      contents.push({
        role: "function",
        parts: turn.results.map((r) => ({
          functionResponse: {
            name: r.name,
            response: { result: r.resultJson },
          },
        })),
      });
    }

    if (request.schemaRepairHint) {
      contents.push({
        role: "user",
        parts: [{ text: request.schemaRepairHint }],
      });
    }

    // Keep Google Search Grounding isolated to `webSearchBotany` (Gemini rejects mixing google_search + functionDeclarations)
    const geminiFunctionDeclarations = request.toolDeclarations.map((decl) => ({
      ...decl,
      parameters: decl["parameters"]
        ? sanitizeJsonSchemaForGemini(decl["parameters"])
        : undefined,
    }));
    const tools: Array<Record<string, unknown>> =
      geminiFunctionDeclarations.length > 0
        ? [{ functionDeclarations: geminiFunctionDeclarations }]
        : [];

    const generationConfig: Record<string, unknown> = {
      temperature: 0.2,
      maxOutputTokens: request.maxOutputTokens,
      responseMimeType: "application/json",
    };

    if (tools.length === 0 && Boolean(request.responseJsonSchema["properties"])) {
      generationConfig.responseSchema = sanitizeJsonSchemaForGemini(request.responseJsonSchema);
    }

    if (request.thinkingLevel && modelId === GEMINI_MODELS.tier3_expert) {
      generationConfig.thinkingConfig = {
        thinkingLevel: request.thinkingLevel,
      };
    }

    const payload = await this.postGenerateContent(
      modelId,
      {
        systemInstruction: { parts: [{ text: request.systemPrompt }] },
        contents,
        tools: tools.length > 0 ? tools : undefined,
        generationConfig,
      },
      request.timeoutMs,
    );

    const responseParts = payload.candidates?.[0]?.content?.parts ?? [];
    const toolCalls: ToolCallRequest[] = [];
    let textContent = "";

    for (const part of responseParts) {
      if (part.functionCall?.name) {
        toolCalls.push({
          callId: crypto.randomUUID(),
          name: part.functionCall.name,
          arguments: part.functionCall.args ?? {},
        });
      }
      if (typeof part.text === "string") {
        textContent += part.text;
      }
    }

    let finalOutput = null;
    if (toolCalls.length === 0 && textContent.trim().length > 0) {
      const parsedJson = parseJsonSafely(textContent);
      const validated = SaviaAgentTurnOutputSchema.safeParse(parsedJson);
      if (validated.success) {
        finalOutput = validated.data;
      }
    }

    const imageTokens = request.onDemandImages.length * 560;
    const providerReportedInput = payload.usageMetadata?.promptTokenCount !== undefined;
    const inputTokens =
      payload.usageMetadata?.promptTokenCount ??
      estimateTextTokens(request.systemPrompt + stablePrefix + volatileTail);
    const cachedInputTokens = payload.usageMetadata?.cachedContentTokenCount ?? 0;
    const outputTokens =
      payload.usageMetadata?.candidatesTokenCount ?? estimateTextTokens(textContent || "{}");

    return {
      provider: "gemini",
      modelId,
      toolCalls,
      finalOutput,
      groundedCitations: this.extractCitations(payload),
      usage: {
        inputTokens,
        cachedInputTokens,
        outputTokens,
        imageTokens,
        estimatedCostUsd: calculateEstimatedCostUsd({
          modelId,
          inputTokens,
          cachedInputTokens,
          outputTokens,
          imageTokens,
          inputTokensIncludesImages: providerReportedInput,
        }),
      },
    };
  }

  public async captionPhoto(request: LlmPhotoCaptionRequest): Promise<LlmPhotoCaptionResponse> {
    const modelId =
      request.triggerOnboarding && !request.degradedToTier1
        ? GEMINI_MODELS.tier2_vision
        : GEMINI_MODELS.ingestion;

    const systemPrompt = buildPhotoCaptionSystemPrompt(request.language);
    const payload = await this.postGenerateContent(
      modelId,
      {
        systemInstruction: { parts: [{ text: systemPrompt }] },
        contents: [
          {
            role: "user",
            parts: [
              {
                text: `Analyze plant photo (${request.width}x${request.height}). Return strict JSON with keys: alt_text_short, visual_observations, care_profile.`,
              },
              {
                inlineData: {
                  mimeType: request.mimeType,
                  data: request.imageBase64,
                },
              },
            ],
          },
        ],
        generationConfig: {
          temperature: 0.15,
          maxOutputTokens: 700,
          responseMimeType: "application/json",
        },
      },
      request.timeoutMs,
    );

    const rawText = payload.candidates?.[0]?.content?.parts?.map((p) => p.text ?? "").join("") ?? "{}";
    const parsed = parseJsonSafely(rawText) as Record<string, unknown> | null;

    const altTextShort =
      typeof parsed?.alt_text_short === "string" && parsed.alt_text_short.trim().length > 0
        ? parsed.alt_text_short.trim().slice(0, 160)
        : "Indoor potted plant photograph";

    const obsValidated = VisualObservationsSchema.safeParse(parsed?.visual_observations);
    const visualObservations = obsValidated.success
      ? obsValidated.data
      : {
          species_common: null,
          species_scientific: null,
          confidence: 0.5,
          is_blurry_or_dark: false,
          leaf_condition: "Foliage visible in indoor lighting",
          soil_surface: null,
          pests_or_spots_detected: false,
          estimated_pot_material: null,
          estimated_pot_diameter_cm: null,
          estimated_canopy_size: null,
          has_visible_drainage: null,
        };

    const profileValidated = BotanicalCareProfileSchema.safeParse(parsed?.care_profile);
    const providerReportedInput = payload.usageMetadata?.promptTokenCount !== undefined;
    const inputTokens = payload.usageMetadata?.promptTokenCount ?? 810;
    const outputTokens = payload.usageMetadata?.candidatesTokenCount ?? 220;
    const imageTokens = 560;
    const photoQuality = deriveCaptionPhotoQuality(
      altTextShort,
      visualObservations.is_blurry_or_dark,
      visualObservations.leaf_condition,
      request.width,
      request.height,
    );

    return {
      provider: "gemini",
      modelId,
      altTextShort,
      photoQuality,
      retakeGuidance: buildPhotoRetakeGuidance(request.language, photoQuality),
      visualObservations,
      suggestedCareProfile: profileValidated.success ? profileValidated.data : null,
      usage: {
        inputTokens,
        cachedInputTokens: 0,
        outputTokens,
        imageTokens,
        estimatedCostUsd: calculateEstimatedCostUsd({
          modelId,
          inputTokens,
          outputTokens,
          imageTokens,
          inputTokensIncludesImages: providerReportedInput,
        }),
      },
    };
  }

  public async triageProactiveRoom(
    request: LlmProactiveTriageRequest,
  ): Promise<LlmProactiveTriageResponse> {
    const modelId = GEMINI_MODELS.cron_triage;
    const systemPrompt = buildProactiveTriageSystemPrompt(request.language, request.userUnits);
    const userPayload = JSON.stringify({
      room: request.room?.name ?? null,
      plants: request.plants.map((p) => ({
        plant_id: p.id,
        nickname: p.nickname,
        species: p.species_common ?? p.species_scientific,
        health_status: p.health_status,
        care_profile_json: p.care_profile_json,
      })),
      due_jobs: request.dueJobs.map((j) => ({
        job_id: j.id,
        plant_id: j.plant_id,
        job_type: j.job_type,
        prompt_goal: j.prompt_goal,
      })),
    });

    const payload = await this.postGenerateContent(
      modelId,
      {
        systemInstruction: { parts: [{ text: systemPrompt }] },
        contents: [{ role: "user", parts: [{ text: userPayload }] }],
        generationConfig: {
          temperature: 0.2,
          maxOutputTokens: 500,
          responseMimeType: "application/json",
        },
      },
      request.timeoutMs,
    );

    const rawText = payload.candidates?.[0]?.content?.parts?.map((p) => p.text ?? "").join("") ?? "{}";
    const parsed = parseJsonSafely(rawText) as Record<string, unknown> | null;
    const inputTokens = payload.usageMetadata?.promptTokenCount ?? estimateTextTokens(userPayload);
    const outputTokens = payload.usageMetadata?.candidatesTokenCount ?? estimateTextTokens(rawText);

    const parsedCards = ActionCardSchema.array().safeParse(parsed?.actionCards);

    return {
      provider: "gemini",
      modelId,
      smartSilence: parsed?.smartSilence === true,
      title:
        typeof parsed?.title === "string"
          ? parsed.title
          : request.language === "PL"
            ? "Poranne przypomnienie"
            : "Morning check-in",
      body: typeof parsed?.body === "string" ? parsed.body : "",
      actionCards: parsedCards.success ? parsedCards.data : [],
      compactSummary:
        typeof parsed?.compactSummary === "string" ? parsed.compactSummary.slice(0, 160) : "",
      usage: {
        inputTokens,
        cachedInputTokens: 0,
        outputTokens,
        imageTokens: 0,
        estimatedCostUsd: calculateEstimatedCostUsd({ modelId, inputTokens, outputTokens }),
      },
    };
  }

  public async consultBotanyExpert(
    request: LlmExpertConsultRequest,
  ): Promise<LlmExpertConsultResponse> {
    const modelId = GEMINI_MODELS.tier3_expert;
    const systemPrompt = buildExpertConsultSystemPrompt(request.language, request.userUnits);
    const parts: Array<Record<string, unknown>> = [
      {
        text: JSON.stringify({
          question: request.question,
          context_pack: request.contextPack,
          required_output_keys: [
            "evidence_basis",
            "diagnosis",
            "pauseWatering",
            "recommendedSteps",
            "checkNeighbors",
            "followUpPhotoInDays",
            "followUpPhotoReason",
          ],
        }),
      },
    ];
    for (const img of request.images.slice(0, 2)) {
      parts.push({
        inlineData: { mimeType: img.mimeType, data: img.bytesBase64 },
      });
    }

    const payload = await this.postGenerateContent(
      modelId,
      {
        systemInstruction: { parts: [{ text: systemPrompt }] },
        contents: [{ role: "user", parts }],
        generationConfig: {
          temperature: 0.2,
          maxOutputTokens: 1200,
          responseMimeType: "application/json",
          thinkingConfig: { thinkingLevel: request.thinkingLevel },
        },
      },
      request.timeoutMs,
    );

    const rawText = payload.candidates?.[0]?.content?.parts?.map((p) => p.text ?? "").join("") ?? "{}";
    const parsed = parseJsonSafely(rawText);
    const validatedExpert = parseExpertConsultPayload(parsed);
    if (!validatedExpert) {
      throw new LLMGatewayError({
        message: "Gemini specialist response failed evidence-first schema validation.",
        statusCode: 502,
        provider: "gemini",
        code: "EXPERT_INVALID_SCHEMA",
        retryable: true,
      });
    }

    const imageTokens = Math.min(2, request.images.length) * 1120;
    const providerReportedInput = payload.usageMetadata?.promptTokenCount !== undefined;
    const inputTokens = payload.usageMetadata?.promptTokenCount ?? 2600;
    const outputTokens = payload.usageMetadata?.candidatesTokenCount ?? 650;

    return {
      provider: "gemini",
      modelId,
      evidenceBasis: validatedExpert.evidence_basis,
      diagnosis: validatedExpert.diagnosis,
      pauseWatering: validatedExpert.pauseWatering,
      recommendedSteps: validatedExpert.recommendedSteps,
      checkNeighbors: validatedExpert.checkNeighbors,
      followUpPhotoInDays: validatedExpert.followUpPhotoInDays,
      followUpPhotoReason: validatedExpert.followUpPhotoReason,
      usage: {
        inputTokens,
        cachedInputTokens: 0,
        outputTokens,
        imageTokens,
        estimatedCostUsd: calculateEstimatedCostUsd({
          modelId,
          inputTokens,
          outputTokens,
          imageTokens,
          inputTokensIncludesImages: providerReportedInput,
        }),
      },
    };
  }

  public async webSearchBotany(request: LlmWebSearchRequest): Promise<LlmWebSearchResponse> {
    const modelId = GEMINI_MODELS.tier2_vision;
    const unitsRule =
      request.userUnits === "imperial"
        ? "Use imperial units (`fl oz` and `in`, zero `ml`/`cm`)."
        : "Use metric units (`ml` and `cm`, zero `oz`/`in`).";
    const payload = await this.postGenerateContent(
      modelId,
      {
        contents: [
          {
            role: "user",
            parts: [
              {
                text: [
                  `Search authoritative horticultural sources (such as RHS or university extensions) for: ${request.query}.`,
                  `Summarize concisely in ${request.language} with zero engineering jargon or raw IDs.`,
                  unitsRule,
                  "Recommend safe physical care steps first; NEVER recommend restricted agricultural pesticides, organophosphates, or bleach.",
                  "Do NOT include raw URLs or markdown links in the summary text.",
                ].join(" "),
              },
            ],
          },
        ],
        tools: [{ google_search: {} }],
        generationConfig: {
          temperature: 0.1,
          maxOutputTokens: 400,
        },
      },
      request.timeoutMs,
    );

    const rawSummary =
      payload.candidates?.[0]?.content?.parts?.map((p) => p.text ?? "").join("").trim() ?? "";
    const summary = stripRawUrlsFromSummary(rawSummary);
    const citations = this.extractCitations(payload);
    const inputTokens = payload.usageMetadata?.promptTokenCount ?? 350;
    const outputTokens = payload.usageMetadata?.candidatesTokenCount ?? estimateTextTokens(summary);

    return {
      provider: "gemini",
      modelId,
      summary,
      citations,
      usage: {
        inputTokens,
        cachedInputTokens: 0,
        outputTokens,
        imageTokens: 0,
        estimatedCostUsd: calculateEstimatedCostUsd({ modelId, inputTokens, outputTokens }),
      },
    };
  }

  public async mergeClinicalMemory(
    request: LlmMemoryMergeRequest,
  ): Promise<LlmMemoryMergeResponse> {
    const modelId = GEMINI_MODELS.tier1_fast;
    const payload = await this.postGenerateContent(
      modelId,
      {
        systemInstruction: { parts: [{ text: buildCompactionMergeSystemPrompt() }] },
        contents: [
          {
            role: "user",
            parts: [
              {
                text: JSON.stringify({
                  prior_card: request.priorMemoryCard,
                  evicted_turns: request.evictedSummaries,
                }),
              },
            ],
          },
        ],
        generationConfig: {
          temperature: 0.1,
          maxOutputTokens: 500,
          responseMimeType: "application/json",
        },
      },
      request.timeoutMs,
    );

    const rawText = payload.candidates?.[0]?.content?.parts?.map((p) => p.text ?? "").join("") ?? "{}";
    const parsed = parseJsonSafely(rawText);
    const mergedCard =
      parsed && typeof parsed === "object" && !Array.isArray(parsed)
        ? (parsed as Record<string, unknown>)
        : { ...(request.priorMemoryCard ?? {}) };

    const inputTokens = payload.usageMetadata?.promptTokenCount ?? 600;
    const outputTokens = payload.usageMetadata?.candidatesTokenCount ?? 220;

    return {
      provider: "gemini",
      modelId,
      mergedCard,
      usage: {
        inputTokens,
        cachedInputTokens: 0,
        outputTokens,
        imageTokens: 0,
        estimatedCostUsd: calculateEstimatedCostUsd({ modelId, inputTokens, outputTokens }),
      },
    };
  }
}

function resolveToolHistoryTurns(request: LlmGatewayRequest): ToolHistoryTurn[] {
  if (request.toolHistoryTurns && request.toolHistoryTurns.length > 0) {
    return request.toolHistoryTurns;
  }
  return request.toolHistory.map((item, idx) => ({
    iteration: idx,
    calls: [{ callId: item.callId, name: item.name, arguments: item.arguments }],
    results: [item],
  }));
}

function deriveCaptionPhotoQuality(
  altTextShort: string,
  isBlurryOrDark: boolean,
  leafCondition: string,
  width: number,
  height: number,
): PhotoQuality {
  if (width < 120 || height < 120) return "blurry";
  const text = `${altTextShort} ${leafCondition}`.toLowerCase();
  if (/(?:too far|far away|distant|za daleko)/i.test(text)) return "too_far";
  if (/(?:too dark|low-light|underexposed|very dark|za ciemne|ciemne)/i.test(text)) return "dark";
  if (isBlurryOrDark || /(?:blurry|out of focus|rozmazan)/i.test(text)) return "blurry";
  return "clear";
}

function parseJsonSafely(raw: string): unknown {
  const trimmed = raw.trim();
  const unwrapped = trimmed.startsWith("```")
    ? trimmed.replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "")
    : trimmed;
  try {
    return JSON.parse(unwrapped);
  } catch {
    return null;
  }
}
