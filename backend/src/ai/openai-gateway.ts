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
  LLMGatewayError,
  OPENAI_MODELS,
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
import {
  normalizeCitationUrlKey,
  parseRetryAfterMs,
  redactBeforeTruncate,
  stripRawUrlsFromSummary,
} from "./utils";

interface OpenAIChatCompletionResponse {
  choices?: Array<{
    message?: {
      content?: string | null;
      tool_calls?: Array<{
        id?: string;
        function?: {
          name?: string;
          arguments?: string;
        };
      }>;
    };
  }>;
  usage?: {
    prompt_tokens?: number;
    completion_tokens?: number;
    prompt_tokens_details?: {
      cached_tokens?: number;
    };
  };
}

interface OpenAIResponsesApiResponse {
  output_text?: string;
  output?: Array<{
    type?: string;
    content?: Array<{
      type?: string;
      text?: string;
      annotations?: Array<{
        type?: string;
        url?: string;
        title?: string;
      }>;
    }>;
  }>;
  usage?: {
    input_tokens?: number;
    output_tokens?: number;
    input_tokens_details?: {
      cached_tokens?: number;
    };
  };
}

/**
 * Fallback Live Adapter (`LiveOpenAIGateway`) — Cloudflare Workers compatible (Web Fetch only).
 * Supports `gpt-5-nano` (Tier 1), `gpt-5-mini` (Tier 2 Vision), and `gpt-5` (Tier 3 Expert).
 */
export class LiveOpenAIGateway implements LLMGateway {
  public readonly provider = "openai" as const;
  public readonly isMock = false;
  private readonly apiKey: string;
  private readonly baseUrl: string;

  constructor(apiKey: string, baseUrl = "https://api.openai.com/v1") {
    if (!apiKey.trim()) {
      throw new Error("LiveOpenAIGateway requires a non-empty OPENAI_API_KEY.");
    }
    this.apiKey = apiKey.trim();
    this.baseUrl = baseUrl.replace(/\/+$/, "");
  }

