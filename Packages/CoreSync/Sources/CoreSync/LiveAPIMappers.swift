import CoreDomain
import Foundation

/// Pure deterministic wire-to-domain mappers matching `backend/src/routes/*.ts` verbatim.
enum LiveAPIMappers {
    static func mapUser(_ wire: WireSanitizedUser) -> UserRecord {
        UserRecord(
            id: wire.id,
            appleSub: "",
            emailHash: nil,
            preferredLanguage: wire.preferredLanguage,
            measurementUnit: wire.measurementUnit,
            storekitOriginalTxId: wire.hasActiveSubscription ? "active" : nil,
            aiDailyQuota: wire.aiDailyQuota,
            reminderTime: wire.reminderTime,
            quietHoursStart: wire.quietHoursStart,
            quietHoursEnd: wire.quietHoursEnd,
            timezone: wire.timezone,
            createdAt: wire.createdAt,
            updatedAt: wire.updatedAt
        )
    }

    static func mapAuthSession(
        _ wire: WireAuthResponse,
        fallbackUserId: String,
        nowMs: Int64
    ) -> AuthSession {
        let user = wire.user.map(mapUser) ?? UserRecord(
            id: fallbackUserId,
            appleSub: "",
            createdAt: nowMs,
            updatedAt: nowMs
        )
        return AuthSession(
            user: user,
            accessToken: wire.accessToken,
            refreshToken: wire.refreshToken,
            expiresAt: nowMs + Int64(wire.expiresIn) * 1000
        )
    }

    static func mapAccountDeletion(
        _ wire: WireDeleteAccountResponse,
        fallbackNowMs: Int64
    ) -> AccountDeletionResponse {
        let parsedMs = parseISO8601EpochMs(wire.deletedAtUTC) ?? fallbackNowMs
        return AccountDeletionResponse(deletedAt: parsedMs)
    }

    static func mapFlags(_ wire: WireFlagsResponse) -> FeatureFlagSet {
        FeatureFlagSet(
            aiAgentEnabled: wire.flags.aiAgentEnabled,
            aiPhotoOnboardingEnabled: wire.flags.aiPhotoOnboardingEnabled,
            aiProactiveCronsEnabled: wire.flags.aiProactiveCronsEnabled,
            aiExpertSubagentEnabled: wire.flags.aiExpertSubagentEnabled,
            aiWebSearchEnabled: wire.flags.aiWebSearchEnabled,
            aiPaywallEnabled: wire.flags.aiPaywallEnabled,
            aiProvider: wire.flags.aiProvider,
            aiDailyQuota: wire.entitlements.isUnlimitedBeta ? -1 : wire.entitlements.dailyLimit
        )
    }

    static func mapChatTurn(
        _ wire: WireChatTurnResponse,
        userId: String,
        nowMs: Int64
    ) -> ChatTurnResponse {
        guard let output = wire.response else {
            let pendingState = wire.state.isInProgress ? wire.state : .executingTools
            return ChatTurnResponse.pendingReplay(
                runId: wire.runId,
                threadId: wire.threadId,
                runState: pendingState,
                userId: userId,
                nowMs: nowMs
            )
        }
        return mapTurnOutput(
            output,
            context: TurnOutputContext(
                runId: wire.runId,
                threadId: wire.threadId,
                assistantMessageId: wire.assistantMessageId
            ),
            userId: userId,
            createdAtMs: nowMs
        )
    }

