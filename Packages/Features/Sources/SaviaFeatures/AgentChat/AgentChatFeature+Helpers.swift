import ComposableArchitecture
import CoreDomain
import CorePersistence
import CoreSync
import Foundation
import OSLog
import SaviaMedia

private let chatLogger = Logger(subsystem: "com.piszeprogramy.savia", category: "AgentChat")

extension AgentChatFeature {
    func reduceCore(state: inout State, action: Action) -> Effect<Action> {
        if let effect = reduceLifecycleAndScope(state: &state, action: action) {
            return effect
        }
        if let effect = reduceMessagingAndMedia(state: &state, action: action) {
            return effect
        }
        return reduceCardsUndoAndSheets(state: &state, action: action)
    }

    private func reduceLifecycleAndScope(state: inout State, action: Action) -> Effect<Action>? {
        switch action {
        case .binding, .delegate, .quickCareSheet(.dismiss):
            return .none

        case .onAppear:
            let loadedAt = now
            return .run { send in
                let rooms = (try? await databaseClient.fetchActiveRooms()) ?? []
                let plants = (try? await databaseClient.fetchActivePlants(nil)) ?? []
                let offline = (try? await databaseClient.fetchPendingOfflineItems()) ?? []
                await send(
                    .contextLoaded(
                        rooms: rooms,
                        plants: plants,
                        pendingOffline: !offline.isEmpty,
                        loadedAt: loadedAt
                    )
                )
            }

        case .onDisappear:
            state.inFlightRunID = nil
            return .cancel(id: CancelID.chatTurn)

        case let .contextLoaded(rooms, plants, pendingOffline, loadedAt):
            return handleContextLoaded(
                state: &state,
                rooms: rooms,
                plants: plants,
                pendingOffline: pendingOffline,
                loadedAt: loadedAt
            )

        case let .selectScope(newScope):
            return handleSelectScope(state: &state, newScope: newScope)

        case let .persistedThreadLoaded(threadId, persistedItems, thumbnails):
            return handlePersistedThreadLoaded(
                state: &state,
                threadId: threadId,
                persistedItems: persistedItems,
                thumbnails: thumbnails
            )

        case .backTapped:
            state.inFlightRunID = nil
            return .merge(
                .cancel(id: CancelID.chatTurn),
                .send(.delegate(.dismiss))
            )

        case .openJournalTapped:
            if let plant = state.currentPlant {
                return .send(.delegate(.openPlantDetail(plant)))
            }
            if let room = state.currentRoom {
                return .send(.delegate(.openRoomJournal(room)))
            }
            return .none

        case .seedShowcaseThread:
            return startShowcaseConversation(state: &state)

        default:
            return nil
        }
    }

    private func handleContextLoaded(
        state: inout State,
        rooms: [RoomRecord],
        plants: [PlantRecord],
        pendingOffline: Bool,
        loadedAt: Date
    ) -> Effect<Action> {
        state.availableRooms = rooms
        state.availablePlants = plants
        state.hasPendingOfflineSync = pendingOffline
        state.currentDate = loadedAt
        if state.conversationScope == nil {
            if let firstPlant = plants.first {
                state.conversationScope = .singlePlant(firstPlant)
            } else if let firstRoom = rooms.first {
                state.conversationScope = .wholeRoom(firstRoom)
            }
        }
        guard let scope = state.conversationScope else { return .none }
        if let cached = state.itemsByThreadId[scope.threadId], !cached.isEmpty {
            state.items = cached
            return .none
        }
        if state.items.isEmpty {
            return loadPersistedThreadEffect(scope: scope)
        }
        return .none
    }

    private func handleSelectScope(
        state: inout State,
        newScope: ChatConversationScope
    ) -> Effect<Action> {
        if let currentScope = state.conversationScope, !state.items.isEmpty {
            state.itemsByThreadId[currentScope.threadId] = state.items
        }
        guard state.conversationScope != newScope else { return .none }
        state.conversationScope = newScope
        state.inFlightRunID = nil
        state.pendingRetry = nil
        if let cached = state.itemsByThreadId[newScope.threadId], !cached.isEmpty {
            state.items = cached
            return .cancel(id: CancelID.chatTurn)
        }
        state.items = []
        return .merge(
            .cancel(id: CancelID.chatTurn),
            loadPersistedThreadEffect(scope: newScope)
        )
    }

