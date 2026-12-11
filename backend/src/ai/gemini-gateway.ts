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
        throw new LLMGatewayError({
          message: `Gemini API error (${response.status}): ${errText.slice(0, 200)}`,
          statusCode: response.status,
          provider: "gemini",
          code: `GEMINI_HTTP_${response.status}`,
        });
      }

      return (await response.json()) as GeminiGenerateContentResponse;
    } catch (error) {
      if (error instanceof LLMGatewayError) {
        throw error;
      }
      const isAbort = error instanceof Error && error.name === "AbortError";
      throw new LLMGatewayError({
        message: isAbort
          ? `Gemini request timed out after ${timeoutMs}ms`
          : `Gemini fetch failed: ${error instanceof Error ? error.message : String(error)}`,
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
    const seen = new Set<string>();
    const citations: Citation[] = [];
    for (const chunk of chunks) {
      const uri = chunk.web?.uri?.trim();
      if (!uri || !uri.startsWith("https://") || seen.has(uri)) {
        continue;
      }
      seen.add(uri);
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
    const userText = formatContextPackForPrompt(
      request.contextPack,
      request.userMessage,
      request.photoOcrText,
      request.attachedPhotoNotes,
    );

    const parts: Array<Record<string, unknown>> = [{ text: userText }];
    for (const img of request.onDemandImages) {
      parts.push({
        inlineData: {
          mimeType: img.mimeType,
          data: img.bytesBase64,
        },
      });
    }

    const contents: Array<Record<string, unknown>> = [{ role: "user", parts }];
    for (const toolMsg of request.toolHistory) {
      // Gemini requires alternating model(functionCall) -> function(functionResponse) turns
      contents.push({
        role: "model",
        parts: [
          {
            functionCall: {
              name: toolMsg.name,
              args: toolMsg.arguments,
            },
          },
        ],
      });
      contents.push({
        role: "function",
        parts: [
          {
            functionResponse: {
              name: toolMsg.name,
              response: { result: toolMsg.resultJson },
            },
          },
        ],
      });
    }

    if (request.schemaRepairHint) {
      contents.push({
        role: "user",
        parts: [{ text: request.schemaRepairHint }],
      });
    }

    // Keep Google Search Grounding isolated to `webSearchBotany` (Gemini rejects mixing google_search + functionDeclarations)
    const tools: Array<Record<string, unknown>> =
      request.toolDeclarations.length > 0
        ? [{ functionDeclarations: request.toolDeclarations }]
        : [];

    const generationConfig: Record<string, unknown> = {
      temperature: 0.2,
      maxOutputTokens: request.maxOutputTokens,
      responseMimeType: "application/json",
    };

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
      payload.usageMetadata?.promptTokenCount ?? estimateTextTokens(request.systemPrompt + userText);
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
    const parsed = parseJsonSafely(rawText) as Record<string, unknown> | null;
    const imageTokens = Math.min(2, request.images.length) * 1120;
    const providerReportedInput = payload.usageMetadata?.promptTokenCount !== undefined;
    const inputTokens = payload.usageMetadata?.promptTokenCount ?? 2600;
    const outputTokens = payload.usageMetadata?.candidatesTokenCount ?? 650;

    return {
      provider: "gemini",
      modelId,
      diagnosis: typeof parsed?.diagnosis === "string" ? parsed.diagnosis : "Needs closer care review",
      pauseWatering: parsed?.pauseWatering === true,
      recommendedSteps: Array.isArray(parsed?.recommendedSteps)
        ? parsed.recommendedSteps.filter((s): s is string => typeof s === "string").slice(0, 5)
        : [],
      checkNeighbors: parsed?.checkNeighbors === true,
      followUpPhotoInDays:
        typeof parsed?.followUpPhotoInDays === "number" ? parsed.followUpPhotoInDays : null,
      followUpPhotoReason:
        typeof parsed?.followUpPhotoReason === "string" ? parsed.followUpPhotoReason : null,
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
    const payload = await this.postGenerateContent(
      modelId,
      {
        contents: [
          {
            role: "user",
            parts: [
              {
                text: `Search authoritative horticultural sources (such as RHS or university extensions) for: ${request.query}. Summarize concisely in ${request.language}.`,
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

    const summary =
      payload.candidates?.[0]?.content?.parts?.map((p) => p.text ?? "").join("").trim() ?? "";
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
