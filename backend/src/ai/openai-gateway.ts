import {
  ActionCardSchema,
  BotanicalCareProfileSchema,
  SaviaAgentTurnOutputSchema,
  VisualObservationsSchema,
} from "../types";
import {
  calculateEstimatedCostUsd,
  estimateTextTokens,
  LLMGatewayError,
  OPENAI_MODELS,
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
} from "./gateway";
import {
  buildCompactionMergeSystemPrompt,
  buildExpertConsultSystemPrompt,
  buildPhotoCaptionSystemPrompt,
  buildPhotoRetakeGuidance,
  buildProactiveTriageSystemPrompt,
  formatContextPackForPrompt,
  type PhotoQuality,
} from "./prompts";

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

  private async postChatCompletion(
    body: Record<string, unknown>,
    timeoutMs: number,
  ): Promise<OpenAIChatCompletionResponse> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), Math.max(1000, timeoutMs));
    try {
      const response = await fetch(`${this.baseUrl}/chat/completions`, {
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
        throw new LLMGatewayError({
          message: `OpenAI API error (${response.status}): ${errText.slice(0, 200)}`,
          statusCode: response.status,
          provider: "openai",
          code: `OPENAI_HTTP_${response.status}`,
        });
      }

      return (await response.json()) as OpenAIChatCompletionResponse;
    } catch (error) {
      if (error instanceof LLMGatewayError) {
        throw error;
      }
      const isAbort = error instanceof Error && error.name === "AbortError";
      throw new LLMGatewayError({
        message: isAbort
          ? `OpenAI request timed out after ${timeoutMs}ms`
          : `OpenAI fetch failed: ${error instanceof Error ? error.message : String(error)}`,
        statusCode: isAbort ? 408 : 503,
        provider: "openai",
        code: isAbort ? "OPENAI_TIMEOUT" : "OPENAI_NETWORK_ERROR",
        retryable: true,
      });
    } finally {
      clearTimeout(timer);
    }
  }

  public async generateTurnStep(request: LlmGatewayRequest): Promise<LlmGatewayResponse> {
    const modelId =
      request.modelId.startsWith("gpt-") ? request.modelId : OPENAI_MODELS[request.modelTier];

    const userText = formatContextPackForPrompt(
      request.contextPack,
      request.userMessage,
      request.photoOcrText,
      request.attachedPhotoNotes,
    );

    const userContent: Array<Record<string, unknown>> = [{ type: "text", text: userText }];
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

    for (const toolMsg of request.toolHistory) {
      // OpenAI strictly requires an assistant tool_calls message immediately before each tool message
      messages.push({
        role: "assistant",
        content: null,
        tool_calls: [
          {
            id: toolMsg.callId,
            type: "function",
            function: {
              name: toolMsg.name,
              arguments: JSON.stringify(toolMsg.arguments),
            },
          },
        ],
      });
      messages.push({
        role: "tool",
        tool_call_id: toolMsg.callId,
        content: toolMsg.resultJson,
      });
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

    const payload = await this.postChatCompletion(
      {
        model: modelId,
        temperature: 0.2,
        max_completion_tokens: request.maxOutputTokens,
        messages,
        tools: tools.length > 0 ? tools : undefined,
        response_format: { type: "json_object" },
      },
      request.timeoutMs,
    );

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
      payload.usage?.prompt_tokens ?? estimateTextTokens(request.systemPrompt + userText);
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
    const imageTokens = Math.min(2, request.images.length) * 595;
    const providerReportedInput = payload.usage?.prompt_tokens !== undefined;
    const inputTokens = payload.usage?.prompt_tokens ?? 2500;
    const outputTokens = payload.usage?.completion_tokens ?? 600;

    return {
      provider: "openai",
      modelId,
      diagnosis: typeof parsed.diagnosis === "string" ? parsed.diagnosis : "Needs closer care review",
      pauseWatering: parsed.pauseWatering === true,
      recommendedSteps: Array.isArray(parsed.recommendedSteps)
        ? parsed.recommendedSteps.filter((s): s is string => typeof s === "string").slice(0, 5)
        : [],
      checkNeighbors: parsed.checkNeighbors === true,
      followUpPhotoInDays:
        typeof parsed.followUpPhotoInDays === "number" ? parsed.followUpPhotoInDays : null,
      followUpPhotoReason:
        typeof parsed.followUpPhotoReason === "string" ? parsed.followUpPhotoReason : null,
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
    const payload = await this.postChatCompletion(
      {
        model: modelId,
        temperature: 0.1,
        max_completion_tokens: 350,
        messages: [
          {
            role: "user",
            content: `Provide concise horticultural care guidance from standard RHS principles for: ${request.query}. Respond in ${request.language}.`,
          },
        ],
      },
      request.timeoutMs,
    );

    const summary = payload.choices?.[0]?.message?.content?.trim() ?? "";
    const inputTokens = payload.usage?.prompt_tokens ?? 300;
    const outputTokens = payload.usage?.completion_tokens ?? estimateTextTokens(summary);

    return {
      provider: "openai",
      modelId,
      summary,
      citations: [],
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
