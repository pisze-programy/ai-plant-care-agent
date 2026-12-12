import CoreDomain
import Foundation

extension MockAPIClient {
    func handleSinglePlantAdvice(
        request: ChatTurnRequest,
        plant: PlantRecord,
        normalizedText: String,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        if MockBotanicalParser.isPestOrContagionQuery(normalizedText) {
            return makePestContagionResponse(
                request: request,
                plant: plant,
                normalizedText: normalizedText,
                language: language,
                unit: unit
            )
        }
        if MockBotanicalParser.isCalatheaOrRadiatorQuery(normalizedText, plant: plant) {
            return makeCalatheaRadiatorResponse(
                request: request,
                plant: plant,
                normalizedText: normalizedText,
                language: language,
                unit: unit
            )
        }
        if MockBotanicalParser.isSymptomQuery(normalizedText) {
            if request.attachedPhotoIds.isEmpty && plant.careProfile?.hasDrainageHole == nil {
                return makeClarifyingSymptomResponse(request: request, plant: plant, language: language)
            }
            return makeRecoveryDiagnosisResponse(request: request, plant: plant, language: language, unit: unit)
        }
        if MockBotanicalParser.isSucculent(plant) {
            return makeSucculentAdviceResponse(request: request, plant: plant, language: language, unit: unit)
        }
        return makeProfileRoutineAdviceResponse(request: request, plant: plant, language: language, unit: unit)
    }

    private func makePestContagionResponse(
        request: ChatTurnRequest,
        plant: PlantRecord,
        normalizedText: String,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let nowMs = currentEpochMs()
        let isFungusGnat = normalizedText.contains("gnat")
            || normalizedText.contains("flies")
            || normalizedText.contains("ziemiór")
            || normalizedText.contains("muszki")

        let title: String
        let steps: [DiagnosisStep]
        if isFungusGnat {
            title = language == .pl ? "Ziemiórki i zbyt wilgotne podłoże" : "Fungus gnats from damp topsoil"
            steps = language == .pl
                ? [
                    DiagnosisStep(id: "p1", title: "Wstrzymaj podlewanie aż wierzchnia warstwa ziemi wyschnie"),
                    DiagnosisStep(id: "p2", title: "Odsuń doniczkę od sąsiednich roślin i ustaw żółty lep"),
                    DiagnosisStep(id: "p3", title: "Sprawdź ziemię u sąsiednich roślin w tym samym pokoju")
                ]
                : [
                    DiagnosisStep(id: "p1", title: "Pause watering until the upper soil dries out completely"),
                    DiagnosisStep(id: "p2", title: "Isolate this pot from nearby plants and add yellow sticky traps"),
                    DiagnosisStep(id: "p3", title: "Check soil surfaces on neighboring plants in the same room")
                ]
        } else {
            title = language == .pl ? "Możliwe szkodniki — szybka izolacja" : "Possible pests — isolate right away"
            steps = language == .pl
                ? [
                    DiagnosisStep(id: "p1", title: "Natychmiast odizoluj roślinę od pozostałych w pokoju"),
                    DiagnosisStep(id: "p2", title: "Przetrzyj spód liści delikatnym roztworem mydła potasowego"),
                    DiagnosisStep(id: "p3", title: "Obejrzyj sąsiednie rośliny i wyślij zdjęcie za 5 dni")
                ]
                : [
                    DiagnosisStep(id: "p1", title: "Isolate this plant from neighboring pots immediately"),
                    DiagnosisStep(id: "p2", title: "Wipe leaf undersides thoroughly with gentle insecticidal soap"),
                    DiagnosisStep(id: "p3", title: "Inspect nearby plants and share a follow-up photo in 5 days")
                ]
        }

        let neighborWarning = language == .pl
            ? "Uwaga na sąsiednie rośliny: odizoluj \(plant.nickname) i sprawdź pozostałe doniczki."
            : "Watch nearby plants: keep \(plant.nickname) isolated and inspect neighboring pots in the room."

        var updatedPlant = plant
        var profile = plant.careProfile ?? BotanicalCareProfile()
        profile.waterVolumeMl = nil
        profile.growthStage = .recovering
        let photoReason = language == .pl
            ? "Kontrola liści i podłoża po 5 dniach"
            : "Check leaves and soil in 5 days"
        profile.activeRecoveryPlan = ActiveRecoveryPlan(
            issue: title,
            steps: steps.map(\.title),
            nextReviewAtUTC: "2026-12-16T08:30:00Z",
            photoCheckReason: photoReason
        )
        updatedPlant.careProfile = profile
        updatedPlant.healthStatus = .watch
        updatedPlant.nextCheckAt = nowMs + 5 * 86_400_000
        updatedPlant.updatedAt = nowMs
        plants[updatedPlant.id] = updatedPlant

        let zeroVolume = unit.formatVolume(ml: 0, language: language)
        let card = ActionCard(
            id: "card-pest-\(plant.id)",
            kind: .diagnosisPlan,
            title: title,
            subtitle: language == .pl
                ? "Podlewanie tymczasowo wstrzymane (\(zeroVolume)) na czas kuracji."
                : "Watering is paused (\(zeroVolume)) while the pot recovers.",
            roomReassurance: neighborWarning,
            steps: steps
        )
        let reply = language == .pl
            ? "Świetna czujność! Wstrzymałam podlewanie dla \(plant.nickname) "
                + "i przygotowałam plan ochrony sąsiednich roślin."
            : "Good catch! I paused watering for \(plant.nickname) "
                + "and put together a calm isolation and recovery plan."

        return makeChatResponse(
            threadId: request.threadId ?? "thread-\(plant.id)",
            content: reply,
            actionCards: [card],
            updatedPlants: [updatedPlant]
        )
    }

