import CoreDomain
import Foundation

extension MockAPIClient {
    func handleChatTurn(_ request: ChatTurnRequest) -> ChatTurnResponse {
        let normalized = request.message.lowercased()
        let language = request.language
        let unit = request.measurementUnit

        if isRoomWideWatering(normalized) {
            return handleRoomWideWatering(request: request, language: language, unit: unit)
        }
        if let correctedMl = extractVolumeCorrectionMl(normalized) {
            return handleConversationalCorrection(
                request: request,
                correctedMl: correctedMl,
                language: language,
                unit: unit
            )
        }

        let targetPlant = resolveTargetPlant(request: request, normalizedText: normalized)
        return handleSinglePlantAdvice(
            request: request,
            plant: targetPlant,
            normalizedText: normalized,
            language: language,
            unit: unit
        )
    }

    private func handleRoomWideWatering(
        request: ChatTurnRequest,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let nowMs = currentEpochMs()
        let targetRoomId = request.roomId ?? MockBotanicalSeed.livingRoomId
        let roomName = localizedRoomName(roomId: targetRoomId, language: language)
        let matchingPlants = plants.values
            .filter { $0.roomId == targetRoomId && $0.deletedAt == nil }
            .sorted { $0.nickname < $1.nickname }

        var logged: [CareActionRecord] = []
        var updated: [PlantRecord] = []
        var quietChanges: [QuietChangeReference] = []

        for var plant in matchingPlants {
            let before = plant
            let volumeMl = plant.careProfile?.waterVolumeMl ?? 250
            let formattedVolume = unit.formatVolume(ml: volumeMl, language: language)
            let actionId = "care-\(UUID().uuidString.lowercased())"
            let summary = language == .pl ? "Podlano \(formattedVolume)" : "Watered \(formattedVolume)"

            let action = CareActionRecord(
                id: actionId,
                userId: user.id,
                plantId: plant.id,
                roomId: targetRoomId,
                actionType: .water,
                amountMl: volumeMl,
                summary1Line: summary,
                source: .agentTool,
                performedAt: nowMs,
                updatedAt: nowMs
            )
            careActions.insert(action, at: 0)
            lastLoggedActionIdByPlant[plant.id] = actionId
            logged.append(action)

            let intervalDays = Int64(plant.careProfile?.baseCheckIntervalDays ?? 8)
            plant.lastWateredAt = nowMs
            plant.nextCheckAt = nowMs + intervalDays * 86_400_000
            if plant.healthStatus == .actionNeeded {
                plant.healthStatus = .healthy
            }
            plant.updatedAt = nowMs
            plants[plant.id] = plant
            updated.append(plant)

            let auditId = "audit-\(UUID().uuidString.lowercased())"
            audits[auditId] = AuditEntry(
                auditId: auditId,
                actionId: actionId,
                previousPlant: before,
                language: language,
                undone: false
            )
            quietChanges.append(
                QuietChangeReference(
                    auditId: auditId,
                    summaryText: "\(plant.nickname) · \(summary)",
                    plantId: plant.id
                )
            )
        }

        let replyText = language == .pl
            ? "Gotowe! Zapisałam podlewanie dla wszystkich roślin (\(updated.count)) w pokoju \(roomName). "
                + "Sprawdzę ziemię w każdej doniczce zgodnie z jej własnym rytmem."
            : "All logged! I recorded watering for all \(updated.count) plants in your \(roomName). "
                + "Each plant now has its own next check-in."

        return makeChatResponse(
            threadId: request.threadId ?? "thread-\(targetRoomId)",
            content: replyText,
            quietChanges: quietChanges,
            updatedPlants: updated,
            loggedActions: logged
        )
    }

