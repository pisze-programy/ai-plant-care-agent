import CoreDomain
import Foundation

extension MockAPIClient {
    func handleChatTurn(_ request: ChatTurnRequest) -> ChatTurnResponse {
        let normalized = request.message.lowercased()
        let language = request.language
        let unit = request.measurementUnit

        if MockBotanicalParser.isRoomWateringUpdate(normalized) {
            return handleRoomWateringUpdate(request: request, normalized: normalized, language: language, unit: unit)
        }
        if let correction = MockBotanicalParser.extractVolumeCorrection(from: normalized) {
            return handleConversationalCorrection(
                request: request,
                correction: correction,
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

    // MARK: - Mixed-Outcome & Whole-Room Updates

    private struct WaterLogContext {
        let volumeMl: Int
        let roomId: String
        let nowMs: Int64
        let language: AppLanguage
        let unit: MeasurementUnit
    }

    private func handleRoomWateringUpdate(
        request: ChatTurnRequest,
        normalized: String,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let nowMs = currentEpochMs()
        let targetRoomId = request.roomId ?? MockBotanicalSeed.livingRoomId
        let roomName = localizedRoomName(roomId: targetRoomId, language: language)
        let roomPlants = plants.values
            .filter { $0.roomId == targetRoomId && $0.deletedAt == nil }
            .sorted { $0.nickname < $1.nickname }

        let (waterClause, dampClause) = splitMixedRoomClauses(normalized)
        let mentionsSpecificWatered = roomPlants.contains { MockBotanicalParser.matchesPlant($0, inClause: waterClause) }

        var logged: [CareActionRecord] = []
        var updated: [PlantRecord] = []
        var quietChanges: [QuietChangeReference] = []
        var skippedPausedNames: [String] = []
        var dampPlantNames: [String] = []

        for var plant in roomPlants {
            let isExceptedDamp = !dampClause.isEmpty
                && MockBotanicalParser.matchesPlant(plant, inClause: dampClause)

            if isExceptedDamp {
                let (action, change) = logSoilDampForPlant(&plant, roomId: targetRoomId, nowMs: nowMs, language: language)
                logged.append(action)
                updated.append(plant)
                quietChanges.append(change)
                dampPlantNames.append(plant.nickname)
                continue
            }

            let isSelectedForWater = !mentionsSpecificWatered
                || MockBotanicalParser.matchesPlant(plant, inClause: waterClause)
            guard isSelectedForWater else { continue }

            if let lastWateredAt = plant.lastWateredAt, nowMs - lastWateredAt < 86_400_000 {
                continue
            }
            guard plant.canQuickWater(nowMs: nowMs), let volumeMl = plant.careProfile?.waterVolumeMl else {
                skippedPausedNames.append(plant.nickname)
                continue
            }

            let ctx = WaterLogContext(
                volumeMl: volumeMl,
                roomId: targetRoomId,
                nowMs: nowMs,
                language: language,
                unit: unit
            )
            let (action, change) = logWaterForPlant(&plant, context: ctx)
            logged.append(action)
            updated.append(plant)
            quietChanges.append(change)
        }

        let replyText = composeRoomUpdateReply(
            wateredCount: updated.count - dampPlantNames.count,
            dampNames: dampPlantNames,
            skippedPausedNames: skippedPausedNames,
            roomName: roomName,
            language: language
        )
        return makeChatResponse(
            threadId: request.threadId ?? "thread-\(targetRoomId)",
            content: replyText,
            quietChanges: quietChanges,
            updatedPlants: updated,
            loggedActions: logged
        )
    }

    private func splitMixedRoomClauses(_ normalized: String) -> (water: String, damp: String) {
        let separators = [" but ", " except ", " skip ", " oprócz ", " ale ", " poza "]
        for separator in separators {
            if let range = normalized.range(of: separator) {
                return (String(normalized[..<range.lowerBound]), String(normalized[range.upperBound...]))
            }
        }
        return (normalized, "")
    }

    private func logWaterForPlant(
        _ plant: inout PlantRecord,
        context: WaterLogContext
    ) -> (CareActionRecord, QuietChangeReference) {
        let before = plant
        let formattedVolume = context.unit.formatVolume(ml: context.volumeMl, language: context.language)
        let actionId = "care-\(UUID().uuidString.lowercased())"
        let summary = context.language == .pl ? "Podlano \(formattedVolume)" : "Watered \(formattedVolume)"

        let action = CareActionRecord(
            id: actionId,
            userId: user.id,
            plantId: plant.id,
            roomId: context.roomId,
            actionType: .water,
            amountMl: context.volumeMl,
            summary1Line: summary,
            source: .agentTool,
            performedAt: context.nowMs,
            updatedAt: context.nowMs
        )
        careActions.insert(action, at: 0)
        lastLoggedActionIdByPlant[plant.id] = actionId

        let intervalDays = Int64(plant.careProfile?.baseCheckIntervalDays ?? 8)
        plant.lastWateredAt = context.nowMs
        plant.nextCheckAt = context.nowMs + intervalDays * 86_400_000
        if plant.healthStatus == .actionNeeded {
            plant.healthStatus = .healthy
        }
        plant.updatedAt = context.nowMs
        plants[plant.id] = plant
        markWaterChecksCompleted(plantId: plant.id, nowMs: context.nowMs)

        let auditId = "audit-\(UUID().uuidString.lowercased())"
        audits[auditId] = AuditEntry(
            auditId: auditId,
            actionId: actionId,
            previousPlant: before,
            language: context.language,
            undone: false
        )
        return (
            action,
            QuietChangeReference(auditId: auditId, summaryText: "\(plant.nickname) · \(summary)", plantId: plant.id)
        )
    }

    private func logSoilDampForPlant(
        _ plant: inout PlantRecord,
        roomId: String,
        nowMs: Int64,
        language: AppLanguage
    ) -> (CareActionRecord, QuietChangeReference) {
        let before = plant
        let actionId = "care-\(UUID().uuidString.lowercased())"
        let summary = language == .pl ? "Sprawdzono ziemię · Wciąż wilgotna" : "Checked soil · Still damp"
        let action = CareActionRecord(
            id: actionId,
            userId: user.id,
            plantId: plant.id,
            roomId: roomId,
            actionType: .soilCheck,
            amountMl: nil,
            summary1Line: summary,
            source: .agentTool,
            performedAt: nowMs,
            updatedAt: nowMs
        )
        careActions.insert(action, at: 0)
        lastLoggedActionIdByPlant[plant.id] = actionId

        plant.nextCheckAt = nowMs + 3 * 86_400_000
        plant.updatedAt = nowMs
        plants[plant.id] = plant

        let auditId = "audit-\(UUID().uuidString.lowercased())"
        audits[auditId] = AuditEntry(
            auditId: auditId,
            actionId: actionId,
            previousPlant: before,
            language: language,
            undone: false
        )
        return (
            action,
            QuietChangeReference(auditId: auditId, summaryText: "\(plant.nickname) · \(summary)", plantId: plant.id)
        )
    }

    private func composeRoomUpdateReply(
        wateredCount: Int,
        dampNames: [String],
        skippedPausedNames: [String],
        roomName: String,
        language: AppLanguage
    ) -> String {
        var parts: [String] = []
        if language == .pl {
            let inRoom = MockBotanicalParser.polishInRoomPhrase(roomName)
            let plantWord = wateredCount == 1 ? "rośliny" : "roślin"
            parts.append("Gotowe! Zapisałam podlewanie dla \(wateredCount) \(plantWord) \(inRoom).")
            if !dampNames.isEmpty {
                let joined = dampNames.joined(separator: ", ")
                parts.append("Dla \(joined) zapisałam wilgotną ziemię i przesunęłam sprawdzanie o 3 dni.")
            }
            if !skippedPausedNames.isEmpty {
                let joined = skippedPausedNames.joined(separator: ", ")
                parts.append("Pominęłam podlewanie dla \(joined), bo roślina jest w trakcie regeneracji.")
            }
        } else {
            let plantWord = wateredCount == 1 ? "plant" : "plants"
            parts.append("All logged! I recorded watering for \(wateredCount) \(plantWord) in your \(roomName).")
            if !dampNames.isEmpty {
                let joined = dampNames.joined(separator: ", ")
                parts.append("I logged damp soil for \(joined) and pushed the next check by 3 days.")
            }
            if !skippedPausedNames.isEmpty {
                let joined = skippedPausedNames.joined(separator: ", ")
                parts.append("I skipped watering \(joined) since watering is paused for recovery.")
            }
        }
        return parts.joined(separator: " ")
    }

    // MARK: - Conversational Correction (Imperial & Metric + Named Plant)

    private func handleConversationalCorrection(
        request: ChatTurnRequest,
        correction: MockBotanicalParser.VolumeCorrection,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> ChatTurnResponse {
        let nowMs = currentEpochMs()
        let plant = resolveNamedPlant(hint: correction.namedPlantHint, fallbackRequest: request)
        let formattedVolume = unit.formatVolume(ml: correction.volumeMl, language: language)
        let summary = language == .pl ? "Podlano \(formattedVolume)" : "Watered \(formattedVolume)"

        let updatedAction: CareActionRecord
        if let lastId = lastLoggedActionIdByPlant[plant.id],
           let idx = careActions.firstIndex(where: { $0.id == lastId }) {
            careActions[idx].amountMl = correction.volumeMl
            careActions[idx].summary1Line = summary
            careActions[idx].updatedAt = nowMs
            updatedAction = careActions[idx]
        } else {
            let action = CareActionRecord(
                id: "care-\(UUID().uuidString.lowercased())",
                userId: user.id,
                plantId: plant.id,
                roomId: plant.roomId,
                actionType: .water,
                amountMl: correction.volumeMl,
                summary1Line: summary,
                source: .agentTool,
                performedAt: nowMs,
                updatedAt: nowMs
            )
            careActions.insert(action, at: 0)
            lastLoggedActionIdByPlant[plant.id] = action.id
            updatedAction = action
        }

        let auditId = "audit-\(UUID().uuidString.lowercased())"
        audits[auditId] = AuditEntry(
            auditId: auditId,
            actionId: updatedAction.id,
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
                QuietChangeReference(auditId: auditId, summaryText: "\(plant.nickname) · \(summary)", plantId: plant.id)
            ],
            updatedPlants: [plant],
            loggedActions: [updatedAction]
        )
    }

    // MARK: - Shared Helpers

    func makeStandardWaterChips(
        plantId: String,
        volumeMl: Int,
        formattedVolume: String,
        language: AppLanguage
    ) -> [ActionChip] {
        [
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
    }

    func makePostWateringFollowUpChips(
        plantId: String,
        intervalDays: Int,
        language: AppLanguage
    ) -> [ActionChip] {
        [
            ActionChip(
                id: "chip-remind-\(plantId)",
                title: language == .pl ? "Przypomnij za \(intervalDays) dni" : "Remind me in \(intervalDays) days",
                kind: .snoozeCheck,
                plantId: plantId
            )
        ]
    }

    func makeChatResponse(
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
        let response = ChatTurnResponse(
            runId: runId,
            threadId: threadId,
            assistantMessage: message,
            quickChips: quickChips,
            actionCards: actionCards,
            quietChanges: quietChanges,
            updatedPlants: updatedPlants,
            loggedActions: loggedActions
        )
        completedTurnResponses[runId] = response
        return response
    }

    func resolveNamedPlant(hint: String?, fallbackRequest: ChatTurnRequest) -> PlantRecord {
        if let hint, let matched = plants.values.first(where: { MockBotanicalParser.matchesPlant($0, inClause: hint) }) {
            return matched
        }
        return resolveTargetPlant(request: fallbackRequest, normalizedText: fallbackRequest.message.lowercased())
    }

    func resolveTargetPlant(request: ChatTurnRequest, normalizedText: String) -> PlantRecord {
        if let plantId = request.plantId, let exact = plants[plantId] {
            return exact
        }
        if let matched = plants.values.first(where: { MockBotanicalParser.matchesPlant($0, inClause: normalizedText) }) {
            return matched
        }
        if let monstera = plants[MockBotanicalSeed.monsteraId] {
            return monstera
        }
        return MockBotanicalSeed.makeDefaultPlants(nowMs: currentEpochMs())[0]
    }

    func localizedRoomName(roomId: String, language: AppLanguage) -> String {
        if roomId == MockBotanicalSeed.livingRoomId {
            return language == .pl ? "Salon" : "Living Room"
        }
        if roomId == MockBotanicalSeed.bedroomId {
            return language == .pl ? "Sypialnia" : "Bedroom"
        }
        return rooms[roomId]?.name ?? (language == .pl ? "Salon" : "Living Room")
    }

    func makeCompletedRun(runId: String) -> AIRunRecord {
        let nowMs = currentEpochMs()
        let threadId = completedTurnResponses[runId]?.threadId ?? "thread-\(MockBotanicalSeed.monsteraId)"
        return AIRunRecord(
            id: runId,
            userId: user.id,
            threadId: threadId,
            idempotencyKey: runId,
            state: .completed,
            createdAt: nowMs,
            completedAt: nowMs
        )
    }

    func makeCompletedRunResult(runId: String) -> PolledRunResult {
        PolledRunResult(
            run: makeCompletedRun(runId: runId),
            response: completedTurnResponses[runId]
        )
    }
}