    static func mapPhotoIngest(
        _ wire: WirePhotoIngestResponse,
        request: PhotoIngestRequest,
        userId: String,
        nowMs: Int64
    ) -> PhotoIngestResponse {
        let photo = PhotoRecord(
            id: wire.photoId,
            userId: userId,
            plantId: wire.plantId,
            roomId: wire.roomId,
            kind: wire.kind,
            r2FullKey: "users/\(userId)/photos/\(wire.photoId)/full.jpg",
            r2ThumbKey: "users/\(userId)/photos/\(wire.photoId)/thumb.jpg",
            sha256: request.sha256,
            mimeType: "image/jpeg",
            bytesFull: request.fullJPEGData.count,
            bytesThumb: request.thumbJPEGData.count,
            width: wire.width,
            height: wire.height,
            altTextShort: "",
            captionModel: "",
            capturedAt: wire.capturedAt,
            updatedAt: nowMs
        )

        let topLevelQuality = mapPhotoQuality(wire.photoQuality)

        guard let onboarding = wire.onboarding else {
            return PhotoIngestResponse(
                photo: photo,
                photoQuality: topLevelQuality,
                retakeGuidance: wire.retakeGuidance
            )
        }

        if onboarding.status == "needs_retake" {
            let resolvedQuality = topLevelQuality == .clear ? .blurry : topLevelQuality
            return PhotoIngestResponse(
                photo: photo,
                photoQuality: resolvedQuality,
                retakeGuidance: wire.retakeGuidance ?? onboarding.consumerMessage,
                candidates: [],
                isLowConfidence: false
            )
        }

        var candidates: [OnboardingCandidate] = []
        if let common = onboarding.speciesCommon ?? onboarding.suggestedNickname {
            let candidate = OnboardingCandidate(
                id: onboarding.plantId ?? wire.photoId,
                commonName: common,
                scientificName: onboarding.speciesScientific ?? "",
                confidence: onboarding.confidence,
                suggestedRoomName: nil,
                careSummary: onboarding.consumerMessage,
                careProfile: onboarding.careProfile ?? BotanicalCareProfile()
            )
            candidates.append(candidate)
        }

        return PhotoIngestResponse(
            photo: photo,
            photoQuality: topLevelQuality,
            retakeGuidance: wire.retakeGuidance,
            candidates: candidates,
            isLowConfidence: onboarding.confidence < 0.85
        )
    }

    static func mapRunPoll(_ wire: WireRunPollResponse, userId: String) -> AIRunRecord {
        AIRunRecord(
            id: wire.runId,
            userId: userId,
            threadId: wire.threadId,
            idempotencyKey: wire.runId,
            state: wire.state,
            createdAt: wire.createdAt,
            completedAt: wire.completedAt
        )
    }

    static func mapRunPollResult(
        _ wire: WireRunPollResponse,
        userId: String,
        nowMs: Int64
    ) -> PolledRunResult {
        let run = mapRunPoll(wire, userId: userId)
        let hydratedResponse = wire.response.map { output in
            mapTurnOutput(
                output,
                context: TurnOutputContext(
                    runId: wire.runId,
                    threadId: wire.threadId,
                    assistantMessageId: wire.assistantMessageId
                ),
                userId: userId,
                createdAtMs: wire.completedAt ?? nowMs
            )
        }
        return PolledRunResult(run: run, response: hydratedResponse)
    }

    static func mapCareActionLog(
        _ wire: WireCareActionLogResponse,
        userId: String,
        nowMs: Int64
    ) -> CareActionLogResponse {
        let action = CareActionRecord(
            id: wire.action.id,
            userId: userId,
            plantId: wire.action.plantId,
            roomId: wire.action.roomId,
            actionType: wire.action.actionType,
            amountMl: wire.action.amountMl,
            summary1Line: wire.action.summary1Line,
            source: wire.action.source,
            performedAt: wire.action.performedAt,
            updatedAt: nowMs
        )
        let quietChange = wire.auditId.map { auditId in
            QuietChangeReference(
                auditId: auditId,
                summaryText: wire.action.summary1Line,
                plantId: wire.action.plantId
            )
        }
        return CareActionLogResponse(
            careAction: action,
            updatedPlant: nil,
            quietChange: quietChange
        )
    }

    static func mapUndo(
        _ wire: WireUndoResponse,
        language: AppLanguage,
        nowMs: Int64
    ) -> UndoActionResponse {
        let restoredPlant: PlantRecord? = {
            guard wire.entityType == "plant", let entity = wire.restoredEntity else { return nil }
            guard let data = try? JSONEncoder().encode(entity) else { return nil }
            return try? JSONDecoder().decode(PlantRecord.self, from: data)
        }()

        let confirmation = language == .pl
            ? "Usunięto wpis z dziennika pielęgnacji."
            : "Entry removed from your care journal."
        let revertedActionId = wire.entityType == "care_action" ? wire.entityId : nil
        return UndoActionResponse(
            auditId: wire.auditId,
            undoneAt: nowMs,
            restoredPlant: restoredPlant,
            revertedActionId: revertedActionId,
            consumerConfirmation: confirmation
        )
    }