    private func makeCalatheaRadiatorResponse(
        request: ChatTurnRequest,
        plant: PlantRecord,
        normalizedText: String,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let fallback = BotanicalCareProfile(
            potDiameterCm: 16,
            potMaterial: .plastic,
            waterVolumeMl: 180,
            baseCheckIntervalDays: 5
        )
        let profile = plant.careProfile ?? fallback
        let diameter = profile.potDiameterCm ?? 16
        let computedMl = profile.waterVolumeMl ?? max(120, min(320, diameter * 11))
        let formattedVolume = unit.formatVolume(ml: computedMl, language: language)
        let mentionsEdges = normalizedText.contains("brown")
            || normalizedText.contains("crispy")
            || normalizedText.contains("brązow")
            || normalizedText.contains("suche brzegi")
        let extraNote: String
        if mentionsEdges {
            extraNote = language == .pl
                ? " Zwijające się brzegi to typowa reakcja na suche powietrze."
                : " Crispy edges are a classic reaction to dry radiator air."
        } else {
            extraNote = ""
        }

        let reply = language == .pl
            ? "Kalatea bardzo nie lubi suchego powietrza znad grzejnika.\(extraNote) "
                + "Odsuń doniczkę od źródła ciepła i utrzymuj lekko wilgotne podłoże — "
                + "około \(formattedVolume) co \(profile.baseCheckIntervalDays) dni."
            : "Calathea is sensitive to dry winter air from radiators.\(extraNote) "
                + "Move the pot away from direct heat and keep the mix evenly moist with about "
                + "\(formattedVolume) every \(profile.baseCheckIntervalDays) days."

        return makeChatResponse(threadId: request.threadId ?? "thread-\(plant.id)", content: reply)
    }

