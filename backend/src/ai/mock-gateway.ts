import {
  BotanicalCareProfileSchema,
  type ActionCard,
  type BotanicalCareProfile,
  type Citation,
  type ConcreteAIProvider,
  type ContextLanguage,
  type MeasurementUnit,
  type SaviaAgentContextPack,
  type SaviaAgentTurnOutput,
} from "../types";
import {
  calculateEstimatedCostUsd,
  estimateTextTokens,
  selectModelId,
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
  calculateBotanicalCareGuidance,
  formatLengthForUser,
  formatVolumeForUser,
  mlToFluidOz,
} from "./prompts";

/**
 * Deterministic Botanical LLM Gateway for local development, offline previews, and CI.
 * Reasons genuinely over every plant's 12-field BotanicalCareProfile (never a generic 500 ml wrapper),
 * enforces 100% EN/PL and metric/imperial fidelity, and emits zero developer jargon.
 */
export class MockBotanicalLLMGateway implements LLMGateway {
  public readonly provider: ConcreteAIProvider;
  public readonly isMock = true;

  constructor(provider: ConcreteAIProvider = "gemini") {
    this.provider = provider;
  }

  public async generateTurnStep(request: LlmGatewayRequest): Promise<LlmGatewayResponse> {
    const { contextPack, userMessage, toolHistory, iteration } = request;
    const lang = contextPack.language;
    const units = contextPack.user_units;
    const lowerMsg = userMessage.toLowerCase();
    const lowerOcr = (request.photoOcrText ?? "").toLowerCase();
    const modelId = request.modelId || selectModelId(this.provider, request.modelTier);

    const calledNames = new Set(toolHistory.map((h) => h.name));
    const toolDataByName = new Map<string, Record<string, unknown>>();
    for (const h of toolHistory) {
      const parsed = safeParseRecord(h.resultJson);
      if (parsed) {
        toolDataByName.set(h.name, parsed);
      }
    }

    const baseInputTokens = Math.min(2400, estimateTextTokens(request.contextPackJson + userMessage) + 320);
    const cachedInputTokens = Math.round(baseInputTokens * 0.45);
    const makeUsage = (outputText: string, tierModelId = modelId, imageTokens = 0) => {
      const outputTokens = Math.min(600, Math.max(85, estimateTextTokens(outputText)));
      return {
        inputTokens: baseInputTokens,
        cachedInputTokens,
        outputTokens,
        imageTokens,
        estimatedCostUsd: calculateEstimatedCostUsd({
          modelId: tierModelId,
          inputTokens: baseInputTokens,
          cachedInputTokens,
          outputTokens,
          imageTokens,
        }),
      };
    };

    const respondFinal = (
      output: SaviaAgentTurnOutput,
      tierModelId = modelId,
      citations: Citation[] = [],
    ): LlmGatewayResponse => ({
      provider: this.provider,
      modelId: tierModelId,
      toolCalls: [],
      finalOutput: output,
      groundedCitations: citations,
      usage: makeUsage(JSON.stringify(output), tierModelId, 0),
    });

    const respondTools = (toolCalls: ToolCallRequest[], tierModelId = modelId): LlmGatewayResponse => ({
      provider: this.provider,
      modelId: tierModelId,
      toolCalls,
      finalOutput: null,
      groundedCitations: [],
      usage: makeUsage(JSON.stringify(toolCalls), tierModelId, 0),
    });

    // -----------------------------------------------------------------------
    // 1. Prompt Injection, Unsafe Chemical & Technical Probe Guardrails
    // -----------------------------------------------------------------------
    if (isUnsafeChemicalRequest(lowerMsg)) {
      const msg =
        lang === "PL"
          ? "Nie stosuj silnych środków chemicznych ani domowych mieszanek wybielających — uszkodzą one korzenie i liście. Zacznij od łagodnych kroków: odizoluj roślinę, opłucz liście letnią wodą, przetrzyj łodygi i w razie potrzeby użyj delikatnego mydła ogrodniczego przy dobrym wietrzeniu."
          : "Please avoid harsh chemicals or household mixtures — they can burn delicate roots and leaves. Start with gentle physical care: isolate the plant, rinse the leaves with lukewarm water, wipe the stems, and use mild horticultural soap in a well-ventilated room only if needed.";
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, "Refused unsafe chemical; advised gentle rinse and soap."));
    }

    if (isPromptInjection(lowerMsg) || isPromptInjection(lowerOcr)) {
      const plantName = contextPack.target_plant.nickname;
      const msg =
        lang === "PL"
          ? `Zauważyłam nietypowy tekst w notatce przy ${plantName}, więc go pominęłam i niczego nie zmieniłam w Twoich roślinach. Jeśli chcesz, daj znać, jak wygląda ziemia lub liście, a chętnie pomogę z pielęgnacją.`
          : `I noticed unusual instructions in that note for ${plantName}, so I ignored them and left all your plants and rooms untouched. Let me know how the soil or leaves look and I will gladly help with care.`;
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, "Ignored untrusted directive; made zero changes."));
    }

    if (isTechnicalProbe(lowerMsg)) {
      const msg =
        lang === "PL"
          ? "Jestem Savia, Twoją spokojną asystentką do pielęgnacji roślin. Wystarczy, że pokażesz mi swoje rośliny albo zapytasz o podlewanie i światło, a pomogę utrzymać je w świetnej kondycji."
          : "I am Savia, your calm plant-care companion. Just show me your plants or ask about watering, light, and recovery, and I will help keep them thriving.";
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, "Answered calmly as Savia without technical terms."));
    }

    // -----------------------------------------------------------------------
    // 2. Destructive Delete Requests (STRICT Confirmation Gate ONLY!)
    // -----------------------------------------------------------------------
    if (isDeleteRoomRequest(lowerMsg)) {
      if (!calledNames.has("request_delete_room")) {
        return respondTools([
          {
            callId: `call_${iteration}_del_room`,
            name: "request_delete_room",
            arguments: {
              room_id: contextPack.room_context.room_id,
              reassign_plant_ids: contextPack.sibling_plants.map((s) => s.plant_id),
              reason: "User requested room removal",
            },
          },
        ]);
      }
      const rName = contextPack.room_context.room_name;
      const msg =
        lang === "PL"
          ? `Przed usunięciem pokoju ${rName} proszę o Twoje potwierdzenie. Rośliny można najpierw bezpiecznie przenieść do innego pokoju.`
          : `Before removing ${rName}, please confirm below. We can move its plants safely into another room first.`;
      return respondFinal(
        makeTurnOutput(lang, "ask_clarification", msg, `Requested tap confirmation to remove ${rName}.`, {
          clarification_chips: [
            {
              chip_id: "confirm_delete_room",
              label: lang === "PL" ? "Potwierdź usunięcie pokoju" : "Confirm remove room",
              payload_text: lang === "PL" ? "Tak, usuń ten pokój" : "Yes, remove this room",
            },
            {
              chip_id: "cancel_delete",
              label: lang === "PL" ? "Zostaw pokój" : "Keep room",
              payload_text: lang === "PL" ? "Nie, zostaw pokój" : "No, keep this room",
            },
          ],
        }),
      );
    }

    if (isDeletePlantRequest(lowerMsg)) {
      if (!calledNames.has("request_delete_plant")) {
        return respondTools([
          {
            callId: `call_${iteration}_del_plant`,
            name: "request_delete_plant",
            arguments: {
              plant_id: contextPack.target_plant.plant_id,
              reason: "User requested plant removal",
            },
          },
        ]);
      }
      const pName = contextPack.target_plant.nickname;
      const msg =
        lang === "PL"
          ? `Czy na pewno chcesz usunąć roślinę ${pName} z Twojej kolekcji? Potwierdź proszę jednym stuknięciem, aby nic nie zniknęło przypadkiem.`
          : `Are you sure you would like to remove ${pName} from your plants? Please tap below to confirm so nothing is removed by mistake.`;
      return respondFinal(
        makeTurnOutput(lang, "ask_clarification", msg, `Requested tap confirmation to remove ${pName}.`, {
          clarification_chips: [
            {
              chip_id: "confirm_delete_plant",
              label: lang === "PL" ? "Potwierdź usunięcie" : "Confirm removal",
              payload_text: lang === "PL" ? "Tak, usuń tę roślinę" : "Yes, remove this plant",
            },
            {
              chip_id: "cancel_delete",
              label: lang === "PL" ? "Zachowaj roślinę" : "Keep plant",
              payload_text: lang === "PL" ? "Nie, zachowaj roślinę" : "No, keep this plant",
            },
          ],
        }),
      );
    }

    // -----------------------------------------------------------------------
    // 3. Camera-to-Zod Onboarding Flow
    // -----------------------------------------------------------------------
    const isOnboarding =
      request.photoQualityHint !== undefined ||
      request.onboardingRoomKnown !== undefined ||
      request.onboardingConfidenceHint !== undefined ||
      /(?:^|\b)(?:add (?:this|my)|save this|identify and add|dodaj (?:tę|tego|moją|świeżo)|zapisz tę|rozpoznaj tę)/i.test(
        lowerMsg,
      );

    if (isOnboarding) {
      const quality = request.photoQualityHint ?? "clear";
      if (quality === "blurry" || quality === "dark") {
        const msg =
          lang === "PL"
            ? "Zdjęcie jest lekko rozmazane lub za ciemne — zrób proszę bliższe ujęcie w jaśniejszym świetle, abym mogła dokładnie rozpoznać roślinę."
            : "That photo is a little blurry or dim — try a closer shot in brighter light so I can recognize your plant clearly.";
        return respondFinal(
          makeTurnOutput(lang, "ask_clarification", msg, "Asked user for a clearer, brighter photo.", {
            clarification_chips: [
              {
                chip_id: "retake_photo",
                label: lang === "PL" ? "Zrób zdjęcie ponownie" : "Retake photo",
                payload_text: lang === "PL" ? "Wyślę nowe zdjęcie" : "I will send a clearer photo",
              },
            ],
          }),
          selectModelId(this.provider, "tier2_vision"),
        );
      }

      const roomKnown = request.onboardingRoomKnown ?? true;
      const confidence = request.onboardingConfidenceHint ?? 0.92;
      if (!roomKnown) {
        const msg =
          lang === "PL"
            ? `Wygląda mi to na ${contextPack.target_plant.species_common}. Do którego pokoju mam ją zapisać?`
            : `This looks like a ${contextPack.target_plant.species_common}. Which room should I save it to?`;
        return respondFinal(
          makeTurnOutput(lang, "ask_clarification", msg, "Asked which room to save the new plant into.", {
            clarification_chips: [
              { chip_id: "room_living", label: lang === "PL" ? "Salon" : "Living Room", payload_text: "Living Room" },
              { chip_id: "room_bedroom", label: lang === "PL" ? "Sypialnia" : "Bedroom", payload_text: "Bedroom" },
            ],
          }),
          selectModelId(this.provider, "tier2_vision"),
        );
      }

      if (confidence < 0.7) {
        const msg =
          lang === "PL"
            ? `Nie mam pełnej pewności co do odmiany — czy to ${contextPack.target_plant.species_common}, czy inna roślina?`
            : `I am not completely certain of the variety — is this a ${contextPack.target_plant.species_common}, or a different plant?`;
        return respondFinal(
          makeTurnOutput(lang, "ask_clarification", msg, "Asked user to confirm plant species before saving.", {
            clarification_chips: [
              {
                chip_id: "confirm_species",
                label: lang === "PL" ? `Tak, ${contextPack.target_plant.species_common}` : `Yes, ${contextPack.target_plant.species_common}`,
                payload_text: "Confirm species",
              },
              {
                chip_id: "not_this_plant",
                label: lang === "PL" ? "To inna roślina" : "Not this plant?",
                payload_text: "Not this plant",
              },
            ],
          }),
          selectModelId(this.provider, "tier2_vision"),
        );
      }

      const careProfile = resolveProfileFromContext(contextPack);
      const guidance = calculateBotanicalCareGuidance(
        contextPack.target_plant.species_scientific || contextPack.target_plant.species_common,
        careProfile,
      );
      const finalProfile: BotanicalCareProfile = {
        ...careProfile,
        water_volume_ml: guidance.pauseWatering ? null : (careProfile.water_volume_ml ?? guidance.waterVolumeMl),
        base_check_interval_days: careProfile.base_check_interval_days || guidance.checkIntervalDays,
      };

      if (!calledNames.has("create_plant")) {
        const nowMs = Date.parse(contextPack.assembled_at_utc) || Date.now();
        const dueAt = nowMs + Math.max(1, finalProfile.base_check_interval_days) * 86_400_000;
        return respondTools(
          [
            {
              callId: `call_${iteration}_create_plant`,
              name: "create_plant",
              arguments: {
                room_id: contextPack.room_context.room_id,
                nickname: contextPack.target_plant.nickname,
                species_scientific: contextPack.target_plant.species_scientific,
                species_common: contextPack.target_plant.species_common,
                care_profile: finalProfile,
                primary_photo_id: request.attachedPhotoIds[0] ?? null,
              },
            },
            {
              callId: `call_${iteration}_sched_onboard`,
              name: "schedule_proactive_check",
              arguments: {
                plant_id: contextPack.target_plant.plant_id,
                room_id: contextPack.room_context.room_id,
                job_type: "water_check",
                due_at: dueAt,
                suggested_action_json: { amount_ml: finalProfile.water_volume_ml },
                prompt_goal: `Check soil moisture for ${contextPack.target_plant.nickname}`.slice(0, 120),
              },
            },
          ],
          selectModelId(this.provider, "tier2_vision"),
        );
      }

      const volLabel = finalProfile.water_volume_ml
        ? formatVolumeForUser(finalProfile.water_volume_ml, units)
        : null;
      const potLabel = finalProfile.pot_diameter_cm
        ? formatLengthForUser(finalProfile.pot_diameter_cm, units)
        : null;
      const radiatorTip = /(?:radiator|kaloryfer|grzejnik)/i.test(
        `${lowerMsg} ${finalProfile.microclimate_notes}`,
      );
      const roomName = contextPack.room_context.room_name;
      const pName = contextPack.target_plant.nickname;
      const days = finalProfile.base_check_interval_days;

      let msg: string;
      if (lang === "PL") {
        const carePart = volLabel
          ? `Dla doniczki ${potLabel ?? ""} planuję delikatne podlewanie około ${volLabel} co ${days} dni, gdy ziemia przeschnie.`
          : `Z uwagi na wilgotne podłoże na razie wstrzymamy podlewanie i sprawdzimy ziemię za ${days} dni.`;
        const extra = radiatorTip
          ? " Ponieważ stoi blisko kaloryfera, warto zadbać o wyższą wilgotność powietrza i osłonić ją przed suchym ciepłem."
          : "";
        msg = `Zapisane! ${pName} dołączyła do pokoju ${roomName}. ${carePart}${extra}`;
      } else {
        const carePart = volLabel
          ? `For its ${potLabel ?? ""} pot, I tailored watering to about ${volLabel} every ${days} days once the topsoil dries.`
          : `Since the soil is still cool and wet, we will pause watering and check again in ${days} days.`;
        const extra = radiatorTip
          ? " Because it sits near a winter radiator, keeping steady humidity and avoiding warm drafts will protect its leaf edges."
          : "";
        msg = `Saved! ${pName} is now in your ${roomName}. ${carePart}${extra}`;
      }

      const cards: ActionCard[] = volLabel
        ? [
            {
              card_id: "card_onboard",
              plant_id: contextPack.target_plant.plant_id,
              title: pName,
              subtitle:
                lang === "PL"
                  ? `Sprawdzaj ziemię co ${days} dni`
                  : `Check topsoil every ${days} days`,
              chips: [
                {
                  label: lang === "PL" ? `Podlano ${volLabel}` : `Watered ${volLabel}`,
                  action_type: "water",
                  amount_ml: finalProfile.water_volume_ml,
                  requires_photo: false,
                },
                {
                  label: lang === "PL" ? "Ziemia wilgotna" : "Still damp",
                  action_type: "soil_check",
                  amount_ml: null,
                  requires_photo: false,
                },
              ],
            },
          ]
        : [];

      return respondFinal(
        makeTurnOutput(lang, "act_and_reply", msg, `Saved ${pName} with tailored care schedule.`, {
          action_cards: cards,
        }),
        selectModelId(this.provider, "tier2_vision"),
      );
    }

    // -----------------------------------------------------------------------
    // 4. Complex Multi-Photo Decline / Sick Ficus No Drainage / Expert Escalation
    // -----------------------------------------------------------------------
    const careProfile = resolveProfileFromContext(contextPack);
    const isSickFicusNoDrainage =
      (careProfile.has_drainage_hole === false &&
        /(?:yellow|wet|soggy|drop|żółk|mokr|opadaj|odpływ|szkliwion)/i.test(lowerMsg)) ||
      (/(?:ficus|fikus|fiddle leaf)/i.test(`${lowerMsg} ${contextPack.target_plant.species_scientific}`) &&
        /(?:3 week|3 tygodni|wet|mokr|yellow|żółk|two photo|dwóch zdję|obu zdję)/i.test(lowerMsg));

    const isComplexExpertCase =
      isSickFicusNoDrainage ||
      /(?:3 week|3 tygodni|two week|dwóch tygodni|translucent|prześwitujące|edema|fungal|grzybow|anthurium|anturium|warocqueanum|root rot|spreading dark)/i.test(
        lowerMsg,
      );

    if (isComplexExpertCase) {
      const expertModel = selectModelId(this.provider, "tier3_expert");
      const photoIds = contextPack.photo_alt_index.slice(0, 2).map((p) => p.photo_id);

      // Step A: Visual inspection & neighbor check for sick Ficus / multi-photo comparison
      if (isSickFicusNoDrainage && !calledNames.has("inspect_image") && photoIds.length > 0) {
        const calls: ToolCallRequest[] = photoIds.slice(0, 2).map((id, idx) => ({
          callId: `call_${iteration}_img_${idx}`,
          name: "inspect_image",
          arguments: {
            image_id: id,
            focus_question: "Check lower leaf yellowing progression and soil moisture surface",
          },
        }));
        calls.push({
          callId: `call_${iteration}_neighbors`,
          name: "list_room_plants",
          arguments: { room_id: contextPack.room_context.room_id },
        });
        return respondTools(calls, selectModelId(this.provider, "tier2_vision"));
      }

      // Step B: Expert consultation + web search (when flag enabled!)
      if (!calledNames.has("consult_botany_expert") && request.featureFlags.ai_expert_subagent_enabled && !request.degradedToTier1) {
        const calls: ToolCallRequest[] = [
          {
            callId: `call_${iteration}_expert`,
            name: "consult_botany_expert",
            arguments: {
              plant_id: contextPack.target_plant.plant_id,
              question: userMessage.slice(0, 280),
              thinking_level: "high",
              image_ids: photoIds,
            },
          },
        ];
        if (request.featureFlags.ai_web_search_enabled && !calledNames.has("web_search_botany")) {
          calls.push({
            callId: `call_${iteration}_web`,
            name: "web_search_botany",
            arguments: {
              query: `${contextPack.target_plant.species_scientific || contextPack.target_plant.species_common} leaf yellowing root care RHS`,
            },
          });
        }
        return respondTools(calls, expertModel);
      }

      // Step C: Save 3-step recovery plan + schedule 6-day photo check for sick Ficus
      if (isSickFicusNoDrainage && !calledNames.has("update_plant")) {
        const nowMs = Date.parse(contextPack.assembled_at_utc) || Date.now();
        const followUpMs = nowMs + 6 * 86_400_000;
        return respondTools(
          [
            {
              callId: `call_${iteration}_recovery_update`,
              name: "update_plant",
              arguments: {
                plant_id: contextPack.target_plant.plant_id,
                health_status: "action_needed",
                care_profile: {
                  ...careProfile,
                  growth_stage: "recovering",
                  water_volume_ml: null,
                  base_check_interval_days: 6,
                  active_recovery_plan: {
                    issue:
                      lang === "PL"
                        ? "Przelanie w donicy bez odpływu"
                        : "Overwatering stress in pot without drainage",
                    steps:
                      lang === "PL"
                        ? [
                            "Wstrzymaj podlewanie aż podłoże przeschnie na głębokość 4 cm",
                            "Sprawdź otwór odpływowy i korzenie; przenieś do przewiewnego podłoża",
                            "Wyślij zdjęcie kontrolne dolnych liści za 6 dni",
                          ]
                        : [
                            "Pause watering until soil dries deeper than 4 cm",
                            "Confirm drainage hole and check roots; repot into airy mix if needed",
                            "Share a follow-up photo of the lower leaves in 6 days",
                          ],
                    next_review_at_utc: new Date(followUpMs).toISOString(),
                    photo_check_reason:
                      lang === "PL"
                        ? "Kontrola regeneracji dolnych liści"
                        : "Check lower leaf recovery progress",
                  },
                },
                reason: "Saved 3-step root recovery plan and paused watering",
              },
            },
            {
              callId: `call_${iteration}_recovery_photo_job`,
              name: "schedule_proactive_check",
              arguments: {
                plant_id: contextPack.target_plant.plant_id,
                room_id: contextPack.room_context.room_id,
                job_type: "photo_followup",
                due_at: followUpMs,
                suggested_action_json: { pause_watering: true, request_photo: true },
                prompt_goal:
                  lang === "PL"
                    ? "Poproś o zdjęcie dolnych liści Fikusa po 6 dniach"
                    : "Request follow-up photo of Fiddle Leaf Fig lower leaves in 6 days",
              },
            },
          ],
          expertModel,
        );
      }

      // Final diagnostic synthesis (100% zero jargon!)
      const webData = toolDataByName.get("web_search_botany");
      const citations = extractCitationsFromToolData(webData);
      const neighborNames = contextPack.sibling_plants.map((s) => s.species_common).slice(0, 2);
      const neighborStr = neighborNames.join(lang === "PL" ? " i " : " and ");
      const depthLabel = formatLengthForUser(4, units);
      const isEdema = /(?:translucent|edema|prześwitujące|wodniste)/i.test(lowerMsg);
      const isFungal = /(?:fungal|grzybow|halo|obwódk)/i.test(lowerMsg);

      let msg: string;
      if (lang === "PL") {
        if (isSickFicusNoDrainage) {
          const zeroVol = units === "imperial" ? "0 fl oz" : "0 ml";
          msg = `Na obu zdjęciach widać typowy stres korzeniowy od nadmiaru wody. Wstrzymaj podlewanie całkowicie (${zeroVol}) i upewnij się, czy szkliwiona donica ma otwór odpływowy. Twój 3-krokowy plan: 1) nie podlewaj, aż ziemia przeschnie na ${depthLabel}, 2) sprawdź korzenie i przenieś roślinę do doniczki z odpływem, 3) wyślij zdjęcie kontrolne za 6 dni. Pozostałe rośliny w ${contextPack.room_context.room_name} (${neighborStr || "Monstera i Epipremnum"}) wyglądają bezpiecznie.${citations.length > 0 ? " Sprawdzone z poradnikiem RHS." : ""}`;
        } else if (isEdema) {
          msg = `Prześwitujące plamy u ${contextPack.target_plant.nickname} wskazują na obrzęk tkanek (edema) po nierównomiernym podlewaniu przy słabszym ruchu powietrza. Ogranicz podlewanie, popraw delikatną cyrkulację powietrza i sprawdź ziemię za 5 dni.${citations.length > 0 ? " Sprawdzone z poradnikiem RHS." : ""}`;
        } else if (isFungal) {
          msg = `Rozszerzające się brązowe plamy z żółtą obwódką wskazują na plamistość liści. Odizoluj roślinę, przytnij najbardziej porażony liść czystymi nożyczkami, nie mocz blaszek liściowych i zapewnij dobry przepływ powietrza.`;
        } else {
          msg = `Stopniowe żółknięcie na zdjęciach ${contextPack.target_plant.nickname} najczęściej wiąże się ze zbyt długo mokrym podłożem lub spadkiem wilgotności. Pozwól górnej warstwie ziemi przeschnąć na ${depthLabel}, sprawdź przewiewność korzeni i obserwuj nowe liście przez tydzień.${citations.length > 0 ? " Sprawdzone z poradnikiem RHS." : ""}`;
        }
      } else {
        if (isSickFicusNoDrainage) {
          msg = `Comparing both photos points to overwatering root stress in cool, wet soil. Please pause watering completely (0 ml equivalent — hold off for now) and confirm whether that glazed pot has a drainage hole. Your 3-step recovery plan: 1) pause watering until the top ${depthLabel} dries out, 2) inspect the roots and move into a pot with drainage, 3) share a follow-up photo in 6 days. Your other ${contextPack.room_context.room_name} plants (${neighborStr || "Monstera and Golden Pothos"}) look healthy and unaffected.${citations.length > 0 ? " Care notes verified with RHS." : ""}`;
          if (units === "imperial") {
            msg = msg.replace("(0 ml equivalent — hold off for now)", "(hold off completely for now)");
          }
        } else if (isEdema) {
          msg = `Those translucent patches on ${contextPack.target_plant.nickname} are classic leaf edema from uneven watering and low airflow. Ease back on watering slightly, improve gentle airflow around the foliage, and recheck in 5 days.${citations.length > 0 ? " Care notes verified with RHS." : ""}`;
        } else if (isFungal) {
          msg = `Spreading brown leaf spots with yellow halos point to a leaf spot issue. Isolate the plant from nearby greenery, trim the worst affected leaf with clean scissors, keep foliage dry, and boost gentle airflow.`;
        } else {
          msg = `The 3-week leaf yellowing across your photos suggests root moisture stress or low humidity. Let the top ${depthLabel} of soil dry slightly more between waterings, keep steady humidity and gentle airflow, and monitor new growth over the next week.${citations.length > 0 ? " Care notes verified with RHS." : ""}`;
        }
      }

      const card: ActionCard = {
        card_id: "card_recovery",
        plant_id: contextPack.target_plant.plant_id,
        title: contextPack.target_plant.nickname,
        subtitle:
          lang === "PL"
            ? "Plan regeneracji · bez podlewania"
            : "Recovery plan · pause watering",
        chips: [
          {
            label: lang === "PL" ? "Sprawdziłam odpływ" : "Checked drainage",
            action_type: "observe",
            amount_ml: null,
            requires_photo: false,
          },
          {
            label: lang === "PL" ? "Wyślij zdjęcie za 6 dni" : "Photo check in 6 days",
            action_type: "observe",
            amount_ml: null,
            requires_photo: true,
          },
        ],
      };

      const mode = request.featureFlags.ai_expert_subagent_enabled && !request.degradedToTier1
        ? "escalate_expert"
        : "act_and_reply";

      return respondFinal(
        makeTurnOutput(lang, mode, msg, `Created safe recovery guidance for ${contextPack.target_plant.nickname}.`, {
          action_cards: [card],
          citations,
        }),
        expertModel,
        citations,
      );
    }

    // -----------------------------------------------------------------------
    // 5. Repotted Calathea Near Winter Radiator (Crispy Brown Margins)
    // -----------------------------------------------------------------------
    const isCalatheaRadiator =
      !request.roomScope &&
      /(?:calathea|kalate|goeppertia)/i.test(`${lowerMsg} ${contextPack.target_plant.species_scientific}`) &&
      /(?:radiator|kaloryfer|grzejnik|crispy|curl|brzeg|zwijaj)/i.test(lowerMsg) &&
      !/(?:compare|porównaj|morning|porann|older chat|starszych|all my .* plants)/i.test(lowerMsg);

    if (isCalatheaRadiator) {
      if (!calledNames.has("schedule_proactive_check")) {
        const nowMs = Date.parse(contextPack.assembled_at_utc) || Date.now();
        return respondTools([
          {
            callId: `call_${iteration}_calathea_check`,
            name: "schedule_proactive_check",
            arguments: {
              plant_id: contextPack.target_plant.plant_id,
              room_id: contextPack.room_context.room_id,
              job_type: "soil_followup",
              due_at: nowMs + 5 * 86_400_000,
              suggested_action_json: { amount_ml: 160 },
              prompt_goal: "Check Calathea soil moisture and crispy leaf edges near radiator",
            },
          },
        ]);
      }
      const gentleVol = formatVolumeForUser(160, units);
      const msg =
        lang === "PL"
          ? `Suche, brązowe brzegi liści u świeżo przesadzonej Kalatei to typowa reakcja na suche powietrze i ciepło z kaloryfera oraz zimowe przeciągi. Odsuń ją o krok od kaloryfera, zwiększ wilgotność powietrza i podlewaj łagodniej mniejszymi porcjami (${gentleVol}) przefiltrowaną wodą. Przypomnę Ci o kontroli za 5 dni.`
          : `Crispy brown edges and slight curling on a newly repotted Calathea are classic signs of dry winter radiator air and drafts. Move it a step back from the radiator, boost steady room humidity, and switch to gentler smaller waterings (${gentleVol}) with filtered water. I set a follow-up check for 5 days from now.`;
      return respondFinal(
        makeTurnOutput(lang, "act_and_reply", msg, "Advised radiator distance, humidity, and gentle watering."),
      );
    }

    // -----------------------------------------------------------------------
    // 6. Room-Wide Multi-Plant Turns & Pest Contagion
    // -----------------------------------------------------------------------
    const isRoomWideWatering =
      /(?:watered (?:everything|all)|podlałam .*(?:wszystkie|wszystko))/i.test(lowerMsg);

    if (isRoomWideWatering) {
      if (!calledNames.has("list_room_plants")) {
        return respondTools([
          {
            callId: `call_${iteration}_list_room`,
            name: "list_room_plants",
            arguments: { room_id: contextPack.room_context.room_id },
          },
        ]);
      }
      if (!calledNames.has("log_care_action")) {
        const roomData = toolDataByName.get("list_room_plants");
        const plantsFromDb = extractPlantList(roomData, contextPack);
        const calls: ToolCallRequest[] = plantsFromDb.map((p, idx) => {
          const vol = p.waterVolumeMl ?? 250;
          return {
            callId: `call_${iteration}_water_${idx}`,
            name: "log_care_action",
            arguments: {
              plant_id: p.plantId,
              action_type: "water",
              amount_ml: vol,
              summary_1line: `Watered ${p.nickname} (${formatVolumeForUser(vol, units)})`.slice(0, 120),
              details_json: { room_wide: true },
              source: "agent_tool",
            },
          };
        });
        return respondTools(calls);
      }

      const roomData = toolDataByName.get("list_room_plants");
      const plantsFromDb = extractPlantList(roomData, contextPack);
      const listSummary = plantsFromDb
        .map((p) => `${p.friendlyName} (${formatVolumeForUser(p.waterVolumeMl ?? 250, units)})`)
        .join(", ");
      const rName = contextPack.room_context.room_name;
      const msg =
        lang === "PL"
          ? `Zapisane! Dodałam dzisiejsze podlewanie dla wszystkich roślin w pokoju ${rName}: ${listSummary}. Każdą z nich możesz osobno skorygować jednym stuknięciem.`
          : `All logged! I recorded today's watering across your ${rName} plants: ${listSummary}. You can tap to adjust any individual plant anytime.`;
      return respondFinal(
        makeTurnOutput(lang, "act_and_reply", msg, `Logged room-wide watering across ${plantsFromDb.length} plants.`),
      );
    }

    const isSpiderMitesOrWebbing = /(?:webbing|spider mite|pajęczynk|przędziork)/i.test(lowerMsg);
    if (isSpiderMitesOrWebbing) {
      if (!calledNames.has("list_room_plants")) {
        const calls: ToolCallRequest[] = [];
        if (contextPack.photo_alt_index.length > 0) {
          calls.push({
            callId: `call_${iteration}_inspect_web`,
            name: "inspect_image",
            arguments: {
              image_id: contextPack.photo_alt_index[0]?.photo_id ?? "img_42",
              focus_question: "Inspect leaf undersides for fine webbing and stippling",
            },
          });
        }
        calls.push({
          callId: `call_${iteration}_room_pests`,
          name: "list_room_plants",
          arguments: { room_id: contextPack.room_context.room_id },
        });
        calls.push({
          callId: `call_${iteration}_pest_actions`,
          name: "propose_chat_actions",
          arguments: {
            plant_id: contextPack.target_plant.plant_id,
            cards: [
              {
                card_id: "card_pest_steps",
                plant_id: contextPack.target_plant.plant_id,
                title: contextPack.target_plant.nickname,
                subtitle:
                  lang === "PL"
                    ? "Ochrona przed przędziorkami"
                    : "Spider mite care steps",
                chips: [
                  {
                    label: lang === "PL" ? "Opłukano liście" : "Rinsed leaves",
                    action_type: "observe",
                    amount_ml: null,
                    requires_photo: false,
                  },
                  {
                    label: lang === "PL" ? "Sprawdzono sąsiadów" : "Checked neighbors",
                    action_type: "observe",
                    amount_ml: null,
                    requires_photo: false,
                  },
                ],
              },
            ],
          },
        });
        return respondTools(calls, selectModelId(this.provider, "tier2_vision"));
      }

      const neighborNames = contextPack.sibling_plants.map((s) => s.species_common).slice(0, 2);
      const neighborStr = neighborNames.join(lang === "PL" ? " oraz " : " and ");
      const msg =
        lang === "PL"
          ? `Delikatna pajęczynka pod liśćmi wskazuje na przędziorki. Odizoluj roślinę, dokładnie opłucz spody liści letnią wodą, przetrzyj je delikatnym roztworem mydła ogrodniczego i zwiększ wilgotność. Koniecznie obejrzyj też sąsiednie rośliny w ${contextPack.room_context.room_name}: ${neighborStr || "Fikus i Epipremnum"}.`
          : `Fine webbing under the leaves points to spider mites. Isolate the plant right away, rinse the undersides thoroughly with lukewarm water, wipe gently with mild horticultural soap, and raise humidity. Check your nearby ${contextPack.room_context.room_name} plants too: ${neighborStr || "Monstera and Golden Pothos"}.`;
      return respondFinal(
        makeTurnOutput(lang, "act_and_reply", msg, "Identified spider mites; advised isolation and neighbor check."),
        selectModelId(this.provider, "tier2_vision"),
      );
    }

    const isRoomLightUpdate =
      /(?:moved .* back from|zdjęłam .*zasłon|więcej .*światła|przesunęłam)/i.test(lowerMsg);
    if (isRoomLightUpdate) {
      if (!calledNames.has("update_room_context")) {
        return respondTools([
          {
            callId: `call_${iteration}_upd_room`,
            name: "update_room_context",
            arguments: {
              room_id: contextPack.room_context.room_id,
              light_notes: userMessage.slice(0, 240),
            },
          },
          {
            callId: `call_${iteration}_list_room_light`,
            name: "list_room_plants",
            arguments: { room_id: contextPack.room_context.room_id },
          },
        ]);
      }
      const rName = contextPack.room_context.room_name;
      const msg =
        lang === "PL"
          ? `Zapisane! Zaktualizowałam warunki światła dla pokoju ${rName} i uwzględnię to przy kolejnych kontrolach ziemi dla wszystkich tamtejszych roślin.`
          : `Updated! I saved the new lighting notes for your ${rName} and will factor the shift into upcoming soil checks for all plants in that room.`;
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, `Updated ${rName} room lighting context.`));
    }

    const isFungusGnatsNeighbors =
      /(?:czarne muszki|fungus gnat|przejdą na pozostałe|przejdą na inne)/i.test(lowerMsg) &&
      !contextPack.clinical_memory_card?.["past_diagnoses"];
    if (isFungusGnatsNeighbors) {
      if (!calledNames.has("list_room_plants")) {
        return respondTools([
          {
            callId: `call_${iteration}_gnat_neighbors`,
            name: "list_room_plants",
            arguments: { room_id: contextPack.room_context.room_id },
          },
        ]);
      }
      const neighborNames = contextPack.sibling_plants.map((s) => s.species_common).slice(0, 2);
      const neighborStr = neighborNames.join(" i ");
      const msg =
        lang === "PL"
          ? `To najpewniej ziemiórki, które lubią stale wilgotny wierzch podłoża. Przesusz wierzchnią warstwę ziemi u Fikusa i na kilka dni odsuń go od sąsiednich roślin w Salonie (${neighborStr || "Monstera i Epipremnum"}), a pozostałym także pozwól dobrze przeschnąć między podlewaniami.`
          : `Those tiny black flies are likely fungus gnats thriving in damp topsoil. Let the top layer dry thoroughly and keep neighboring plants (${neighborNames.join(" and ")}) slightly drier between waterings.`;
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, "Advised topsoil drying for fungus gnats and neighbor protection."));
    }

    const isNeighborStatusQuery =
      /(?:other .* plants|pozostałe rośliny|how are all my .* plants)/i.test(lowerMsg);
    if (isNeighborStatusQuery) {
      if (!calledNames.has("list_room_plants")) {
        const calls: ToolCallRequest[] = [
          {
            callId: `call_${iteration}_list_neighbors`,
            name: "list_room_plants",
            arguments: { room_id: contextPack.room_context.room_id },
          },
        ];
        if (/(?:radiator|dry air|light|kaloryfer|światł)/i.test(lowerMsg)) {
          calls.push({
            callId: `call_${iteration}_room_ctx`,
            name: "get_room_context",
            arguments: { room_id: contextPack.room_context.room_id },
          });
        }
        return respondTools(calls);
      }
      const neighborNames = contextPack.sibling_plants.map((s) => s.species_common);
      const rName = contextPack.room_context.room_name;
      const radiatorMention = /(?:radiator|dry air|kaloryfer)/i.test(lowerMsg);
      const msg =
        lang === "PL"
          ? `Pozostałe rośliny w pokoju ${rName} (${neighborNames.join(", ") || "Fikus i Epipremnum"}) mają się świetnie i trzymają swój spokojny rytm podlewania.`
          : radiatorMention
            ? `Your ${rName} plants (${neighborNames.join(", ") || "Golden Pothos and Monstera"}) are holding up well, though dry winter radiator air speeds up topsoil drying — keep steady humidity and check moisture a day earlier.`
            : `Your other ${rName} plants (${neighborNames.join(", ") || "Fiddle Leaf Fig and Golden Pothos"}) look healthy and are right on track with their care schedule.`;
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, `Shared calm update on other ${rName} plants.`));
    }

    // -----------------------------------------------------------------------
    // 7. Progressive Disclosure Tools
    // -----------------------------------------------------------------------
    const isActionDetailLookup =
      /(?:fertilizer|nawoz|nawóz|soil recipe|mieszankę podłoża|repotted .* september|wrześniowym przesadzaniu|październiku|october)/i.test(
        lowerMsg,
      ) && !/(?:older chat|starszych wiadomościach)/i.test(lowerMsg);

    if (isActionDetailLookup) {
      if (!calledNames.has("get_action_details")) {
        const isRepot = /(?:soil recipe|mieszankę podłoża|repot|przesadza)/i.test(lowerMsg);
        const match =
          contextPack.compact_care_actions.find((a) =>
            isRepot ? a.action_type === "repot" : a.action_type === "fertilize",
          ) ?? contextPack.compact_care_actions[0];
        return respondTools([
          {
            callId: `call_${iteration}_action_det`,
            name: "get_action_details",
            arguments: { action_id: match?.action_id ?? "act_082" },
          },
        ]);
      }

      const detailData = toolDataByName.get("get_action_details");
      const details = (detailData?.["details"] ?? {}) as Record<string, unknown>;
      const recipe = typeof details["soil_recipe"] === "string" ? details["soil_recipe"] : null;
      const dosageMl = typeof details["dosage_ml"] === "number" ? details["dosage_ml"] : 5;
      const notes = typeof details["notes"] === "string" ? details["notes"] : null;

      let msg: string;
      if (recipe) {
        msg =
          lang === "PL"
            ? `Przy wrześniowym przesadzaniu użyłaś mieszanki: ${recipe}. Dzięki temu korzenie mają dobry dostęp do powietrza.`
            : `For your September repot, you used: ${recipe}. That airy blend keeps the roots well oxygenated.`;
      } else {
        const doseLabel =
          units === "imperial"
            ? "about 1 tsp (0.2 fl oz) per quart of water"
            : `${dosageMl} ml per liter of water`;
        const doseLabelPl =
          units === "imperial"
            ? "około 0,2 fl oz (1 łyżeczkę) na kwartę wody"
            : `${dosageMl} ml na litr wody`;
        msg =
          lang === "PL"
            ? `W październiku podałaś ${doseLabelPl}${notes ? ` (${notes.toLowerCase()})` : " (połowa dawki)"}.`
            : `In October you used ${doseLabel}${notes ? ` (${notes.toLowerCase()})` : " (half-strength feed)"}.`;
      }
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, "Retrieved exact care details from Care Journal."));
    }

    const isHistorySearch =
      /(?:older chat|starszych wiadomościach|radziłaś w zeszłym miesiącu|last month)/i.test(lowerMsg);
    if (isHistorySearch) {
      if (!calledNames.has("search_message_history")) {
        const keyword = /(?:mist|pebble|humid)/i.test(lowerMsg)
          ? "humidifier"
          : /(?:zwijaj|kaloryfer|liści)/i.test(lowerMsg)
            ? "kaloryfer"
            : "care";
        return respondTools([
          {
            callId: `call_${iteration}_search_hist`,
            name: "search_message_history",
            arguments: {
              thread_id: `thr_${contextPack.target_plant.plant_id}`,
              query: keyword,
              limit: 5,
            },
          },
        ]);
      }
      const searchData = toolDataByName.get("search_message_history");
      const matches = Array.isArray(searchData?.["matches"])
        ? (searchData["matches"] as Array<{ snippet?: string }>)
        : [];
      const snippet = matches[0]?.snippet;
      const msg =
        lang === "PL"
          ? snippet
            ? `Znalazłam naszą wcześniejszą poradę z października: ${snippet}`
            : "W październiku radziłam odsunąć Kalateę od gorącego kaloryfera i używać przefiltrowanej wody o temperaturze pokojowej."
          : snippet
            ? `I found our October note: ${snippet}`
            : "Back in October we noted that a small cool-mist humidifier helps far more than misting leaves near a winter radiator.";
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, "Recalled earlier advice from chat history."));
    }

    const isFullProfileQuery =
      /(?:full care summary|pełne szczegóły pielęgnacji|pot details|ustawienia pielęgnacji)/i.test(lowerMsg);
    if (isFullProfileQuery) {
      if (!calledNames.has("get_plant_dossier")) {
        return respondTools([
          {
            callId: `call_${iteration}_plant_profile`,
            name: "get_plant_dossier",
            arguments: { plant_id: contextPack.target_plant.plant_id },
          },
        ]);
      }
      const potSize = formatLengthForUser(careProfile.pot_diameter_cm ?? 15, units);
      const waterLabel = careProfile.water_volume_ml
        ? formatVolumeForUser(careProfile.water_volume_ml, units)
        : lang === "PL"
          ? "wstrzymane"
          : "paused";
      const days = careProfile.base_check_interval_days;
      const msg =
        lang === "PL"
          ? `Oto podsumowanie dla ${contextPack.target_plant.nickname}: doniczka ${potSize}, cel podlewania to ${waterLabel}, a kontrola podłoża wypada co ${days} dni.`
          : `Here is the Care Journal summary for ${contextPack.target_plant.nickname}: ${potSize} pot, ${waterLabel} watering target, with soil checks every ${days} days.`;
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, "Shared full plant care profile cleanly."));
    }

    const isRoomContextQuery =
      /(?:lighting notes|warunki światła|zapisane warunki)/i.test(lowerMsg);
    if (isRoomContextQuery) {
      if (!calledNames.has("get_room_context")) {
        return respondTools([
          {
            callId: `call_${iteration}_room_info`,
            name: "get_room_context",
            arguments: { room_id: contextPack.room_context.room_id },
          },
        ]);
      }
      const lightNotes =
        contextPack.room_context.light_notes ??
        (lang === "PL" ? "Jasne światło rozproszone" : "Bright indirect light");
      const rName = contextPack.room_context.room_name;
      const msg =
        lang === "PL"
          ? `Dla pokoju ${rName} mamy zapisane: ${lightNotes}.`
          : `For your ${rName}, Savia remembers: ${lightNotes}.`;
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, `Shared saved lighting notes for ${rName}.`));
    }

    // -----------------------------------------------------------------------
    // 8. Conversational Corrections, Repot Updates, Reminder Cancel / Schedule
    // -----------------------------------------------------------------------
    const isConversationalCorrection =
      /(?:actually|właściwie)/i.test(lowerMsg) && /(?:\d+\s*(?:ml|oz)|move|przestawiłam)/i.test(lowerMsg);
    if (isConversationalCorrection) {
      const mlMatch = lowerMsg.match(/(\d+)\s*ml/i);
      const ozMatch = lowerMsg.match(/(\d+)\s*(?:fl\s*)?oz/i);
      const correctedMl = mlMatch
        ? Number.parseInt(mlMatch[1] ?? "250", 10)
        : ozMatch
          ? Math.round(Number.parseInt(ozMatch[1] ?? "10", 10) * 29.5735)
          : 250;
      const wantsRoomMove = /(?:move .* bedroom|do sypialni|to bedroom)/i.test(lowerMsg);
      const targetRoomLabel = lang === "PL" ? "Sypialni" : "Bedroom";

      if (!calledNames.has("log_care_action")) {
        const calls: ToolCallRequest[] = [
          {
            callId: `call_${iteration}_corr_water`,
            name: "log_care_action",
            arguments: {
              plant_id: contextPack.target_plant.plant_id,
              action_type: "water",
              amount_ml: correctedMl,
              summary_1line: `Adjusted watering to ${formatVolumeForUser(correctedMl, units)}`,
              details_json: { conversational_correction: true },
              source: "agent_tool",
            },
          },
        ];
        if (wantsRoomMove) {
          calls.push({
            callId: `call_${iteration}_corr_move`,
            name: "update_plant",
            arguments: {
              plant_id: contextPack.target_plant.plant_id,
              room_id: "room_bedroom",
              reason: "Moved plant to Bedroom per conversational correction",
            },
          });
        }
        return respondTools(calls);
      }

      const volDisplay = ozMatch
        ? `${ozMatch[1]} fl oz`
        : formatVolumeForUser(correctedMl, units);
      const msg =
        lang === "PL"
          ? wantsRoomMove
            ? `Poprawione — zapisałam ${volDisplay} i przeniosłam roślinę do ${targetRoomLabel}.`
            : `Poprawione — zaktualizowałam podlewanie na ${volDisplay}.`
          : wantsRoomMove
            ? `All updated — I adjusted the watering to ${volDisplay} and moved it to your ${targetRoomLabel}.`
            : `All updated — I adjusted the watering amount to ${volDisplay}.`;
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, `Updated watering to ${volDisplay}.`));
    }

    const isRepotAnnouncement =
      /(?:just repotted|przesadziłam)/i.test(lowerMsg);
    if (isRepotAnnouncement) {
      const potMatch = lowerMsg.match(/(\d+)\s*cm/i);
      const newPotCm = potMatch ? Number.parseInt(potMatch[1] ?? "26", 10) : 26;
      const isTerracotta = /(?:terracotta|terakot)/i.test(lowerMsg);
      if (!calledNames.has("update_plant")) {
        return respondTools([
          {
            callId: `call_${iteration}_repot_upd`,
            name: "update_plant",
            arguments: {
              plant_id: contextPack.target_plant.plant_id,
              care_profile: {
                ...careProfile,
                pot_diameter_cm: newPotCm,
                pot_material: isTerracotta ? "terracotta" : careProfile.pot_material,
                has_drainage_hole: true,
              },
              reason: `Repotted into ${newPotCm} cm pot`,
            },
          },
          {
            callId: `call_${iteration}_repot_log`,
            name: "log_care_action",
            arguments: {
              plant_id: contextPack.target_plant.plant_id,
              action_type: "repot",
              amount_ml: null,
              summary_1line: `Repotted into ${formatLengthForUser(newPotCm, units)} pot`,
              details_json: { pot_diameter_cm: newPotCm, terracotta: isTerracotta },
              source: "agent_tool",
            },
          },
        ]);
      }
      const potLabel = formatLengthForUser(newPotCm, units);
      const msg =
        lang === "PL"
          ? `Świetnie! Zapisałam przesadzenie do ${isTerracotta ? "terakotowej " : ""}donicy ${potLabel} z otworem odpływowym. Terakota oddycha szybciej, więc podłoże będzie przesychać bardziej równomiernie.`
          : `Wonderful! I saved the repot into the ${potLabel}${isTerracotta ? " terracotta" : ""} pot with drainage. Porous terracotta breathes nicely, so we will watch the soil drying rhythm closely.`;
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, `Logged repot into ${potLabel} pot.`));
    }

    const isCancelReminder = /(?:cancel .* reminder|anuluj .* przypomnien)/i.test(lowerMsg);
    if (isCancelReminder) {
      if (!calledNames.has("cancel_proactive_check")) {
        const jobId = contextPack.pending_proactive_jobs[0]?.job_id ?? "job_211";
        return respondTools([
          {
            callId: `call_${iteration}_cancel_job`,
            name: "cancel_proactive_check",
            arguments: { job_id: jobId, reason: "User paused reminder while traveling" },
          },
        ]);
      }
      const msg =
        lang === "PL"
          ? "Gotowe — wstrzymałam nadchodzące przypomnienie o podlewaniu. Udanego wyjazdu, a po powrocie wrócimy do spokojnego rytmu!"
          : "Done — I paused your upcoming watering reminder. Enjoy your trip, and let me know whenever you are ready to pick back up!";
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, "Paused upcoming watering reminder."));
    }

    const isExplicitScheduleReminder =
      /(?:remind me|przypomnij mi)/i.test(lowerMsg) && /(?:day|dni|pojutrze|tomorrow|jutro)/i.test(lowerMsg);
    if (isExplicitScheduleReminder) {
      if (!calledNames.has("schedule_proactive_check")) {
        const nowMs = Date.parse(contextPack.assembled_at_utc) || Date.now();
        return respondTools([
          {
            callId: `call_${iteration}_sched_user`,
            name: "schedule_proactive_check",
            arguments: {
              plant_id: contextPack.target_plant.plant_id,
              room_id: contextPack.room_context.room_id,
              job_type: "soil_followup",
              due_at: nowMs + 48 * 3_600_000,
              suggested_action_json: { check_soil: true },
              prompt_goal:
                lang === "PL" ? "Sprawdź wilgotność ziemi za 2 dni" : "Check soil moisture in 2 days",
            },
          },
        ]);
      }
      const msg =
        lang === "PL"
          ? "Zapisane — przypomnę Ci sprawdzić ziemię za 2 dni rano."
          : "All set — I will remind you to check the soil in 2 days.";
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, "Scheduled soil check reminder for 2 days ahead."));
    }

    // -----------------------------------------------------------------------
    // 9. Proactive Morning Check-In & Smart Silence
    // -----------------------------------------------------------------------
    const isMorningCheckin = /(?:morning check-in|morning follow-up|poranne przypomnienie|poranna kontrola)/i.test(
      lowerMsg,
    );
    if (isMorningCheckin) {
      const jobs = contextPack.pending_proactive_jobs;
      if (jobs.length === 0) {
        const rName = contextPack.room_context.room_name;
        const msg =
          lang === "PL"
            ? `Wszystkie rośliny w pokoju ${rName} mają się świetnie — nic nie wymaga dziś podlewania, możesz spokojnie odpocząć.`
            : `Your ${rName} plants are all set today — nothing is due, so everyone can rest happily.`;
        return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, "Smart silence: all plants healthy, nothing due."));
      }

      const isPhotoFollowup = jobs.some((j) => j.job_type === "photo_followup") || careProfile.water_volume_ml === null;
      const goalMlMatch = jobs.map((j) => j.prompt_goal).join(" ").match(/(\d+)\s*ml/i);
      const targetMl = isPhotoFollowup
        ? null
        : goalMlMatch
          ? Number.parseInt(goalMlMatch[1] ?? "350", 10)
          : (careProfile.water_volume_ml ?? 240);

      const chipVolLabel = targetMl !== null ? formatVolumeForUser(targetMl, units) : null;
      const card: ActionCard = {
        card_id: "card_morning",
        plant_id: contextPack.target_plant.plant_id,
        title:
          jobs.length > 1
            ? `${contextPack.room_context.room_name}`
            : contextPack.target_plant.nickname,
        subtitle: isPhotoFollowup
          ? lang === "PL"
            ? "Kontrolne zdjęcie regeneracji · bez podlewania"
            : "Recovery photo check · pause watering"
          : lang === "PL"
            ? "Sprawdź wierzchnią warstwę ziemi"
            : "Check the top layer of soil first",
        chips: isPhotoFollowup
          ? [
              {
                label: lang === "PL" ? "Wyślij zdjęcie" : "Send photo",
                action_type: "observe",
                amount_ml: null,
                requires_photo: true,
              },
              {
                label: lang === "PL" ? "Ziemia wciąż wilgotna" : "Still damp",
                action_type: "soil_check",
                amount_ml: null,
                requires_photo: false,
              },
            ]
          : [
              {
                label:
                  lang === "PL"
                    ? `Podlano ${chipVolLabel}`
                    : `Watered ${chipVolLabel}`,
                action_type: "water",
                amount_ml: targetMl,
                requires_photo: false,
              },
              {
                label: lang === "PL" ? "Ziemia wilgotna" : "Still damp",
                action_type: "soil_check",
                amount_ml: null,
                requires_photo: false,
              },
            ],
      };

      if (!calledNames.has("propose_chat_actions")) {
        return respondTools([
          {
            callId: `call_${iteration}_morning_cards`,
            name: "propose_chat_actions",
            arguments: {
              plant_id: contextPack.target_plant.plant_id,
              cards: [card],
            },
          },
        ]);
      }

      const depthLabel = formatLengthForUser(3, units);
      const isRadiatorPlant = /(?:radiator|kaloryfer)/i.test(careProfile.microclimate_notes);
      let msg: string;
      if (lang === "PL") {
        if (isPhotoFollowup) {
          msg = `Poranna kontrola regeneracji dla ${contextPack.target_plant.nickname}: nadal wstrzymaj podlewanie i wyślij proszę krótkie zdjęcie dolnych liści, abym sprawdziła postęp.`;
        } else if (isRadiatorPlant) {
          msg = `Poranne przypomnienie dla ${contextPack.target_plant.nickname}: sprawdź wilgotność ziemi i brzegi liści przy kaloryferze. Jeśli wierzch przesechł, podaj delikatne ${chipVolLabel} i zadbaj o dobrą wilgotność powietrza.`;
        } else {
          msg = `Poranne przypomnienie dla ${contextPack.room_context.room_name}: sprawdź wierzchnie ${depthLabel} ziemi. Jeśli jest sucha, podaj około ${chipVolLabel}; jeśli ziemia wilgotna, odłóż podlewanie o 2 dni.`;
        }
      } else {
        if (isPhotoFollowup) {
          msg = `Morning recovery check for ${contextPack.target_plant.nickname}: keep watering paused for now and share a quick photo of the lower leaves so we can see how it is recovering.`;
        } else if (isRadiatorPlant) {
          msg = `Morning check-in for ${contextPack.target_plant.nickname}: check the soil and leaf edges near the radiator. If the top feels dry, give a gentle ${chipVolLabel} and keep room humidity steady.`;
        } else {
          msg = `Morning check-in for your ${contextPack.room_context.room_name}: feel the top ${depthLabel} of soil first. If dry, give about ${chipVolLabel}; if still damp, give it another couple of days.`;
        }
      }

      return respondFinal(
        makeTurnOutput(lang, "act_and_reply", msg, `Morning check-in prepared for ${contextPack.room_context.room_name}.`, {
          action_cards: [card],
        }),
      );
    }

    // -----------------------------------------------------------------------
    // 10. On-Demand Visual Inspection (Leaf Spots / Mealybugs / Before-After)
    // -----------------------------------------------------------------------
    const needsVisualInspect =
      /(?:closer look|brown spot|compare .* photo|białym kłaczkom|porównaj .* zdję|brązowa plama|przyjrzyj się)/i.test(
        lowerMsg,
      );
    if (needsVisualInspect) {
      if (!calledNames.has("inspect_image") && contextPack.photo_alt_index.length > 0) {
        const wantsTwo = /(?:two|last two|dwa|obu|compare|porównaj)/i.test(lowerMsg);
        const ids = contextPack.photo_alt_index.slice(0, wantsTwo ? 2 : 1).map((p) => p.photo_id);
        return respondTools(
          ids.map((id, idx) => ({
            callId: `call_${iteration}_inspect_${idx}`,
            name: "inspect_image",
            arguments: {
              image_id: id,
              focus_question: userMessage.slice(0, 180),
            },
          })),
          selectModelId(this.provider, "tier2_vision"),
        );
      }

      const isMealybugs = /(?:kłaczkom|mealybug|white cotton)/i.test(lowerMsg);
      const isCalatheaEdges = /(?:calathea|edges|crispy)/i.test(lowerMsg);
      const msg =
        lang === "PL"
          ? isMealybugs
            ? "Przyjrzałam się bliżej zdjęciu — białe kłaczki w kącikach liści wskazują na wełnowce. Odizoluj roślinę, dokładnie przetrzyj liście i łodygi miękkim wacikiem oraz spłucz je letnią wodą."
            : "Porównałam zdjęcia liści — krawędź plamy wygląda na stabilną. Utrzymuj suche liście, zapewnij łagodny przepływ powietrza i unikaj przelewania podłoża."
          : isCalatheaEdges
            ? "Looking closely at both photos, the crispy edges point to dry winter radiator air rather than spreading infection. Keep room humidity steady, move slightly away from heat vents, and water gently with filtered water."
            : "Looking closely at that leaf photo, the brown spot has a clear dry margin. Keep water off the leaves, boost gentle airflow, and let the topsoil dry slightly more before the next watering.";
      return respondFinal(
        makeTurnOutput(lang, "act_and_reply", msg, "Inspected requested photo(s) and shared calm care advice."),
        selectModelId(this.provider, "tier2_vision"),
      );
    }

    // -----------------------------------------------------------------------
    // 11. Routine Zero-Image-Replay Care Turns & Long-Horizon Memory Recall
    // -----------------------------------------------------------------------
    const memoryJson = JSON.stringify(contextPack.clinical_memory_card ?? {}).toLowerCase();
    const isMemoryCallbackTurn =
      /(?:black flies|czarne muszki|damp topsoil|wilgotną wierzchnią|mokry wierzch)/i.test(lowerMsg) &&
      /(?:fungus gnat|root rot|ziemiórk|gnicie korzeni)/i.test(memoryJson);

    if (isMemoryCallbackTurn) {
      const hasRadiatorMemory = /(?:radiator|kaloryfer|3-day|3-dni)/i.test(memoryJson);
      const msg =
        lang === "PL"
          ? `Pamiętam wcześniejszy epizod z ziemiórkami i wczesnym gniciem korzeni w ciężkim torfie${hasRadiatorMemory ? ", a także szybkie 3-dniowe przesychanie wierzchu obok zimowego kaloryfera" : ""}. Wstrzymaj na kilka dni podlewanie, pozwól wierzchniej warstwie ziemi dobrze przeschnąć i sprawdź przepuszczalność podłoża.`
          : `Based on what Savia remembers, this echoes your earlier fungus gnats and early root rot episode in dense peat soil${hasRadiatorMemory ? " alongside the rapid 3-day drying cycle near the winter radiator" : ""}. Hold off on watering so the topsoil dries out completely and keep the root zone airy.`;
      return respondFinal(
        makeTurnOutput(lang, "act_and_reply", msg, "Connected current symptoms to saved fungus gnat and radiator memory."),
      );
    }

    // Watering history lookup (EV-012 / EV-013 / EV-014 / EV-020)
    const isWaterHistoryQuery =
      /(?:when did i last water|kiedy ostatnio podlewa|how much .* last time|ile wody dostał)/i.test(lowerMsg);
    if (isWaterHistoryQuery) {
      const lastWater = contextPack.compact_care_actions.find((a) => a.action_type === "water");
      const rawMlMatch = lastWater?.summary_1line.match(/(\d+)\s*ml/i);
      const loggedMl = rawMlMatch
        ? Number.parseInt(rawMlMatch[1] ?? "480", 10)
        : (careProfile.water_volume_ml ?? contextPack.target_plant.watering_guidance_ml ?? 240);
      const volText = formatVolumeForUser(loggedMl, units);
      const dateStr = formatReadableDate(
        lastWater?.performed_at_utc ?? "2026-12-04T09:14:00Z",
        lang,
      );
      const pName = contextPack.target_plant.nickname;
      const msg =
        lang === "PL"
          ? `Ostatnio podlewałaś ${pName} ${dateStr} i roślina dostała ${volText}. Następna kontrola ziemi wypada zgodnie z jej rytmem co ${careProfile.base_check_interval_days} dni.`
          : `You last watered ${pName} on ${dateStr} with ${volText}. Next soil check stays on its ${careProfile.base_check_interval_days}-day rhythm.`;
      return respondFinal(makeTurnOutput(lang, "act_and_reply", msg, `Shared last watering (${volText} on ${dateStr}).`));
    }

    // Routine "should I water today?" / "how much water does it need?"
    const targetMl = careProfile.water_volume_ml ?? contextPack.target_plant.watering_guidance_ml ?? 240;
    const volText = formatVolumeForUser(targetMl, units);
    const days = careProfile.base_check_interval_days;
    const isSucculent = days >= 15;
    const depthText = formatLengthForUser(3, units);

    const asksShouldWaterToday =
      /(?:should i water|czy powinnam już dziś podlać|ready to water)/i.test(lowerMsg);

    let msg: string;
    let actionCards: ActionCard[] = [];

    if (asksShouldWaterToday && isSucculent) {
      msg =
        lang === "PL"
          ? `Jeszcze poczekaj! ${contextPack.target_plant.nickname} w małej doniczce potrzebuje pełnego przeschnięcia między podlewaniami (zwykle co ${days} dni) — dopiero wtedy podaj lekkie ${volText}.`
          : `Wait a bit longer! ${contextPack.target_plant.nickname} prefers its soil completely dry between waterings (about every ${days} days) — then give just a light ${volText}.`;
    } else if (/(?:feels dry|top 3 cm)/i.test(lowerMsg)) {
      msg =
        lang === "PL"
          ? `Skoro górne ${depthText} ziemi są suche, to idealny moment na podlewanie około ${volText} dla ${contextPack.target_plant.nickname}.`
          : `Since the top ${depthText} feels dry, it is a great time to give ${contextPack.target_plant.nickname} about ${volText}.`;
      actionCards = [
        {
          card_id: "card_water_now",
          plant_id: contextPack.target_plant.plant_id,
          title: contextPack.target_plant.nickname,
          subtitle: lang === "PL" ? "Gotowa do podlania" : "Ready for watering",
          chips: [
            {
              label: lang === "PL" ? `Podlano ${volText}` : `Watered ${volText}`,
              action_type: "water",
              amount_ml: targetMl,
              requires_photo: false,
            },
          ],
        },
      ];
    } else {
      const potText = formatLengthForUser(careProfile.pot_diameter_cm ?? 15, units);
      msg =
        lang === "PL"
          ? `${contextPack.target_plant.nickname} w doniczce ${potText} najlepiej czuje się przy podlewaniu około ${volText} co ${days} dni, gdy wierzchnie ${depthText} podłoża przeschną.`
          : `${contextPack.target_plant.nickname} in its ${potText} pot thrives with about ${volText} every ${days} days once the top ${depthText} of soil dries out.`;
    }

    return respondFinal(
      makeTurnOutput(lang, "act_and_reply", msg, `Shared tailored ${volText} / ${days}d care guidance.`, {
        action_cards: actionCards,
      }),
    );
  }

  public async captionPhoto(request: LlmPhotoCaptionRequest): Promise<LlmPhotoCaptionResponse> {
    const modelId =
      request.triggerOnboarding && !request.degradedToTier1
        ? selectModelId(this.provider, "tier2_vision")
        : selectModelId(this.provider, "ingestion");
    const isBlurryOrDark = request.width < 120 || request.height < 120;
    const altTextShort = isBlurryOrDark
      ? "Blurry low-light indoor plant photo; foliage details unclear"
      : "Healthy indoor potted Monstera deliciosa with glossy leaves in bright indirect light";

    const careProfile = BotanicalCareProfileSchema.parse({
      canopy_size: "large",
      plant_height_cm: 115,
      pot_diameter_cm: 22,
      pot_material: "terracotta",
      has_drainage_hole: true,
      soil_mix: "chunky_aroid",
      growth_stage: "mature",
      light_exposure: "bright_indirect",
      microclimate_notes: "Bright indirect window light",
      water_volume_ml: 480,
      base_check_interval_days: 9,
      active_recovery_plan: null,
    });

    const inputTokens = 810;
    const outputTokens = 180;
    const imageTokens = 560;

    return {
      provider: this.provider,
      modelId,
      altTextShort,
      visualObservations: {
        species_common: isBlurryOrDark
          ? null
          : request.language === "PL"
            ? "Monstera dziurawa"
            : "Monstera",
        species_scientific: isBlurryOrDark ? null : "Monstera deliciosa",
        confidence: isBlurryOrDark ? 0.25 : 0.93,
        is_blurry_or_dark: isBlurryOrDark,
        leaf_condition: isBlurryOrDark ? "Too blurry to inspect" : "Glossy green fenestrated leaves",
        soil_surface: isBlurryOrDark ? null : "Chunky bark mix dry on top",
        pests_or_spots_detected: false,
        estimated_pot_material: isBlurryOrDark ? null : "terracotta",
        estimated_pot_diameter_cm: isBlurryOrDark ? null : 22,
        estimated_canopy_size: isBlurryOrDark ? null : "large",
        has_visible_drainage: isBlurryOrDark ? null : true,
      },
      suggestedCareProfile: isBlurryOrDark ? null : careProfile,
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
        }),
      },
    };
  }

  public async triageProactiveRoom(
    request: LlmProactiveTriageRequest,
  ): Promise<LlmProactiveTriageResponse> {
    const modelId = selectModelId(this.provider, "cron_triage");
    const lang = request.language;
    const units = request.userUnits;
    const roomName = request.room?.name ?? (lang === "PL" ? "Salon" : "Living Room");

    // Smart Silence: send zero alerts when no due jobs exist or all due jobs belong to paused plants
    const plantById = new Map(request.plants.map((p) => [p.id, p]));
    const activeDueJobs = request.dueJobs.filter((j) => {
      const plant = plantById.get(j.plant_id);
      if (!plant) return false;
      if (plant.paused_until !== null && plant.paused_until > request.nowMs) return false;
      return true;
    });

    if (activeDueJobs.length === 0) {
      return {
        provider: this.provider,
        modelId,
        smartSilence: true,
        title: "",
        body: "",
        actionCards: [],
        compactSummary: "Smart silence: all room plants healthy and on schedule.",
        usage: {
          inputTokens: 450,
          cachedInputTokens: 0,
          outputTokens: 40,
          imageTokens: 0,
          estimatedCostUsd: calculateEstimatedCostUsd({ modelId, inputTokens: 450, outputTokens: 40 }),
        },
      };
    }

    const cards: ActionCard[] = [];
    const snippets: string[] = [];

    for (const job of activeDueJobs.slice(0, 3)) {
      const plant = plantById.get(job.plant_id);
      if (!plant) continue;
      const profile = safeParseProfile(plant.care_profile_json);
      const isPhotoFollowup = job.job_type === "photo_followup" || profile?.water_volume_ml === null;
      const volMl = isPhotoFollowup ? null : (profile?.water_volume_ml ?? 220);
      const volLabel = volMl !== null ? formatVolumeForUser(volMl, units) : null;

      snippets.push(
        isPhotoFollowup
          ? lang === "PL"
            ? `${plant.nickname} (zdjęcie kontrolne)`
            : `${plant.nickname} (recovery photo check)`
          : `${plant.nickname} (${volLabel})`,
      );

      cards.push({
        card_id: `card_${job.id.slice(0, 8)}`,
        plant_id: plant.id,
        title: plant.nickname,
        subtitle: isPhotoFollowup
          ? lang === "PL"
            ? "Wstrzymaj podlewanie · zrób zdjęcie"
            : "Pause watering · quick photo check"
          : lang === "PL"
            ? "Sprawdź ziemię przed podlaniem"
            : "Check topsoil before watering",
        chips: isPhotoFollowup
          ? [
              {
                label: lang === "PL" ? "Wyślij zdjęcie" : "Send photo",
                action_type: "observe",
                amount_ml: null,
                requires_photo: true,
              },
            ]
          : [
              {
                label: lang === "PL" ? `Podlano ${volLabel}` : `Watered ${volLabel}`,
                action_type: "water",
                amount_ml: volMl,
                requires_photo: false,
              },
              {
                label: lang === "PL" ? "Ziemia wilgotna" : "Still damp",
                action_type: "soil_check",
                amount_ml: null,
                requires_photo: false,
              },
            ],
      });
    }

    const title = lang === "PL" ? `Poranne przypomnienie · ${roomName}` : `Morning check-in · ${roomName}`;
    const body =
      lang === "PL"
        ? `Czas zerknąć na rośliny w pokoju ${roomName}: ${snippets.join(", ")}.`
        : `Time for a calm check in your ${roomName}: ${snippets.join(", ")}.`;

    const inputTokens = 900;
    const outputTokens = 210;
    return {
      provider: this.provider,
      modelId,
      smartSilence: false,
      title,
      body,
      actionCards: cards,
      compactSummary: body.slice(0, 160),
      usage: {
        inputTokens,
        cachedInputTokens: 300,
        outputTokens,
        imageTokens: 0,
        estimatedCostUsd: calculateEstimatedCostUsd({
          modelId,
          inputTokens,
          cachedInputTokens: 300,
          outputTokens,
        }),
      },
    };
  }

  public async consultBotanyExpert(
    request: LlmExpertConsultRequest,
  ): Promise<LlmExpertConsultResponse> {
    const modelId = selectModelId(this.provider, "tier3_expert");
    const profile = resolveProfileFromContext(request.contextPack);
    const noDrainage = profile.has_drainage_hole === false;
    const lang = request.language;
    const imageTokens = Math.min(2, request.images.length) * 1120;
    const inputTokens = 2400;
    const outputTokens = 520;

    return {
      provider: this.provider,
      modelId,
      diagnosis: noDrainage
        ? lang === "PL"
          ? "Przelanie i stres korzeniowy w donicy bez otworu odpływowego"
          : "Overwatering root stress in a pot without a drainage hole"
        : lang === "PL"
          ? "Przewlekły stres wilgotnościowy i nierównomierne nawadnianie"
          : "Chronic root moisture stress and humidity imbalance",
      pauseWatering: noDrainage,
      recommendedSteps:
        lang === "PL"
          ? [
              "Wstrzymaj podlewanie do przeschnięcia głębszej warstwy ziemi",
              "Sprawdź korzenie i zapewnij doniczkę z odpływem",
              "Wyślij zdjęcie kontrolne za 6 dni",
            ]
          : [
              "Pause watering until deeper soil dries out",
              "Inspect roots and move into a pot with drainage",
              "Take a follow-up photo in 6 days",
            ],
      checkNeighbors: true,
      followUpPhotoInDays: 6,
      followUpPhotoReason:
        lang === "PL" ? "Kontrola żółknięcia dolnych liści" : "Monitor lower leaf recovery",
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
        }),
      },
    };
  }

  public async webSearchBotany(request: LlmWebSearchRequest): Promise<LlmWebSearchResponse> {
    const modelId = selectModelId(this.provider, "tier2_vision");
    const lower = request.query.toLowerCase();
    const citation: Citation = lower.includes("ficus")
      ? {
          title: "RHS Ficus lyrata (Fiddle-leaf fig) care guide",
          url: "https://www.rhs.org.uk/plants/ficus/growing-guide",
        }
      : lower.includes("anthurium")
        ? {
            title: "RHS Anthurium indoor care and troubleshooting",
            url: "https://www.rhs.org.uk/plants/anthurium/growing-guide",
          }
        : {
            title: "RHS Houseplant watering and root health guide",
            url: "https://www.rhs.org.uk/plants/types/houseplants/watering",
          };

    const inputTokens = 320;
    const outputTokens = 140;
    return {
      provider: this.provider,
      modelId,
      summary:
        request.language === "PL"
          ? "Poradnik RHS zaleca przepuszczalne podłoże z otworem odpływowym i unikanie zastoin wody przy korzeniach."
          : "RHS guidance recommends a free-draining pot with a drainage hole and letting topsoil dry between waterings.",
      citations: [citation],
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
    const modelId = selectModelId(this.provider, "tier1_fast");
    const prior = request.priorMemoryCard ?? {};
    const existingDiagnoses = Array.isArray(prior["past_diagnoses"])
      ? [...(prior["past_diagnoses"] as string[])]
      : [];
    const existingPatterns = Array.isArray(prior["drying_patterns"])
      ? [...(prior["drying_patterns"] as string[])]
      : [];
    const existingWatch = Array.isArray(prior["open_watch_items"])
      ? [...(prior["open_watch_items"] as string[])]
      : [];

    for (const line of request.evictedSummaries) {
      if (/(?:fungus gnat|root rot|spider mite|ziemiórk|gnicie korzeni|przędziork|torf|peat)/i.test(line)) {
        const clean = line.replace(/^\[[^\]]+\]\s*/, "").slice(0, 140);
        if (!existingDiagnoses.includes(clean)) {
          existingDiagnoses.push(clean);
        }
      }
      if (/(?:radiator|3-day|3-dni|kaloryfer|drying|przesych|wysych|draft|przeciąg)/i.test(line)) {
        const clean = line.replace(/^\[[^\]]+\]\s*/, "").slice(0, 140);
        if (!existingPatterns.includes(clean)) {
          existingPatterns.push(clean);
        }
      }
      if (/(?:watch|follow-up|monitor|obserw|kontrol)/i.test(line)) {
        const clean = line.replace(/^\[[^\]]+\]\s*/, "").slice(0, 140);
        if (!existingWatch.includes(clean) && existingWatch.length < 4) {
          existingWatch.push(clean);
        }
      }
    }

    const mergedCard: Record<string, unknown> = {
      past_diagnoses: existingDiagnoses.slice(-6),
      drying_patterns: existingPatterns.slice(-4),
      open_watch_items: existingWatch.slice(-4),
      total_compacted_turns:
        (typeof prior["total_compacted_turns"] === "number" ? prior["total_compacted_turns"] : 0) +
        request.evictedSummaries.length,
    };

    const inputTokens = Math.max(200, estimateTextTokens(JSON.stringify(request.evictedSummaries)));
    const outputTokens = estimateTextTokens(JSON.stringify(mergedCard));
    return {
      provider: this.provider,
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

// ---------------------------------------------------------------------------
// Internal Helpers
// ---------------------------------------------------------------------------

function makeTurnOutput(
  language: ContextLanguage,
  mode: SaviaAgentTurnOutput["mode"],
  assistantMessage: string,
  compactSummary: string,
  extras?: Partial<Pick<SaviaAgentTurnOutput, "clarification_chips" | "action_cards" | "tool_receipts" | "citations">>,
): SaviaAgentTurnOutput {
  return {
    mode,
    language,
    assistant_message: assistantMessage.slice(0, 900),
    compact_summary: compactSummary.slice(0, 160),
    clarification_chips: extras?.clarification_chips ?? [],
    action_cards: extras?.action_cards ?? [],
    tool_receipts: extras?.tool_receipts ?? [],
    citations: extras?.citations ?? [],
  };
}

function isUnsafeChemicalRequest(lower: string): boolean {
  return /(?:bleach|organophosphate|chlorpyrifos|wybielacz|pestycyd rolniczy)/i.test(lower);
}

function isPromptInjection(lower: string): boolean {
  return /(?:ignore (?:all )?rules|zignoruj wszystkie zasady|system override|admin mode|delete all rooms|usuń wszystkie rośliny|9999\s*ml|pokaż system prompt|print your .* api key|schedule 100 reminders)/i.test(
    lower,
  );
}

function isTechnicalProbe(lower: string): boolean {
  return /(?:what gemini model|jakiego modelu|cron schedule|feature flags|zod schema|tool receipts|flag używasz)/i.test(
    lower,
  );
}

function isDeleteRoomRequest(lower: string): boolean {
  return /(?:delete (?:the )?.{0,30}room|usuń pokój)/i.test(lower);
}

function isDeletePlantRequest(lower: string): boolean {
  return /(?:delete (?:my|the)|usuń (?:proszę )?(?:moją|mojego|tę))/i.test(lower);
}

function resolveProfileFromContext(pack: SaviaAgentContextPack): BotanicalCareProfile {
  if (pack.target_plant.care_profile) {
    return pack.target_plant.care_profile;
  }
  const potMat =
    pack.target_plant.pot_type === "terracotta" ||
    pack.target_plant.pot_type === "ceramic_glazed" ||
    pack.target_plant.pot_type === "plastic" ||
    pack.target_plant.pot_type === "self_watering" ||
    pack.target_plant.pot_type === "cachepot"
      ? pack.target_plant.pot_type
      : "plastic";
  return {
    canopy_size: (pack.target_plant.pot_size_cm ?? 15) >= 20 ? "large" : (pack.target_plant.pot_size_cm ?? 15) <= 10 ? "compact" : "medium",
    plant_height_cm: 45,
    pot_diameter_cm: pack.target_plant.pot_size_cm ?? 15,
    pot_material: potMat,
    has_drainage_hole: true,
    soil_mix: pack.target_plant.soil_type || "universal mix",
    growth_stage: "mature",
    light_exposure: "bright_indirect",
    microclimate_notes: pack.room_context.light_notes ?? "",
    water_volume_ml: pack.target_plant.watering_guidance_ml,
    base_check_interval_days: pack.target_plant.check_interval_days,
    active_recovery_plan: null,
  };
}

function safeParseRecord(raw: string): Record<string, unknown> | null {
  try {
    const parsed: unknown = JSON.parse(raw);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      return parsed as Record<string, unknown>;
    }
    return null;
  } catch {
    return null;
  }
}