    private func handleConversationalCorrection(
        request: ChatTurnRequest,
        correctedMl: Int,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let nowMs = currentEpochMs()
        let plant = resolveTargetPlant(request: request, normalizedText: request.message.lowercased())
        let formattedVolume = unit.formatVolume(ml: correctedMl, language: language)
        let summary = language == .pl ? "Podlano \(formattedVolume)" : "Watered \(formattedVolume)"

        if let lastId = lastLoggedActionIdByPlant[plant.id],
           let idx = careActions.firstIndex(where: { $0.id == lastId }) {
            careActions[idx].amountMl = correctedMl
            careActions[idx].summary1Line = summary
            careActions[idx].updatedAt = nowMs
        } else {
            let action = CareActionRecord(
                id: "care-\(UUID().uuidString.lowercased())",
                userId: user.id,
                plantId: plant.id,
                roomId: plant.roomId,
                actionType: .water,
                amountMl: correctedMl,
                summary1Line: summary,
                source: .agentTool,
                performedAt: nowMs,
                updatedAt: nowMs
            )
            careActions.insert(action, at: 0)
            lastLoggedActionIdByPlant[plant.id] = action.id
        }

        let auditId = "audit-\(UUID().uuidString.lowercased())"
        audits[auditId] = AuditEntry(
            auditId: auditId,
            actionId: lastLoggedActionIdByPlant[plant.id],
            previousPlant: plant,
            language: language,
            undone: false
        )

        let replyText = language == .pl
            ? "Jasne, poprawiłam ostatnie podlewanie dla \(plant.nickname) na \(formattedVolume)."
            : "Updated! I adjusted the last watering for your \(plant.nickname) to \(formattedVolume)."

        return makeChatResponse(
            threadId: request.threadId ?? "thread-\(plant.id)",
            content: replyText,
            quietChanges: [
                QuietChangeReference(
                    auditId: auditId,
                    summaryText: "\(plant.nickname) · \(summary)",
                    plantId: plant.id
                )
            ],
            updatedPlants: [plant]
        )
    }

    private func handleSinglePlantAdvice(
        request: ChatTurnRequest,
        plant: PlantRecord,
        normalizedText: String,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        if shouldTriggerFicusDiagnosis(plant: plant, normalizedText: normalizedText) {
            return makeFicusDiagnosisResponse(request: request, plant: plant, language: language, unit: unit)
        }
        if plant.id == MockBotanicalSeed.succulentId {
            return makeSucculentAdviceResponse(request: request, plant: plant, language: language, unit: unit)
        }
        return makeMonsteraAdviceResponse(request: request, plant: plant, language: language, unit: unit)
    }

    private func makeSucculentAdviceResponse(
        request: ChatTurnRequest,
        plant: PlantRecord,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let profile = plant.careProfile ?? BotanicalCareProfile(waterVolumeMl: 45, baseCheckIntervalDays: 16)
        let volumeMl = profile.waterVolumeMl ?? 45
        let formattedVolume = unit.formatVolume(ml: volumeMl, language: language)
        let reply = language == .pl
            ? "Twoja mała \(plant.nickname) w glinianej terakotowej doniczce potrzebuje bardzo oszczędnego podlewania — "
                + "około \(formattedVolume) co \(profile.baseCheckIntervalDays) dni, dopiero gdy podłoże jest całkiem suche."
            : "Your compact \(plant.nickname) in breathable terracotta prefers very light watering — "
                + "about \(formattedVolume) every \(profile.baseCheckIntervalDays) days once the gritty mix is bone dry."
        let chips = makeStandardWaterChips(
            plantId: plant.id,
            volumeMl: volumeMl,
            formattedVolume: formattedVolume,
            language: language,
            includePhotoChip: false
        )
        return makeChatResponse(threadId: request.threadId ?? "thread-\(plant.id)", content: reply, quickChips: chips)
    }