    static func mapRoomJournal(
        _ wire: WireRoomDossierResponse,
        userId: String
    ) -> RoomJournalSnapshot {
        let room = RoomRecord(
            id: wire.room.id,
            userId: userId,
            name: wire.room.name,
            lightNotes: wire.room.lightNotes,
            placementPhotoId: wire.room.placementPhotoId,
            agentNotesJson: WireJSONValue.object(wire.memorySummary.roomNotes).toJSONString(),
            createdAt: wire.room.updatedAt,
            updatedAt: wire.room.updatedAt
        )

        let plants = wire.plants.map { item -> PlantRecord in
            let profileJson = item.careProfile.map { WireJSONValue.object($0).toJSONString() } ?? "{}"
            let decodedProfile = BotanicalCareProfile.fromJSONString(profileJson)
            return PlantRecord(
                id: item.id,
                userId: userId,
                roomId: wire.room.id,
                nickname: item.nickname,
                speciesCommon: item.speciesCommon,
                speciesScientific: item.speciesScientific,
                potType: decodedProfile?.potMaterial.rawValue,
                potSizeCm: decodedProfile?.potDiameterCm,
                soilType: decodedProfile?.soilMix,
                careProfileJson: profileJson,
                healthStatus: item.healthStatus,
                primaryPhotoId: item.primaryPhotoId,
                lastWateredAt: item.lastWateredAt,
                nextCheckAt: item.nextCheckAt,
                pausedUntil: item.pausedUntil,
                createdAt: item.updatedAt,
                updatedAt: item.updatedAt
            )
        }

        let recentCare = wire.recentCare.map { item in
            CareActionRecord(
                id: item.id,
                userId: userId,
                plantId: item.plantId,
                roomId: wire.room.id,
                actionType: item.actionType,
                amountMl: item.amountMl,
                summary1Line: item.summary1Line,
                photoId: item.photoId,
                source: item.source,
                performedAt: item.performedAt,
                updatedAt: item.performedAt
            )
        }

        let upcoming = wire.upcomingChecks.map { check in
            ProactiveJobRecord(
                id: check.id,
                userId: userId,
                roomId: wire.room.id,
                plantId: check.plantId,
                jobType: check.jobType,
                dueAt: check.dueAt,
                promptGoal: check.promptGoal ?? check.plantName ?? "",
                status: check.status,
                createdAt: check.dueAt,
                updatedAt: check.dueAt
            )
        }

        let memories = extractRoomMemories(from: wire.memorySummary)

        return RoomJournalSnapshot(
            room: room,
            plants: plants,
            roomMemories: memories,
            recentCare: recentCare,
            upcomingChecks: upcoming
        )
    }

    static func mapSyncPull(_ wire: WireSyncPullResponse) -> SyncPullResponse {
        SyncPullResponse(
            cursor: wire.cursor,
            rooms: wire.changes.rooms,
            plants: wire.changes.plants,
            careActions: wire.changes.careActions,
            proactiveJobs: wire.changes.proactiveJobs
        )
    }
}

extension LiveAPIMappers {
    struct PartitionedSyncQueue: Sendable {
        let pushBody: WireSyncPushRequest
        let pushItemIdsByActionId: [String: String]
        let nonActionPushItemIds: [String]
        let undoItems: [(itemId: String, auditId: String)]
    }