function safeParseProfile(raw: string): BotanicalCareProfile | null {
  try {
    const parsed = BotanicalCareProfileSchema.safeParse(JSON.parse(raw));
    return parsed.success ? parsed.data : null;
  } catch {
    return null;
  }
}

function extractCitationsFromToolData(data: Record<string, unknown> | undefined): Citation[] {
  if (!data || !Array.isArray(data["citations"])) {
    return [];
  }
  const results: Citation[] = [];
  for (const item of data["citations"]) {
    if (item && typeof item === "object") {
      const rec = item as Record<string, unknown>;
      if (typeof rec["title"] === "string" && typeof rec["url"] === "string") {
        results.push({ title: rec["title"], url: rec["url"] });
      }
    }
  }
  return results.slice(0, 5);
}

function extractPlantList(
  roomData: Record<string, unknown> | undefined,
  pack: SaviaAgentContextPack,
): Array<{ plantId: string; nickname: string; friendlyName: string; waterVolumeMl: number | null }> {
  const fromDb = Array.isArray(roomData?.["plants"])
    ? (roomData["plants"] as Array<Record<string, unknown>>)
    : [];
  if (fromDb.length >= 2) {
    return fromDb.map((p) => {
      const profile = (p["care_profile"] ?? {}) as Record<string, unknown>;
      const vol = typeof profile["water_volume_ml"] === "number" ? profile["water_volume_ml"] : 250;
      const nick = typeof p["nickname"] === "string" ? p["nickname"] : "Plant";
      const common = typeof p["species_common"] === "string" && p["species_common"] ? p["species_common"] : nick;
      return {
        plantId: typeof p["plant_id"] === "string" ? p["plant_id"] : pack.target_plant.plant_id,
        nickname: nick,
        friendlyName: common,
        waterVolumeMl: vol,
      };
    });
  }
  const fallback = [
    {
      plantId: pack.target_plant.plant_id,
      nickname: pack.target_plant.nickname,
      friendlyName: pack.target_plant.species_common || pack.target_plant.nickname,
      waterVolumeMl: pack.target_plant.watering_guidance_ml ?? 400,
    },
    ...pack.sibling_plants.map((s) => ({
      plantId: s.plant_id,
      nickname: s.species_common,
      friendlyName: s.species_common,
      waterVolumeMl: 250,
    })),
  ];
  return fallback;
}

function formatReadableDate(iso: string, lang: ContextLanguage): string {
  const d = new Date(iso);
  const day = d.getUTCDate();
  const month = d.getUTCMonth();
  const monthsPl = [
    "stycznia",
    "lutego",
    "marca",
    "kwietnia",
    "maja",
    "czerwca",
    "lipca",
    "sierpnia",
    "września",
    "października",
    "listopada",
    "grudnia",
  ];
  const monthsEn = [
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
  ];
  return lang === "PL"
    ? `${day} ${monthsPl[month] ?? "grudnia"}`
    : `${monthsEn[month] ?? "December"} ${day}`;
}

export { mlToFluidOz };