    private func makeMonsteraAdviceResponse(
        request: ChatTurnRequest,
        plant: PlantRecord,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let profile = plant.careProfile ?? BotanicalCareProfile(waterVolumeMl: 500, baseCheckIntervalDays: 8)
        let volumeMl = profile.waterVolumeMl ?? 500
        let formattedVolume = unit.formatVolume(ml: volumeMl, language: language)
        let checkDepth = unit.formatDepth(cm: 3.0, language: language)

        let reply = language == .pl
            ? "Twoja duża \(plant.nickname) chętnie przyjmie dziś około \(formattedVolume) wody, "
                + "jeśli górne \(checkDepth) ziemi jest już suche w dotyku. Kolejne przypomnienie ustawiłam za "
                + "\(profile.baseCheckIntervalDays) dni."
            : "Your floor \(plant.nickname) is ready for about \(formattedVolume) today if the top \(checkDepth) "
                + "of chunky mix feels dry. I will check back in \(profile.baseCheckIntervalDays) days."

        let auditId = "audit-\(UUID().uuidString.lowercased())"
        audits[auditId] = AuditEntry(
            auditId: auditId,
            actionId: nil,
            previousPlant: plant,
            language: language,
            undone: false
        )
        let chips = makeStandardWaterChips(
            plantId: plant.id,
            volumeMl: volumeMl,
            formattedVolume: formattedVolume,
            language: language,
            includePhotoChip: true
        )
        let quietText = language == .pl
            ? "Przypomnienie: za \(profile.baseCheckIntervalDays) dni"
            : "Reminder set · in \(profile.baseCheckIntervalDays) days"

        return makeChatResponse(
            threadId: request.threadId ?? "thread-\(plant.id)",
            content: reply,
            quickChips: chips,
            quietChanges: [QuietChangeReference(auditId: auditId, summaryText: quietText, plantId: plant.id)]
        )
    }

    private func makeFicusDiagnosisResponse(
        request: ChatTurnRequest,
        plant: PlantRecord,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let depth = unit.formatDepth(cm: 5.0, language: language)
        let comparison = PhotoComparisonPayload(
            title: language == .pl ? "Twój Fikus · 28 lis → Dziś" : "Your Ficus · Nov 28 → Today",
            earlierPhotoId: "photo-ficus-nov28",
            recentPhotoId: "photo-ficus-today",
            earlierLabel: language == .pl ? "28 lis" : "Nov 28",
            recentLabel: language == .pl ? "Dziś" : "Today",
            observationNote: language == .pl
                ? "Dolne liście mają miękkie brązowe plamy przy wilgotnym podłożu."
                : "Lower leaves show soft brown blotches while soil remains damp."
        )

        let diagnosisCard = ActionCard(
            id: "card-diagnosis-\(plant.id)",
            kind: .diagnosisPlan,
            title: language == .pl ? "Zbyt wilgotna ziemia i zimowe światło" : "Too much moisture & winter light",
            subtitle: language == .pl
                ? "Korzenie potrzebują teraz powietrza przed kolejnym podlaniem."
                : "The roots need a dry pause and brighter winter light to recover.",
            roomReassurance: language == .pl
                ? "Twoja Monstera i Epipremnum w Salonie wyglądają zdrowo — to dotyczy tylko Fikusa."
                : "Your Monstera and Golden Pothos in the Living Room look happy — this is only affecting your Ficus.",
            steps: [
                DiagnosisStep(
                    id: "step-1",
                    title: language == .pl
                        ? "Wstrzymaj podlewanie aż górne \(depth) ziemi całkowicie przeschnie"
                        : "Pause watering until the top \(depth) of soil feels completely dry"
                ),
                DiagnosisStep(
                    id: "step-2",
                    title: language == .pl
                        ? "Wylej nadmiar wody z podstawki i osłonki"
                        : "Empty any standing water from the cachepot saucer"
                ),
                DiagnosisStep(
                    id: "step-3",
                    title: language == .pl
                        ? "Przestaw doniczkę bliżej wschodniego okna z dala od przeciągu"
                        : "Move the pot closer to the bright east window away from drafts"
                )
            ],
            sourceAttribution: language == .pl ? "Wskazówki potwierdzone przez RHS" : "Care notes verified with RHS",
            comparison: comparison
        )

        let reply = language == .pl
            ? "Porównałam dzisiejsze zdjęcie z końcem listopada. Wygląda to na zbyt długo wilgotną ziemię "
                + "przy krótszym zimowym dniu. Oto spokojny plan na najbliższy tydzień."
            : "I compared today's photo with late November. This points to lingering soil moisture "
                + "combined with softer winter light. Here is a calm three-step recovery plan."

        return makeChatResponse(
            threadId: request.threadId ?? "thread-\(plant.id)",
            content: reply,
            actionCards: [diagnosisCard]
        )
    }