    static func partitionOfflineQueue(_ items: [OfflineQueueItem]) -> PartitionedSyncQueue {
        var latestPreferences: WireSyncPushPreferences?
        var rooms: [WireSyncPushRoom] = []
        var careActions: [WireSyncPushCareAction] = []
        var jobUpdates: [WireSyncPushJobUpdate] = []
        var actionItemIds: [String: String] = [:]
        var nonActionIds: [String] = []
        var undoItems: [(itemId: String, auditId: String)] = []

        for item in items {
            let data = Data(item.payloadJson.utf8)
            switch item.kind {
            case .careAction:
                if let mapped = decodeQueuedCareAction(data: data, queueItem: item) {
                    careActions.append(mapped)
                    actionItemIds[mapped.id] = item.id
                }
            case .preferencesPatch:
                if let patch = try? JSONDecoder().decode(PreferencesPatchRequest.self, from: data) {
                    latestPreferences = WireSyncPushPreferences(
                        preferredLanguage: patch.preferredLanguage,
                        measurementUnit: patch.measurementUnit,
                        reminderTime: patch.reminderTime,
                        quietHoursStart: patch.quietHoursStart,
                        quietHoursEnd: patch.quietHoursEnd,
                        timezone: patch.timezone,
                        updatedAt: max(1, item.createdAt)
                    )
                    nonActionIds.append(item.id)
                }
            case .undoAction:
                if let auditId = extractUndoAuditId(from: item.payloadJson) {
                    undoItems.append((itemId: item.id, auditId: auditId))
                }
            case .photoUpload:
                if let room = try? JSONDecoder().decode(WireSyncPushRoom.self, from: data) {
                    rooms.append(room)
                    nonActionIds.append(item.id)
                } else if let jobUpdate = try? JSONDecoder().decode(WireSyncPushJobUpdate.self, from: data) {
                    jobUpdates.append(jobUpdate)
                    nonActionIds.append(item.id)
                }
            }
        }

        let body = WireSyncPushRequest(
            preferences: latestPreferences,
            rooms: rooms,
            careActions: careActions,
            jobUpdates: jobUpdates
        )
        return PartitionedSyncQueue(
            pushBody: body,
            pushItemIdsByActionId: actionItemIds,
            nonActionPushItemIds: nonActionIds,
            undoItems: undoItems
        )
    }
}

private extension LiveAPIMappers {
    struct TurnOutputContext {
        let runId: String
        let threadId: String
        let assistantMessageId: String?
    }

    static func mapTurnOutput(
        _ output: WireAgentTurnOutput,
        context: TurnOutputContext,
        userId: String,
        createdAtMs: Int64
    ) -> ChatTurnResponse {
        let messageId = context.assistantMessageId ?? "msg-\(context.runId)"
        let assistantMessage = AIMessageRecord(
            id: messageId,
            userId: userId,
            threadId: context.threadId,
            seq: 0,
            role: .assistant,
            contentText: output.assistantMessage,
            compactSummary: output.compactSummary,
            createdAt: createdAtMs
        )
        let quietChanges = output.toolReceipts.map { receipt in
            QuietChangeReference(
                auditId: receipt.auditId,
                summaryText: receipt.summary1Line,
                plantId: nil,
                isUndone: false
            )
        }
        return ChatTurnResponse(
            runId: context.runId,
            threadId: context.threadId,
            assistantMessage: assistantMessage,
            quickChips: mapQuickChips(from: output),
            actionCards: mapActionCards(from: output),
            quietChanges: quietChanges
        )
    }

    static func mapQuickChips(from output: WireAgentTurnOutput?) -> [ActionChip] {
        guard let output else { return [] }
        var chips: [ActionChip] = output.clarificationChips.map { chip in
            ActionChip(
                id: chip.chipId,
                title: chip.label,
                kind: .customReply,
                payloadText: chip.payloadText
            )
        }
        for card in output.actionCards {
            for (index, cardChip) in (card.chips ?? []).enumerated() {
                chips.append(
                    ActionChip(
                        id: "\(card.cardId)-chip-\(index)",
                        title: cardChip.label,
                        kind: mapChipKind(cardChip),
                        amountMl: cardChip.amountMl,
                        plantId: card.plantId
                    )
                )
            }
        }
        return chips
    }

    static func mapChipKind(_ chip: WireActionCardChip) -> ChipActionKind {
        if chip.requiresPhoto { return .sendPhoto }
        switch chip.actionType {
        case .water: return .logWater
        case .soilCheck: return .soilStillDamp
        default: return .customReply
        }
    }