    private func handlePersistedThreadLoaded(
        state: inout State,
        threadId: String,
        persistedItems: [ChatTimelineItem],
        thumbnails: [String: Data]
    ) -> Effect<Action> {
        for (key, value) in thumbnails {
            state.thumbnailsByPhotoId[key] = value
        }
        guard state.conversationScope?.threadId == threadId else { return .none }
        if !persistedItems.isEmpty {
            state.items = IdentifiedArray(uniqueElements: persistedItems)
            state.itemsByThreadId[threadId] = state.items
        } else if state.items.isEmpty {
            seedInitialConversationIfNeeded(state: &state)
            state.itemsByThreadId[threadId] = state.items
        }
        return .none
    }

    private func reduceMessagingAndMedia(state: inout State, action: Action) -> Effect<Action>? {
        switch action {
        case .sendMessageTapped:
            let text = state.composerText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return .none }
            return startChatTurn(state: &state, message: text, attachedPhotoIds: [], appendUserBubble: true)

        case let .sendQuickPrompt(prompt):
            return startChatTurn(state: &state, message: prompt, attachedPhotoIds: [], appendUserBubble: true)

        case .retryTapped:
            guard let retry = state.pendingRetry else { return .none }
            state.pendingRetry = nil
            return startChatTurn(
                state: &state,
                message: retry.message,
                attachedPhotoIds: retry.attachedPhotoIds,
                appendUserBubble: false
            )

        case .dismissErrorBanner:
            state.pendingRetry = nil
            return .none

        case let .chatTurnResponse(runId, sentMessage, attachedPhotoIds, result):
            return handleChatTurnResponse(
                state: &state,
                runId: runId,
                sentMessage: sentMessage,
                attachedPhotoIds: attachedPhotoIds,
                result: result
            )

        case let .quickChipTapped(chip):
            return handleQuickChipTap(state: &state, chip: chip)

        case let .chipCareLogged(runId, plantId, summary, response, queuedOffline):
            return handleChipCareLogged(
                state: &state,
                runId: runId,
                plantId: plantId,
                summary: summary,
                response: response,
                queuedOffline: queuedOffline
            )

        case let .photoAttachmentSubmitted(rawData, caption):
            let effectiveCaption: String?
            if let explicit = caption, !explicit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                effectiveCaption = explicit
            } else {
                let draft = state.composerText.trimmingCharacters(in: .whitespacesAndNewlines)
                effectiveCaption = draft.isEmpty ? nil : draft
                if !draft.isEmpty {
                    state.composerText = ""
                }
            }
            return startPhotoIngest(state: &state, rawData: rawData, caption: effectiveCaption)

        case let .photoIngestFinished(runId, imageData, caption, result):
            return handlePhotoIngestFinished(
                state: &state,
                runId: runId,
                imageData: imageData,
                caption: caption,
                result: result
            )