  private async postOpenAIJson<T>(
    endpointPath: string,
    body: Record<string, unknown>,
    timeoutMs: number,
  ): Promise<T> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), Math.max(1000, timeoutMs));
    try {
      const response = await fetch(`${this.baseUrl}${endpointPath}`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${this.apiKey}`,
        },
        body: JSON.stringify(body),
        signal: controller.signal,
      });

      if (!response.ok) {
        const errText = await response.text().catch(() => "");
        const redactedErr = redactBeforeTruncate(errText, 200);
        const retryAfterMs = parseRetryAfterMs(response.headers.get("retry-after"));
        const isCtxLen = /(?:context_length_exceeded|maximum context length|exceeds the maximum number of tokens)/i.test(
          redactedErr,
        );
        throw new LLMGatewayError({
          message: `OpenAI API error (${response.status}): ${redactedErr}`,
          statusCode: response.status,
          provider: "openai",
          code: isCtxLen ? "CONTEXT_LENGTH_EXCEEDED" : `OPENAI_HTTP_${response.status}`,
          retryable: isCtxLen
            ? false
            : response.status === 429 || response.status === 408 || response.status >= 500,
          retryAfterMs,
        });
      }

      return (await response.json()) as T;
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
          ? `OpenAI request timed out after ${timeoutMs}ms`
          : `OpenAI fetch failed: ${safeErrMsg}`,
        statusCode: isAbort ? 408 : 503,
        provider: "openai",
        code: isAbort ? "OPENAI_TIMEOUT" : "OPENAI_NETWORK_ERROR",
        retryable: true,
      });
    } finally {
      clearTimeout(timer);
    }
  }

  private async postChatCompletion(
    body: Record<string, unknown>,
    timeoutMs: number,
  ): Promise<OpenAIChatCompletionResponse> {
    return this.postOpenAIJson<OpenAIChatCompletionResponse>(
      "/chat/completions",
      body,
      timeoutMs,
    );
  }

  public async generateTurnStep(request: LlmGatewayRequest): Promise<LlmGatewayResponse> {
    const modelId =
      request.modelId.startsWith("gpt-") ? request.modelId : OPENAI_MODELS[request.modelTier];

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

    const userContent: Array<Record<string, unknown>> = [
      { type: "text", text: stablePrefix },
      { type: "text", text: volatileTail },
    ];
    for (const img of request.onDemandImages) {
      userContent.push({
        type: "image_url",
        image_url: {
          url: `data:${img.mimeType};base64,${img.bytesBase64}`,
          detail: img.detail === "high" ? "high" : "low",
        },
      });
    }

    const messages: Array<Record<string, unknown>> = [
      { role: "system", content: request.systemPrompt },
      { role: "user", content: userContent },
    ];

    const turns = resolveOpenAIToolHistoryTurns(request);
    for (const turn of turns) {
      // Emit ONE assistant turn containing all parallel tool_calls followed by matching tool messages
      messages.push({
        role: "assistant",
        content: null,
        tool_calls: turn.calls.map((c) => ({
          id: c.callId,
          type: "function",
          function: {
            name: c.name,
            arguments: JSON.stringify(c.arguments),
          },
        })),
      });
      for (const r of turn.results) {
        messages.push({
          role: "tool",
          tool_call_id: r.callId,
          content: r.resultJson,
        });
      }
    }

    if (request.schemaRepairHint) {
      messages.push({
        role: "user",
        content: request.schemaRepairHint,
      });
    }

    const tools = request.toolDeclarations.map((decl) => ({
      type: "function",
      function: decl,
    }));

    const requestBody: Record<string, unknown> = {
      model: modelId,
      temperature: 0.2,
      max_completion_tokens: request.maxOutputTokens,
      messages,
      tools: tools.length > 0 ? tools : undefined,
      response_format: { type: "json_object" },
    };

    if (request.threadId && request.threadId.trim().length > 0) {
      requestBody.prompt_cache_key = `thread:${request.threadId.trim()}`;
    }

    const payload = await this.postChatCompletion(requestBody, request.timeoutMs);

    const msg = payload.choices?.[0]?.message;
    const toolCalls: ToolCallRequest[] = (msg?.tool_calls ?? [])
      .filter((tc) => Boolean(tc.function?.name))
      .map((tc) => ({
        callId: tc.id ?? crypto.randomUUID(),
        name: tc.function?.name ?? "",
        arguments: parseObjectSafely(tc.function?.arguments ?? "{}"),
      }));

    let finalOutput = null;
    if (toolCalls.length === 0 && typeof msg?.content === "string" && msg.content.trim().length > 0) {
      const parsed = parseObjectSafely(msg.content);
      const validated = SaviaAgentTurnOutputSchema.safeParse(parsed);
      if (validated.success) {
        finalOutput = validated.data;
      }
    }

    const imageTokens = request.onDemandImages.length * 425;
    const providerReportedInput = payload.usage?.prompt_tokens !== undefined;
    const inputTokens =
      payload.usage?.prompt_tokens ??
      estimateTextTokens(request.systemPrompt + stablePrefix + volatileTail);
    const cachedInputTokens = payload.usage?.prompt_tokens_details?.cached_tokens ?? 0;
    const outputTokens =
      payload.usage?.completion_tokens ?? estimateTextTokens(msg?.content ?? "{}");

    return {
      provider: "openai",
      modelId,
      toolCalls,
      finalOutput,
      groundedCitations: [],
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
        ? OPENAI_MODELS.tier2_vision
        : OPENAI_MODELS.ingestion;

    const payload = await this.postChatCompletion(
      {
        model: modelId,
        temperature: 0.15,
        max_completion_tokens: 700,
        response_format: { type: "json_object" },
        messages: [
          { role: "system", content: buildPhotoCaptionSystemPrompt(request.language) },
          {
            role: "user",
            content: [
              {
                type: "text",
                text: `Analyze plant photo (${request.width}x${request.height}). Return strict JSON with keys: alt_text_short, visual_observations, care_profile.`,
              },
              {
                type: "image_url",
                image_url: {
                  url: `data:${request.mimeType};base64,${request.imageBase64}`,
                  detail: "low",
                },
              },
            ],
          },
        ],
      },
      request.timeoutMs,
    );

    const parsed = parseObjectSafely(payload.choices?.[0]?.message?.content ?? "{}");
    const altTextShort =
      typeof parsed.alt_text_short === "string" && parsed.alt_text_short.trim().length > 0
        ? parsed.alt_text_short.trim().slice(0, 160)
        : "Indoor potted plant photograph";

    const obsValidated = VisualObservationsSchema.safeParse(parsed.visual_observations);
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

    const profileValidated = BotanicalCareProfileSchema.safeParse(parsed.care_profile);
    const providerReportedInput = payload.usage?.prompt_tokens !== undefined;
    const inputTokens = payload.usage?.prompt_tokens ?? 650;
    const outputTokens = payload.usage?.completion_tokens ?? 210;
    const imageTokens = 255;
    const photoQuality = deriveOpenAICaptionPhotoQuality(
      altTextShort,
      visualObservations.is_blurry_or_dark,
      visualObservations.leaf_condition,
      request.width,
      request.height,
    );

    return {
      provider: "openai",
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
    const modelId = OPENAI_MODELS.cron_triage;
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

    const payload = await this.postChatCompletion(
      {
        model: modelId,
        temperature: 0.2,
        max_completion_tokens: 500,
        response_format: { type: "json_object" },
        messages: [
          {
            role: "system",
            content: buildProactiveTriageSystemPrompt(request.language, request.userUnits),
          },
          { role: "user", content: userPayload },
        ],
      },
      request.timeoutMs,
    );

    const parsed = parseObjectSafely(payload.choices?.[0]?.message?.content ?? "{}");
    const inputTokens = payload.usage?.prompt_tokens ?? estimateTextTokens(userPayload);
    const outputTokens = payload.usage?.completion_tokens ?? 180;

    const parsedCards = ActionCardSchema.array().safeParse(parsed.actionCards);

    return {
      provider: "openai",
      modelId,
      smartSilence: parsed.smartSilence === true,
      title:
        typeof parsed.title === "string"
          ? parsed.title
          : request.language === "PL"
            ? "Poranne przypomnienie"
            : "Morning check-in",
      body: typeof parsed.body === "string" ? parsed.body : "",
      actionCards: parsedCards.success ? parsedCards.data : [],
      compactSummary:
        typeof parsed.compactSummary === "string" ? parsed.compactSummary.slice(0, 160) : "",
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
    const modelId = OPENAI_MODELS.tier3_expert;
    const content: Array<Record<string, unknown>> = [
      {
        type: "text",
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
      content.push({
        type: "image_url",
        image_url: {
          url: `data:${img.mimeType};base64,${img.bytesBase64}`,
          detail: "high",
        },
      });
    }

    const payload = await this.postChatCompletion(
      {
        model: modelId,
        temperature: 0.2,
        max_completion_tokens: 1200,
        response_format: { type: "json_object" },
        messages: [
          {
            role: "system",
            content: buildExpertConsultSystemPrompt(request.language, request.userUnits),
          },
          { role: "user", content },
        ],
      },
      request.timeoutMs,
    );

    const parsed = parseObjectSafely(payload.choices?.[0]?.message?.content ?? "{}");
    const validatedExpert = parseExpertConsultPayload(parsed);
    if (!validatedExpert) {
      throw new LLMGatewayError({
        message: "OpenAI specialist response failed evidence-first schema validation.",
        statusCode: 502,
        provider: "openai",
        code: "EXPERT_INVALID_SCHEMA",
        retryable: true,
      });
    }

    const imageTokens = Math.min(2, request.images.length) * 595;
    const providerReportedInput = payload.usage?.prompt_tokens !== undefined;
    const inputTokens = payload.usage?.prompt_tokens ?? 2500;
    const outputTokens = payload.usage?.completion_tokens ?? 600;

    return {
      provider: "openai",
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
    const modelId = OPENAI_MODELS.tier2_vision;
    const unitsRule =
      request.userUnits === "imperial"
        ? "Use imperial units (`fl oz` and `in`, zero `ml`/`cm`)."
        : "Use metric units (`ml` and `cm`, zero `oz`/`in`).";
    const searchPrompt = [
      `Search authoritative horticultural sources (such as RHS or university extensions) for: ${request.query}.`,
      `Summarize concisely in ${request.language} with zero engineering jargon or raw IDs.`,
      unitsRule,
      "Recommend safe physical care steps first; NEVER recommend restricted agricultural pesticides, organophosphates, or bleach.",
      "Do NOT include raw URLs or markdown links in the summary text.",
    ].join(" ");

    const payload = await this.postOpenAIJson<OpenAIResponsesApiResponse>(
      "/responses",
      {
        model: modelId,
        tools: [{ type: "web_search_preview" }],
        input: searchPrompt,
        max_output_tokens: 400,
      },
      request.timeoutMs,
    );

    const textChunks: string[] = [];
    const seenKeys = new Set<string>();
    const citations: Citation[] = [];

    for (const item of payload.output ?? []) {
      for (const contentPart of item.content ?? []) {
        if (typeof contentPart.text === "string" && contentPart.text.trim().length > 0) {
          textChunks.push(contentPart.text.trim());
        }
        for (const ann of contentPart.annotations ?? []) {
          if (ann.type !== "url_citation" || typeof ann.url !== "string") {
            continue;
          }
          const url = ann.url.trim();
          const key = normalizeCitationUrlKey(url);
          if (!key || seenKeys.has(key)) {
            continue;
          }
          seenKeys.add(key);
          citations.push({
            title: (ann.title?.trim() || "Botanical Reference").slice(0, 100),
            url,
          });
          if (citations.length >= 5) break;
        }
      }
    }

    const rawSummary =
      (typeof payload.output_text === "string" && payload.output_text.trim().length > 0
        ? payload.output_text.trim()
        : textChunks.join(" ").trim()) || "";
    const summary = stripRawUrlsFromSummary(rawSummary);
    const inputTokens = payload.usage?.input_tokens ?? 300;
    const cachedInputTokens = payload.usage?.input_tokens_details?.cached_tokens ?? 0;
    const outputTokens = payload.usage?.output_tokens ?? estimateTextTokens(summary || "{}");

    return {
      provider: "openai",
      modelId,
      summary,
      citations,
      usage: {
        inputTokens,
        cachedInputTokens,
        outputTokens,
        imageTokens: 0,
        estimatedCostUsd: calculateEstimatedCostUsd({
          modelId,
          inputTokens,
          cachedInputTokens,
          outputTokens,
        }),
      },
    };
  }

  public async mergeClinicalMemory(
    request: LlmMemoryMergeRequest,
  ): Promise<LlmMemoryMergeResponse> {
    const modelId = OPENAI_MODELS.tier1_fast;
    const payload = await this.postChatCompletion(
      {
        model: modelId,
        temperature: 0.1,
        max_completion_tokens: 500,
        response_format: { type: "json_object" },
        messages: [
          { role: "system", content: buildCompactionMergeSystemPrompt() },
          {
            role: "user",
            content: JSON.stringify({
              prior_card: request.priorMemoryCard,
              evicted_turns: request.evictedSummaries,
            }),
          },
        ],
      },
      request.timeoutMs,
    );

    const mergedCard = parseObjectSafely(payload.choices?.[0]?.message?.content ?? "{}");
    const inputTokens = payload.usage?.prompt_tokens ?? 550;
    const outputTokens = payload.usage?.completion_tokens ?? 200;

    return {
      provider: "openai",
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

function resolveOpenAIToolHistoryTurns(request: LlmGatewayRequest): ToolHistoryTurn[] {
  if (request.toolHistoryTurns && request.toolHistoryTurns.length > 0) {
    return request.toolHistoryTurns;
  }
  return request.toolHistory.map((item, idx) => ({
    iteration: idx,
    calls: [{ callId: item.callId, name: item.name, arguments: item.arguments }],
    results: [item],
  }));
}

function deriveOpenAICaptionPhotoQuality(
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

function parseObjectSafely(raw: string): Record<string, unknown> {
  try {
    const parsed: unknown = JSON.parse(raw);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      return parsed as Record<string, unknown>;
    }
    return {};
  } catch {
    return {};
  }
}