    static func mapPhotoQuality(_ raw: String?) -> OnboardingPhotoQuality {
        switch raw?.lowercased() {
        case "blurry": return .blurry
        case "dark", "too_dark": return .tooDark
        case "too_far": return .tooFar
        default: return .clear
        }
    }

    static func mapCardKind(_ card: WireActionCard, mode: String) -> ActionCardKind {
        if card.kind == "confirmation_required" || card.confirmationActionId != nil {
            return .confirmationRequired
        }
        if card.kind == "photo_comparison" {
            return .photoComparison
        }
        if card.kind == "diagnosis_plan" || mode == "escalate_expert" || !(card.steps ?? []).isEmpty {
            return .diagnosisPlan
        }
        return .careConfirmation
    }

    static func mapActionCards(from output: WireAgentTurnOutput?) -> [ActionCard] {
        guard let output else { return [] }
        let isPolish = output.language.uppercased() == "PL"
        let citationLine: String? = output.citations.first.map { citation in
            isPolish
                ? "Wskazówki potwierdzone przez \(citation.title)"
                : "Care notes verified with \(citation.title)"
        }
        return output.actionCards.enumerated().map { index, card in
            ActionCard(
                id: card.cardId,
                kind: mapCardKind(card, mode: output.mode),
                title: card.title,
                subtitle: card.subtitle,
                roomReassurance: card.roomReassurance,
                steps: card.steps ?? [],
                sourceAttribution: card.sourceAttribution ?? (index == 0 ? citationLine : nil),
                comparison: card.comparison,
                confirmationActionId: card.confirmationActionId
            )
        }
    }

    static func extractRoomMemories(from summary: WireDossierMemorySummary) -> [String] {
        var lines: [String] = []
        for key in summary.roomNotes.keys.sorted() {
            if let text = summary.roomNotes[key]?.stringValue, !text.isEmpty {
                lines.append(text)
            }
        }
        for highlight in summary.highlights {
            for key in highlight.notes.keys.sorted() {
                if let text = highlight.notes[key]?.stringValue, !text.isEmpty {
                    let prefix = highlight.plantName.map { "\($0): " } ?? ""
                    lines.append("\(prefix)\(text)")
                }
            }
        }
        return lines
    }

    static func decodeQueuedCareAction(
        data: Data,
        queueItem: OfflineQueueItem
    ) -> WireSyncPushCareAction? {
        if let logReq = try? JSONDecoder().decode(CareActionLogRequest.self, from: data) {
            let summary = (logReq.summary1Line?.isEmpty == false ? logReq.summary1Line : nil) ?? "Care logged"
            return WireSyncPushCareAction(
                id: queueItem.id,
                plantId: logReq.plantId,
                actionType: logReq.actionType,
                amountMl: logReq.amountMl,
                summary1Line: summary,
                photoId: logReq.photoId,
                source: logReq.source,
                performedAt: max(1, logReq.performedAt),
                revertedAt: nil
            )
        }
        if let record = try? JSONDecoder().decode(CareActionRecord.self, from: data) {
            return WireSyncPushCareAction(
                id: record.id,
                plantId: record.plantId,
                actionType: record.actionType,
                amountMl: record.amountMl,
                summary1Line: record.summary1Line.isEmpty ? "Care logged" : record.summary1Line,
                photoId: record.photoId,
                source: record.source,
                performedAt: max(1, record.performedAt),
                revertedAt: record.revertedAt
            )
        }
        return nil
    }

    static func extractUndoAuditId(from payloadJson: String) -> String? {
        let data = Data(payloadJson.utf8)
        if let dict = try? JSONDecoder().decode([String: String].self, from: data),
           let auditId = dict["audit_id"],
           !auditId.isEmpty {
            return auditId
        }
        let trimmed = payloadJson.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func parseISO8601EpochMs(_ isoString: String) -> Int64? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: isoString) {
            return Int64(date.timeIntervalSince1970 * 1000)
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: isoString).map { Int64($0.timeIntervalSince1970 * 1000) }
    }
}