    private func makeClarifyingSymptomResponse(
        request: ChatTurnRequest,
        plant: PlantRecord,
        language: AppLanguage
    ) -> ChatTurnResponse {
        let reply = language == .pl
            ? "Chętnie pomogę z \(plant.nickname), ale potrzebuję dwóch krótkich informacji: "
                + "czy doniczka ma otwór odpływowy i czy ziemia głębiej jest wilgotna? "
                + "Możesz też wysłać wyraźne zdjęcie liści."
            : "I would love to help with your \(plant.nickname) — before we adjust care, "
                + "does the pot have a drainage hole, and does the soil feel damp below the surface? "
                + "A quick photo of the leaves also helps."

        let chips = [
            ActionChip(
                id: "clar-damp",
                title: language == .pl ? "Ziemia wilgotna" : "Still damp",
                kind: .soilStillDamp,
                plantId: plant.id
            ),
            ActionChip(
                id: "clar-dry",
                title: language == .pl ? "Ziemia sucha" : "Soil feels dry",
                kind: .soilDry,
                plantId: plant.id
            )
        ]
        return makeChatResponse(threadId: request.threadId ?? "thread-\(plant.id)", content: reply, quickChips: chips)
    }

    private func makeRecoveryDiagnosisResponse(
        request: ChatTurnRequest,
        plant: PlantRecord,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let depth = unit.formatDepth(cm: 5.0, language: language)
        let comparison: PhotoComparisonPayload? = !request.attachedPhotoIds.isEmpty
            ? PhotoComparisonPayload(
                title: language == .pl ? "\(plant.nickname) · Poprzednio → Dziś" : "\(plant.nickname) · Earlier → Today",
                earlierPhotoId: plant.primaryPhotoId ?? "photo-ficus-nov28",
                recentPhotoId: request.attachedPhotoIds.first ?? "photo-ficus-today",
                earlierLabel: language == .pl ? "Wcześniej" : "Earlier",
                recentLabel: language == .pl ? "Dziś" : "Today",
                observationNote: language == .pl
                    ? "Dolne liście mają miękkie brązowe plamy przy wilgotnym podłożu."
                    : "Lower leaves show soft brown blotches while soil remains damp."
            )
            : nil

        let hasNoDrainage = plant.careProfile?.hasDrainageHole == false
        let step2Title: String
        if hasNoDrainage {
            step2Title = language == .pl
                ? "Sprawdź korzenie i przesadź roślinę do doniczki z otworami odpływowymi"
                : "Check the roots and repot into a pot with drainage holes"
        } else {
            step2Title = language == .pl
                ? "Wylej nadmiar wody z podstawki i osłonki"
                : "Empty any standing water from the cachepot saucer"
        }

        let clearGlass = unit == .imperial ? "12 in" : "30 cm"
        let card = ActionCard(
            id: "card-diagnosis-\(plant.id)",
            kind: .diagnosisPlan,
            title: language == .pl ? "Zbyt wilgotna ziemia i zimowe światło" : "Too much moisture & winter light",
            subtitle: language == .pl
                ? "Korzenie potrzebują teraz powietrza przed kolejnym podlaniem."
                : "The roots need a dry pause and brighter winter light to recover.",
            steps: [
                DiagnosisStep(
                    id: "step-1",
                    title: language == .pl
                        ? "Wstrzymaj podlewanie aż górne \(depth) ziemi całkowicie przeschnie"
                        : "Pause watering until the top \(depth) of soil feels completely dry"
                ),
                DiagnosisStep(
                    id: "step-2",
                    title: step2Title
                ),
                DiagnosisStep(
                    id: "step-3",
                    title: language == .pl
                        ? "Przenieś doniczkę w jaśniejsze, rozproszone światło, "
                            + "zachowując co najmniej \(clearGlass) odstępu od zimnej szyby i przeciągów"
                        : "Move into brighter indirect light, "
                            + "staying at least \(clearGlass) clear of cold winter glass and drafts"
                )
            ],
            sourceAttribution: language == .pl ? "Wskazówki potwierdzone przez RHS" : "Care notes verified with RHS",
            comparison: comparison
        )

        let reply: String
        if comparison != nil {
            reply = language == .pl
                ? "Porównałam nowe zdjęcie z poprzednim. "
                    + "Wygląda to na zbyt długo wilgotną ziemię przy krótszym zimowym dniu."
                : "I compared your new photo with the earlier one. "
                    + "This points to lingering soil moisture in softer winter light."
        } else {
            reply = language == .pl
                ? "Objawy u \(plant.nickname) wskazują na zbyt długo wilgotną ziemię "
                    + "przy słabszym zimowym świetle. Oto spokojny plan."
                : "These signs on your \(plant.nickname) point to lingering soil moisture "
                    + "in softer winter light. Here is a calm recovery plan."
        }

        return makeChatResponse(threadId: request.threadId ?? "thread-\(plant.id)", content: reply, actionCards: [card])
    }