        default:
            return nil
        }
    }

    private func reduceCardsUndoAndSheets(state: inout State, action: Action) -> Effect<Action> {
        switch action {
        case let .toggleDiagnosisStep(itemId, cardId, stepId):
            return toggleStepAndPersist(state: &state, itemId: itemId, cardId: cardId, stepId: stepId)

        case let .confirmationCardTapped(itemId, cardId, confirmed):
            return handleConfirmationTap(state: &state, itemId: itemId, cardId: cardId, confirmed: confirmed)

        case let .quietChangeTapped(reference):
            guard !reference.isUndone else { return .none }
            state.activePopoverChange = reference
            return .none

        case .dismissQuietChangePopover:
            state.activePopoverChange = nil
            return .none

        case .adjustInChatTapped:
            state.activePopoverChange = nil
            state.composerText = SaviaStrings(state.language).chatAdjustPrefix
            return .none

        case let .removeEntryTapped(reference):
            return executeSilentUndo(state: &state, reference: reference)

        case let .undoCompleted(auditId, result):
            return handleUndoCompleted(state: &state, auditId: auditId, result: result)

        case .composerPlusTapped:
            let plant = state.currentPlant
            let nowMs = Int64(now.timeIntervalSince1970 * 1000)
            let waterMl: Int? = plant.flatMap { candidate in
                candidate.canQuickWater(nowMs: nowMs) ? candidate.careProfile?.waterVolumeMl : nil
            }
            state.quickCareSheet = QuickCareSheetFeature.State(
                suggestedWaterMl: waterMl,
                activePlant: plant
            )
            return .none

        case let .quickCareSheet(.presented(.delegate(sheetAction))):
            return handleQuickCareSheetDelegate(state: &state, sheetAction: sheetAction)

        default:
            return .none
        }
    }

    private func handleChatTurnResponse(
        state: inout State,
        runId: UUID,
        sentMessage: String,
        attachedPhotoIds: [String],
        result: Result<ChatTurnResponse, SaviaError>
    ) -> Effect<Action> {
        guard state.inFlightRunID == runId else { return .none }
        state.inFlightRunID = nil

        switch result {
        case let .success(response):
            let createdAt = Date(timeIntervalSince1970: Double(response.assistantMessage.createdAt) / 1000.0)
            let sanitizedChanges = response.quietChanges.map { ref -> QuietChangeReference in
                var copy = ref
                copy.summaryText = sanitizeQuietChangeSummary(ref.summaryText)
                return copy
            }
            let wateredPlantIds = Set(
                response.loggedActions
                    .filter { $0.actionType == .water }
                    .map(\.plantId)
            )
            let scopedPlant: PlantRecord? = {
                if case let .singlePlant(plant) = state.conversationScope { return plant }
                return nil
            }()
            let fallbackPlant = [scopedPlant, state.currentPlant]
                .compactMap { $0 }
                .max { ($0.lastWateredAt ?? 0) < ($1.lastWateredAt ?? 0) }
            let filteredChips = Self.filterReplyChips(
                response.quickChips,
                wateredPlantIds: wateredPlantIds,
                activePlant: response.updatedPlants.first(where: { $0.id == state.currentPlant?.id }) ?? fallbackPlant,
                nowMs: Int64(now.timeIntervalSince1970 * 1000)
            )
            let assistantItem = ChatTimelineItem(
                id: response.assistantMessage.id,
                kind: .assistantMessage(
                    text: response.assistantMessage.contentText,
                    quickChips: filteredChips,
                    actionCards: response.actionCards,
                    quietChanges: sanitizedChanges
                ),
                timestamp: createdAt
            )
            appendItemAndCache(assistantItem, state: &state)

            for plant in response.updatedPlants {
                if let idx = state.availablePlants.firstIndex(where: { $0.id == plant.id }) {
                    state.availablePlants[idx] = plant
                }
            }

            let updatedPlants = response.updatedPlants
            let loggedActions = response.loggedActions
            let scope = state.conversationScope
            let seq = state.items.count
            let persistItem = assistantItem
            return .run { send in
                if let scope {
                    await persistTimelineItem(persistItem, seq: seq, scope: scope)
                }
                do {
                    for plant in updatedPlants {
                        try await databaseClient.upsertPlant(plant)
                    }
                    for logged in loggedActions {
                        try await databaseClient.upsertCareAction(logged)
                        if logged.actionType == .water {
                            try await databaseClient.completePendingWaterChecks(logged.plantId)
                        }
                    }
                } catch {
                    chatLogger.error("Failed persisting chat turn updates: \(error.localizedDescription)")
                }
                if !updatedPlants.isEmpty || !loggedActions.isEmpty {
                    await send(.delegate(.plantsDidChange))
                }
            }

        case let .failure(error):
            state.pendingRetry = PendingChatRetry(
                message: sentMessage,
                attachedPhotoIds: attachedPhotoIds,
                errorMessage: error.consumerMessage(in: state.language)
            )
            return .none
        }
    }

    private func handleChipCareLogged(
        state: inout State,
        runId: UUID,
        plantId: String,
        summary: String,
        response: CareActionLogResponse?,
        queuedOffline: Bool
    ) -> Effect<Action> {
        guard state.inFlightRunID == runId else { return .none }
        state.inFlightRunID = nil
        if queuedOffline {
            state.hasPendingOfflineSync = true
        }
        if let updated = response?.updatedPlant,
           let idx = state.availablePlants.firstIndex(where: { $0.id == plantId }) {
            state.availablePlants[idx] = updated
        }
        let whisper = ChatTimelineItem(
            id: "whisper-\(uuid().uuidString.lowercased())",
            kind: .loggedWhisper(
                summaryText: summary,
                quietChange: response?.quietChange,
                isOfflineQueued: queuedOffline
            ),
            timestamp: now
        )
        appendItemAndCache(whisper, state: &state)
        let scope = state.conversationScope
        let seq = state.items.count
        return .merge(
            .run { _ in
                if let scope {
                    await persistTimelineItem(whisper, seq: seq, scope: scope)
                }
            },
            .send(.delegate(.plantsDidChange))
        )
    }

    private func handlePhotoIngestFinished(
        state: inout State,
        runId: UUID,
        imageData: Data,
        caption: String?,
        result: Result<PhotoIngestResponse, SaviaError>
    ) -> Effect<Action> {
        guard state.inFlightRunID == runId else { return .none }
        switch result {
        case let .success(ingest):
            if ingest.photoQuality != .clear {
                state.inFlightRunID = nil
                let strings = SaviaStrings(state.language)
                let guidance = ingest.retakeGuidance ?? strings.cameraBlurryFallbackBody
                let retakeChip = ActionChip(
                    id: "chip-retake-\(uuid().uuidString.lowercased())",
                    title: strings.chatRetakePhotoChip,
                    kind: .sendPhoto,
                    plantId: state.conversationScope?.plantId
                )
                let retakeItem = ChatTimelineItem(
                    id: "retake-\(uuid().uuidString.lowercased())",
                    kind: .assistantMessage(
                        text: guidance,
                        quickChips: [retakeChip],
                        actionCards: [],
                        quietChanges: []
                    ),
                    timestamp: now
                )
                appendItemAndCache(retakeItem, state: &state)
                return .none
            }

            state.thumbnailsByPhotoId[ingest.photo.id] = imageData
            let photoBubble = ChatTimelineItem(
                id: "photo-bubble-\(ingest.photo.id)",
                kind: .userPhoto(photoId: ingest.photo.id, imageData: imageData, caption: caption),
                timestamp: now
            )
            appendItemAndCache(photoBubble, state: &state)
            let photoSeq = state.items.count
            let photoScope = state.conversationScope
            state.inFlightRunID = nil

            let followUpText = caption ?? (
                state.language == .pl ? "Spójrz proszę na to zdjęcie." : "Here is a quick photo update."
            )
            let turnEffect = startChatTurn(
                state: &state,
                message: followUpText,
                attachedPhotoIds: [ingest.photo.id],
                appendUserBubble: false
            )
            return .merge(
                .run { _ in
                    if let photoScope {
                        await persistTimelineItem(photoBubble, seq: photoSeq, scope: photoScope)
                    }
                },
                turnEffect
            )

        case let .failure(error):
            state.inFlightRunID = nil
            state.pendingRetry = PendingChatRetry(
                message: caption ?? "",
                errorMessage: error.consumerMessage(in: state.language)
            )
            return .none
        }
    }

    private func executeSilentUndo(
        state: inout State,
        reference: QuietChangeReference
    ) -> Effect<Action> {
        state.activePopoverChange = nil
        let auditId = reference.auditId
        return .run { send in
            do {
                let response = try await undoReceiptClient.undo(auditId)
                if let restored = response.restoredPlant {
                    try await databaseClient.upsertPlant(restored)
                }
                if let revertedActionId = response.revertedActionId {
                    try await databaseClient.markCareActionReverted(revertedActionId, response.undoneAt)
                }
                await send(.undoCompleted(auditId: auditId, .success(response)))
            } catch let error as SaviaError {
                await send(.undoCompleted(auditId: auditId, .failure(error)))
            } catch {
                await send(.undoCompleted(auditId: auditId, .failure(.serverUnavailable)))
            }
        }
    }

    private func handleUndoCompleted(
        state: inout State,
        auditId: String,
        result: Result<UndoActionResponse, SaviaError>
    ) -> Effect<Action> {
        switch result {
        case let .success(response):
            markQuietChangeUndone(auditId: auditId, items: &state.items)
            if let threadId = state.conversationScope?.threadId {
                state.itemsByThreadId[threadId] = state.items
            }
            if let restored = response.restoredPlant,
               let idx = state.availablePlants.firstIndex(where: { $0.id == restored.id }) {
                state.availablePlants[idx] = restored
            }
            let note = ChatTimelineItem(
                id: "undo-note-\(uuid().uuidString.lowercased())",
                kind: .loggedWhisper(
                    summaryText: response.consumerConfirmation,
                    quietChange: nil,
                    isOfflineQueued: false
                ),
                timestamp: now
            )
            appendItemAndCache(note, state: &state)
            return .send(.delegate(.plantsDidChange))

        case let .failure(error):
            state.pendingRetry = PendingChatRetry(
                message: "",
                errorMessage: error.consumerMessage(in: state.language)
            )
            return .none
        }
    }

    private func handleQuickCareSheetDelegate(
        state: inout State,
        sheetAction: QuickCareSheetFeature.Action.Delegate
    ) -> Effect<Action> {
        state.quickCareSheet = nil
        switch sheetAction {
        case let .sendPhoto(data, caption):
            let draft = state.composerText.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedCaption = caption ?? (draft.isEmpty ? nil : draft)
            if caption == nil && !draft.isEmpty {
                state.composerText = ""
            }
            return startPhotoIngest(state: &state, rawData: data, caption: resolvedCaption)
        case let .logWatering(amountMl):
            let strings = SaviaStrings(state.language)
            let formatted = state.unit.formatVolume(ml: amountMl, language: state.language)
            let chip = ActionChip(
                id: "sheet-water-\(uuid().uuidString.lowercased())",
                title: strings.wateredVolume(formatted),
                kind: .logWater,
                amountMl: amountMl,
                plantId: state.conversationScope?.plantId ?? state.availablePlants.first?.id
            )
            return handleQuickChipTap(state: &state, chip: chip)
        case let .logSoilCheck(isDry):
            let strings = SaviaStrings(state.language)
            let chip = ActionChip(
                id: "sheet-soil-\(uuid().uuidString.lowercased())",
                title: isDry ? strings.chatSoilDryChip : strings.chatStillDampChip,
                kind: isDry ? .soilDry : .soilStillDamp,
                plantId: state.conversationScope?.plantId ?? state.availablePlants.first?.id
            )
            return handleQuickChipTap(state: &state, chip: chip)
        case .prefillOtherCare:
            state.composerText = state.language == .pl ? "Przycięto " : "I pruned "
            return .none
        case .dismiss:
            return .none
        }
    }

    func handleQuickChipTap(state: inout State, chip: ActionChip) -> Effect<Action> {
        switch chip.kind {
        case .sendPhoto:
            let plant = state.currentPlant
            let nowMs = Int64(now.timeIntervalSince1970 * 1000)
            let waterMl: Int? = plant.flatMap { candidate in
                candidate.canQuickWater(nowMs: nowMs) ? candidate.careProfile?.waterVolumeMl : nil
            }
            state.quickCareSheet = QuickCareSheetFeature.State(
                suggestedWaterMl: waterMl,
                activePlant: plant
            )
            return .none

        case .customReply, .snoozeCheck:
            let replyText = (chip.payloadText ?? chip.title)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !replyText.isEmpty else { return .none }
            return startChatTurn(
                state: &state,
                message: replyText,
                attachedPhotoIds: [],
                appendUserBubble: true
            )

        case .logWater, .soilStillDamp, .soilDry:
            break
        }

        guard state.inFlightRunID == nil else { return .none }
        let fallbackId = state.availablePlants.first?.id ?? MockBotanicalSeed.monsteraId
        let targetPlantId = chip.plantId ?? state.conversationScope?.plantId ?? fallbackId
        let roomId = state.conversationScope?.roomId
        let runId = uuid()
        state.inFlightRunID = runId
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let actionType: CareActionType = chip.kind == .logWater ? .water : .soilCheck
        let summary = chip.title
        let request = CareActionLogRequest(
            plantId: targetPlantId,
            roomId: roomId,
            actionType: actionType,
            amountMl: chip.amountMl,
            summary1Line: summary,
            source: .chatChip,
            performedAt: nowMs,
            idempotencyKey: runId.uuidString
        )

        return .run { send in
            do {
                let response = try await apiClient.logCareAction(request)
                do {
                    try await databaseClient.upsertCareAction(response.careAction)
                    if actionType == .water {
                        try await databaseClient.completePendingWaterChecks(targetPlantId)
                    }
                    if let updated = response.updatedPlant {
                        try await databaseClient.upsertPlant(updated)
                    }
                } catch {
                    chatLogger.error("Failed persisting chip care action: \(error.localizedDescription)")
                }
                await send(
                    .chipCareLogged(
                        runId: runId,
                        plantId: targetPlantId,
                        summary: summary,
                        response: response,
                        queuedOffline: false
                    )
                )
            } catch {
                let offlineAction = CareActionRecord(
                    id: "care-\(runId.uuidString.lowercased())",
                    userId: MockBotanicalSeed.userId,
                    plantId: targetPlantId,
                    roomId: roomId,
                    actionType: actionType,
                    amountMl: chip.amountMl,
                    summary1Line: summary,
                    source: .chatChip,
                    performedAt: nowMs,
                    updatedAt: nowMs
                )
                do {
                    try await databaseClient.upsertCareAction(offlineAction)
                    if actionType == .water {
                        try await databaseClient.completePendingWaterChecks(targetPlantId)
                    }
                } catch {
                    chatLogger.error("Failed persisting offline chip action: \(error.localizedDescription)")
                }
                do {
                    if let encoded = try? JSONEncoder().encode(request),
                       let json = String(data: encoded, encoding: .utf8) {
                        let item = OfflineQueueItem(
                            id: "offline-\(runId.uuidString.lowercased())",
                            kind: .careAction,
                            payloadJson: json,
                            idempotencyKey: runId.uuidString,
                            createdAt: nowMs
                        )
                        try await databaseClient.enqueueOfflineItem(item)
                    }
                } catch {
                    chatLogger.error("Failed queueing offline chip item: \(error.localizedDescription)")
                }
                await send(
                    .chipCareLogged(
                        runId: runId,
                        plantId: targetPlantId,
                        summary: summary,
                        response: nil,
                        queuedOffline: true
                    )
                )
            }
        }
    }

    func startPhotoIngest(state: inout State, rawData: Data, caption: String?) -> Effect<Action> {
        guard state.inFlightRunID == nil else { return .none }
        let runId = uuid()
        state.inFlightRunID = runId
        state.pendingRetry = nil
        let plantId = state.conversationScope?.plantId
        let roomId = state.conversationScope?.roomId
        let language = state.language
        let unit = state.unit

        return .run { send in
            do {
                let isBlurry = rawData.count < 120
                    || String(data: rawData, encoding: .utf8)?.contains("BLURRY_PHOTO") == true
                let request: PhotoIngestRequest
                if isBlurry {
                    request = PhotoIngestRequest(
                        plantId: plantId,
                        roomId: roomId,
                        kind: .chatAttachment,
                        fullJPEGData: rawData,
                        thumbJPEGData: rawData,
                        sha256: "blurry-\(runId.uuidString.lowercased())",
                        width: 100,
                        height: 100,
                        triggerOnboarding: false,
                        language: language,
                        measurementUnit: unit,
                        idempotencyKey: runId.uuidString
                    )
                } else {
                    let pair = try await mediaClient.compress(rawData)
                    request = PhotoIngestRequest(
                        plantId: plantId,
                        roomId: roomId,
                        kind: .chatAttachment,
                        fullJPEGData: pair.fullData,
                        thumbJPEGData: pair.thumbData,
                        sha256: pair.sha256,
                        width: pair.width,
                        height: pair.height,
                        triggerOnboarding: false,
                        language: language,
                        measurementUnit: unit,
                        idempotencyKey: runId.uuidString
                    )
                }
                let response = try await apiClient.ingestPhoto(request)
                do {
                    try await databaseClient.upsertPhoto(response.photo)
                } catch {
                    chatLogger.error("Failed persisting ingested photo: \(error.localizedDescription)")
                }
                await send(
                    .photoIngestFinished(
                        runId: runId,
                        imageData: request.fullJPEGData,
                        caption: caption,
                        .success(response)
                    )
                )
            } catch let error as SaviaError {
                await send(.photoIngestFinished(runId: runId, imageData: rawData, caption: caption, .failure(error)))
            } catch {
                await send(
                    .photoIngestFinished(
                        runId: runId,
                        imageData: rawData,
                        caption: caption,
                        .failure(.photoUnreadable)
                    )
                )
            }
        }
    }

    private func toggleStepAndPersist(
        state: inout State,
        itemId: String,
        cardId: String,
        stepId: String
    ) -> Effect<Action> {
        guard var item = state.items[id: itemId],
              let idx = state.items.index(id: itemId),
              case .assistantMessage(let text, let chips, var cards, let quietChanges) = item.kind,
              let cardIdx = cards.firstIndex(where: { $0.id == cardId }),
              let stepIdx = cards[cardIdx].steps.firstIndex(where: { $0.id == stepId }) else {
            return .none
        }
        cards[cardIdx].steps[stepIdx].isCompleted.toggle()
        item.kind = .assistantMessage(
            text: text,
            quickChips: chips,
            actionCards: cards,
            quietChanges: quietChanges
        )
        state.items[id: itemId] = item
        if let scope = state.conversationScope {
            state.itemsByThreadId[scope.threadId] = state.items
            let updatedItem = item
            let seq = idx + 1
            return .run { _ in
                await persistTimelineItem(updatedItem, seq: seq, scope: scope)
            }
        }
        return .none
    }

    private func handleConfirmationTap(
        state: inout State,
        itemId: String,
        cardId: String,
        confirmed: Bool
    ) -> Effect<Action> {
        guard var item = state.items[id: itemId],
              case .assistantMessage(let text, let chips, var cards, let quietChanges) = item.kind else {
            return .none
        }
        cards.removeAll { $0.id == cardId }
        item.kind = .assistantMessage(
            text: text,
            quickChips: chips,
            actionCards: cards,
            quietChanges: quietChanges
        )
        state.items[id: itemId] = item
        if let threadId = state.conversationScope?.threadId {
            state.itemsByThreadId[threadId] = state.items
        }
        let reply = confirmed
            ? (state.language == .pl ? "Potwierdzam usunięcie." : "Confirmed, please remove it.")
            : (state.language == .pl ? "Zostawmy tę roślinę." : "Keep this plant.")
        return startChatTurn(state: &state, message: reply, attachedPhotoIds: [], appendUserBubble: true)
    }

    func appendItemAndCache(_ item: ChatTimelineItem, state: inout State) {
        state.items.append(item)
        if let threadId = state.conversationScope?.threadId {
            state.itemsByThreadId[threadId] = state.items
        }
    }

    private func markQuietChangeUndone(auditId: String, items: inout IdentifiedArrayOf<ChatTimelineItem>) {
        for idx in items.indices {
            switch items[idx].kind {
            case .assistantMessage(let text, let chips, let cards, var changes):
                var changed = false
                for cIdx in changes.indices where changes[cIdx].auditId == auditId {
                    changes[cIdx].isUndone = true
                    changed = true
                }
                if changed {
                    items[idx].kind = .assistantMessage(
                        text: text,
                        quickChips: chips,
                        actionCards: cards,
                        quietChanges: changes
                    )
                }
            case .loggedWhisper(let summary, var change, let offline):
                if change?.auditId == auditId {
                    change?.isUndone = true
                    items[idx].kind = .loggedWhisper(
                        summaryText: summary,
                        quietChange: change,
                        isOfflineQueued: offline
                    )
                }
            default:
                break
            }
        }
    }
}