    private func makeStandardWaterChips(
        plantId: String,
        volumeMl: Int,
        formattedVolume: String,
        language: AppLanguage,
        includePhotoChip: Bool
    ) -> [ActionChip] {
        var chips = [
            ActionChip(
                id: "chip-water-\(plantId)",
                title: language == .pl ? "Podlano \(formattedVolume)" : "Watered \(formattedVolume)",
                kind: .logWater,
                amountMl: volumeMl,
                plantId: plantId
            ),
            ActionChip(
                id: "chip-damp-\(plantId)",
                title: language == .pl ? "Ziemia wilgotna" : "Still damp",
                kind: .soilStillDamp,
                plantId: plantId
            )
        ]
        if includePhotoChip {
            chips.append(
                ActionChip(
                    id: "chip-photo-\(plantId)",
                    title: language == .pl ? "Wyślij zdjęcie" : "Send photo",
                    kind: .sendPhoto,
                    plantId: plantId
                )
            )
        }
        return chips
    }

    private func makeChatResponse(
        threadId: String,
        content: String,
        quickChips: [ActionChip] = [],
        actionCards: [ActionCard] = [],
        quietChanges: [QuietChangeReference] = [],
        updatedPlants: [PlantRecord] = [],
        loggedActions: [CareActionRecord] = []
    ) -> ChatTurnResponse {
        let nowMs = currentEpochMs()
        messageSequence += 1
        let runId = "run-\(UUID().uuidString.lowercased())"
        let message = AIMessageRecord(
            id: "msg-\(UUID().uuidString.lowercased())",
            userId: user.id,
            threadId: threadId,
            seq: messageSequence,
            role: .assistant,
            contentText: content,
            createdAt: nowMs
        )
        return ChatTurnResponse(
            runId: runId,
            threadId: threadId,
            assistantMessage: message,
            quickChips: quickChips,
            actionCards: actionCards,
            quietChanges: quietChanges,
            updatedPlants: updatedPlants,
            loggedActions: loggedActions
        )
    }

    private func shouldTriggerFicusDiagnosis(plant: PlantRecord, normalizedText: String) -> Bool {
        plant.id == MockBotanicalSeed.ficusId
            || normalizedText.contains("brown")
            || normalizedText.contains("yellow")
            || normalizedText.contains("sick")
            || normalizedText.contains("brązow")
            || normalizedText.contains("żółt")
    }

    private func resolveTargetPlant(request: ChatTurnRequest, normalizedText: String) -> PlantRecord {
        if let plantId = request.plantId, let exact = plants[plantId] {
            return exact
        }
        if normalizedText.contains("succulent") || normalizedText.contains("echeveria") || normalizedText.contains("sukulent") {
            if let plant = plants[MockBotanicalSeed.succulentId] { return plant }
        }
        if normalizedText.contains("ficus") || normalizedText.contains("fiddle") || normalizedText.contains("fikus") {
            if let plant = plants[MockBotanicalSeed.ficusId] { return plant }
        }
        if let monstera = plants[MockBotanicalSeed.monsteraId] {
            return monstera
        }
        return MockBotanicalSeed.makeDefaultPlants(nowMs: currentEpochMs())[0]
    }

    private func isRoomWideWatering(_ normalized: String) -> Bool {
        normalized.contains("watered everything")
            || normalized.contains("watered all")
            || normalized.contains("podlałem wszystkie")
            || normalized.contains("podlałam wszystkie")
            || normalized.contains("cały salon")
    }

    private func extractVolumeCorrectionMl(_ normalized: String) -> Int? {
        guard normalized.contains("actually") || normalized.contains("właściwie") else {
            return nil
        }
        let parts = normalized.components(separatedBy: CharacterSet.decimalDigits.inverted)
        for part in parts where !part.isEmpty {
            if let value = Int(part), value >= 10, value <= 3000 {
                return value
            }
        }
        return nil
    }

    private func localizedRoomName(roomId: String, language: AppLanguage) -> String {
        if roomId == MockBotanicalSeed.livingRoomId {
            return language == .pl ? "Salon" : "Living Room"
        }
        if roomId == MockBotanicalSeed.bedroomId {
            return language == .pl ? "Sypialnia" : "Bedroom"
        }
        return rooms[roomId]?.name ?? (language == .pl ? "Salon" : "Living Room")
    }
}