    private func makeSucculentAdviceResponse(
        request: ChatTurnRequest,
        plant: PlantRecord,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let nowMs = currentEpochMs()
        let fallback = BotanicalCareProfile(potMaterial: .terracotta, waterVolumeMl: 45, baseCheckIntervalDays: 16)
        let profile = plant.careProfile ?? fallback
        let volumeMl = profile.waterVolumeMl ?? 45
        let formattedVolume = unit.formatVolume(ml: volumeMl, language: language)
        let potPhrase = MockBotanicalParser.localizedPotPhrase(profile.potMaterial, language: language)

        let wasWateredToday = plant.lastWateredAt.map { nowMs - $0 < 86_400_000 } ?? false
        if wasWateredToday {
            let days = profile.baseCheckIntervalDays
            let reply = language == .pl
                ? "Podlewanie dla \(plant.nickname) zostało już dziś zapisane. "
                    + "Pozwól podłożu całkiem wyschnąć — odezwę się za \(days) dni."
                : "Watering for your \(plant.nickname) is already logged today. "
                    + "Let the soil dry completely — I will check back in \(days) days."
            let chips = makePostWateringFollowUpChips(plantId: plant.id, intervalDays: days, language: language)
            return makeChatResponse(threadId: request.threadId ?? "thread-\(plant.id)", content: reply, quickChips: chips)
        }

        let reply = language == .pl
            ? "Twoja kompaktowa \(plant.nickname) w \(potPhrase) potrzebuje bardzo oszczędnego podlewania — "
                + "około \(formattedVolume) co \(profile.baseCheckIntervalDays) dni, "
                + "dopiero gdy cała ziemia w doniczce całkiem wyschnie."
            : "Your compact \(plant.nickname) in a \(potPhrase) prefers very light watering — "
                + "about \(formattedVolume) every \(profile.baseCheckIntervalDays) days "
                + "only once the entire pot dries completely."

        let chips = makeStandardWaterChips(
            plantId: plant.id,
            volumeMl: volumeMl,
            formattedVolume: formattedVolume,
            language: language
        )
        return makeChatResponse(threadId: request.threadId ?? "thread-\(plant.id)", content: reply, quickChips: chips)
    }

    private func makeProfileRoutineAdviceResponse(
        request: ChatTurnRequest,
        plant: PlantRecord,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let nowMs = currentEpochMs()
        let profile = plant.careProfile ?? BotanicalCareProfile()
        let isPausedForRecovery = plant.healthStatus == .watch
            || plant.healthStatus == .urgent
            || profile.activeRecoveryPlan != nil
            || profile.waterVolumeMl == nil
            || (plant.pausedUntil.map { $0 > nowMs } ?? false)

        if isPausedForRecovery {
            let reply = language == .pl
                ? "Podlewanie dla \(plant.nickname) jest obecnie wstrzymane podczas regeneracji. "
                    + "Sprawdź proszę wilgotność ziemi zanim podlejesz."
                : "Watering is currently paused for your \(plant.nickname) while it recovers. "
                    + "Let us check the soil moisture before adding any water."
            return makeChatResponse(threadId: request.threadId ?? "thread-\(plant.id)", content: reply)
        }

        let intervalDays = profile.baseCheckIntervalDays
        let wasWateredToday = plant.lastWateredAt.map { nowMs - $0 < 86_400_000 } ?? false
        let mentionsNewLeaf = isNewLeafTurn(request.message.lowercased())

        if wasWateredToday {
            return makeWateredTodayAdviceResponse(
                request: request,
                plant: plant,
                intervalDays: intervalDays,
                mentionsNewLeaf: mentionsNewLeaf,
                language: language
            )
        }

        let volumeMl = profile.waterVolumeMl ?? 220
        let formattedVolume = unit.formatVolume(ml: volumeMl, language: language)
        let checkDepth = unit.formatDepth(cm: 3.0, language: language)
        let canopyLabel = MockBotanicalParser.localizedCanopyAdjective(profile.canopySize, language: language)
        let potPhrase = MockBotanicalParser.localizedPotPhrase(profile.potMaterial, language: language)

        let reply: String
        if !request.attachedPhotoIds.isEmpty && mentionsNewLeaf {
            reply = newLeafReplyText(plant: plant, intervalDays: intervalDays, language: language)
        } else {
            reply = language == .pl
                ? "Twoja \(canopyLabel) \(plant.nickname) w \(potPhrase) chętnie przyjmie dziś około \(formattedVolume) wody, "
                    + "jeśli górne \(checkDepth) ziemi jest już suche w dotyku. Kolejne przypomnienie ustawiłam za "
                    + "\(intervalDays) dni."
                : "Your \(canopyLabel) \(plant.nickname) in a \(potPhrase) is ready for about \(formattedVolume) today "
                    + "if the top \(checkDepth) of soil feels dry. I will check back in \(intervalDays) days."
        }

        let auditId = "audit-\(UUID().uuidString.lowercased())"
        audits[auditId] = AuditEntry(auditId: auditId, actionId: nil, previousPlant: plant, language: language, undone: false)
        let chips = makeStandardWaterChips(
            plantId: plant.id,
            volumeMl: volumeMl,
            formattedVolume: formattedVolume,
            language: language
        )
        let quietText = language == .pl
            ? "Przypomnienie: za \(intervalDays) dni"
            : "Reminder set · in \(intervalDays) days"

        return makeChatResponse(
            threadId: request.threadId ?? "thread-\(plant.id)",
            content: reply,
            quickChips: chips,
            quietChanges: [QuietChangeReference(auditId: auditId, summaryText: quietText, plantId: plant.id)]
        )
    }

    private func makeWateredTodayAdviceResponse(
        request: ChatTurnRequest,
        plant: PlantRecord,
        intervalDays: Int,
        mentionsNewLeaf: Bool,
        language: AppLanguage
    ) -> ChatTurnResponse {
        let reply: String
        if !request.attachedPhotoIds.isEmpty || mentionsNewLeaf {
            reply = newLeafReplyText(plant: plant, intervalDays: intervalDays, language: language)
        } else {
            reply = language == .pl
                ? "Podlewanie dla \(plant.nickname) zostało już dziś zapisane. Ziemia ma teraz "
                    + "wystarczająco wilgoci — przypomnę o kolejnym sprawdzeniu za \(intervalDays) dni."
                : "Watering for your \(plant.nickname) is already logged today. The soil has plenty "
                    + "of moisture for now — I will check back in \(intervalDays) days."
        }
        let chips = makePostWateringFollowUpChips(plantId: plant.id, intervalDays: intervalDays, language: language)
        return makeChatResponse(threadId: request.threadId ?? "thread-\(plant.id)", content: reply, quickChips: chips)
    }

    private func isNewLeafTurn(_ lowered: String) -> Bool {
        lowered.contains("new leaf")
            || lowered.contains("unfurl")
            || lowered.contains("nowy liść")
            || lowered.contains("nowy lisc")
            || lowered.contains("rozwija")
    }

    private func newLeafReplyText(plant: PlantRecord, intervalDays: Int, language: AppLanguage) -> String {
        let plantAccusative = plant.nickname.lowercased() == "monstera" ? "Monsterę" : plant.nickname
        return language == .pl
            ? "Ten nowy liść wygląda pięknie i zdrowo. Postaw \(plantAccusative) w łagodnym "
                + "porannym świetle, aż liść całkiem się rozwinie — odezwę się za \(intervalDays) dni."
            : "That new leaf looks bright and healthy. Keep your \(plant.nickname) in gentle "
                + "morning light while it unfurls — I will check back in \(intervalDays) days."
    }
}
