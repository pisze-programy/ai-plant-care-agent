import ComposableArchitecture
import CoreDomain
import CorePersistence
import CoreSync
import Foundation
import SaviaMedia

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

        case let .contextLoaded(rooms, plants, pendingOffline, loadedAt):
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
            if state.items.isEmpty {
                seedInitialConversationIfNeeded(state: &state)
            }
            return .none

        case let .selectScope(newScope):
            guard state.conversationScope != newScope else { return .none }
            state.conversationScope = newScope
            state.items = []
            state.pendingRetry = nil
            seedInitialConversationIfNeeded(state: &state)
            return .none

        case .backTapped:
            return .send(.delegate(.dismiss))

        case .openJournalTapped:
            if let room = state.currentRoom {
                return .send(.delegate(.openRoomJournal(room)))
            }
            return .none

        default:
            return nil
        }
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

        case let .chatTurnResponse(runId, result):
            return handleChatTurnResponse(state: &state, runId: runId, result: result)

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
            return startPhotoIngest(state: &state, rawData: rawData, caption: caption)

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
            toggleStep(state: &state, itemId: itemId, cardId: cardId, stepId: stepId)
            return .none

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
            let ml = state.currentPlant?.careProfile?.waterVolumeMl ?? 500
            state.quickCareSheet = QuickCareSheetFeature.State(
                suggestedWaterMl: ml,
                plantName: state.currentPlant?.nickname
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
        result: Result<ChatTurnResponse, SaviaError>
    ) -> Effect<Action> {
        guard state.inFlightRunID == runId else { return .none }
        state.inFlightRunID = nil

        switch result {
        case let .success(response):
            let createdAt = Date(timeIntervalSince1970: Double(response.assistantMessage.createdAt) / 1000.0)
            let assistantItem = ChatTimelineItem(
                id: response.assistantMessage.id,
                kind: .assistantMessage(
                    text: response.assistantMessage.contentText,
                    quickChips: response.quickChips,
                    actionCards: response.actionCards,
                    quietChanges: response.quietChanges
                ),
                timestamp: createdAt
            )
            state.items.append(assistantItem)

            for plant in response.updatedPlants {
                if let idx = state.availablePlants.firstIndex(where: { $0.id == plant.id }) {
                    state.availablePlants[idx] = plant
                }
            }

            let updatedPlants = response.updatedPlants
            let loggedActions = response.loggedActions
            let messageRecord = response.assistantMessage
            return .run { send in
                try? await databaseClient.upsertMessage(messageRecord)
                for plant in updatedPlants {
                    try? await databaseClient.upsertPlant(plant)
                }
                for logged in loggedActions {
                    try? await databaseClient.upsertCareAction(logged)
                }
                if !updatedPlants.isEmpty || !loggedActions.isEmpty {
                    await send(.delegate(.plantsDidChange))
                }
            }

        case let .failure(error):
            let lastUserText = lastUserMessageText(in: state.items)
            state.pendingRetry = PendingChatRetry(
                message: lastUserText,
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
        state.items.append(whisper)
        return .send(.delegate(.plantsDidChange))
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
                state.items.append(
                    ChatTimelineItem(
                        id: "retake-\(uuid().uuidString.lowercased())",
                        kind: .assistantMessage(
                            text: guidance,
                            quickChips: [retakeChip],
                            actionCards: [],
                            quietChanges: []
                        ),
                        timestamp: now
                    )
                )
                return .none
            }

            state.items.append(
                ChatTimelineItem(
                    id: "photo-bubble-\(ingest.photo.id)",
                    kind: .userPhoto(photoId: ingest.photo.id, imageData: imageData, caption: caption),
                    timestamp: now
                )
            )
            state.inFlightRunID = nil
            let followUpText = caption ?? (
                state.language == .pl ? "Spójrz proszę na to zdjęcie." : "Here is a quick photo update."
            )
            return startChatTurn(
                state: &state,
                message: followUpText,
                attachedPhotoIds: [ingest.photo.id],
                appendUserBubble: false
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
                    try? await databaseClient.upsertPlant(restored)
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
            if let restored = response.restoredPlant,
               let idx = state.availablePlants.firstIndex(where: { $0.id == restored.id }) {
                state.availablePlants[idx] = restored
            }
            state.items.append(
                ChatTimelineItem(
                    id: "undo-note-\(uuid().uuidString.lowercased())",
                    kind: .loggedWhisper(
                        summaryText: response.consumerConfirmation,
                        quietChange: nil,
                        isOfflineQueued: false
                    ),
                    timestamp: now
                )
            )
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
            return startPhotoIngest(state: &state, rawData: data, caption: caption)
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
        case .logSoilCheck:
            let strings = SaviaStrings(state.language)
            let chip = ActionChip(
                id: "sheet-soil-\(uuid().uuidString.lowercased())",
                title: strings.chatStillDampChip,
                kind: .soilStillDamp,
                plantId: state.conversationScope?.plantId ?? state.availablePlants.first?.id
            )
            return handleQuickChipTap(state: &state, chip: chip)
        case .prefillOtherCare:
            state.composerText = state.language == .pl ? "Przycięłam " : "I pruned "
            return .none
        case .dismiss:
            return .none
        }
    }

    func startChatTurn(
        state: inout State,
        message: String,
        attachedPhotoIds: [String],
        appendUserBubble: Bool
    ) -> Effect<Action> {
        guard state.inFlightRunID == nil else { return .none }
        let runId = uuid()
        state.inFlightRunID = runId
        state.pendingRetry = nil
        if appendUserBubble {
            state.composerText = ""
            state.items.append(
                ChatTimelineItem(
                    id: "user-\(runId.uuidString.lowercased())",
                    kind: .userMessage(text: message),
                    timestamp: now
                )
            )
        }

        let request = ChatTurnRequest(
            threadId: state.conversationScope?.threadId,
            plantId: state.conversationScope?.plantId,
            roomId: state.conversationScope?.roomId,
            message: message,
            attachedPhotoIds: attachedPhotoIds,
            language: state.language,
            measurementUnit: state.unit,
            idempotencyKey: runId.uuidString
        )

        return .run { send in
            do {
                let response = try await apiClient.sendChatTurn(request)
                await send(.chatTurnResponse(runId: runId, .success(response)))
            } catch let error as SaviaError {
                await send(.chatTurnResponse(runId: runId, .failure(error)))
            } catch {
                await send(.chatTurnResponse(runId: runId, .failure(.serverUnavailable)))
            }
        }
    }

    func handleQuickChipTap(state: inout State, chip: ActionChip) -> Effect<Action> {
        switch chip.kind {
        case .sendPhoto:
            let ml = state.currentPlant?.careProfile?.waterVolumeMl ?? 500
            state.quickCareSheet = QuickCareSheetFeature.State(
                suggestedWaterMl: ml,
                plantName: state.currentPlant?.nickname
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
                try? await databaseClient.upsertCareAction(response.careAction)
                if let updated = response.updatedPlant {
                    try? await databaseClient.upsertPlant(updated)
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
                try? await databaseClient.upsertCareAction(offlineAction)
                if let encoded = try? JSONEncoder().encode(request),
                   let json = String(data: encoded, encoding: .utf8) {
                    let item = OfflineQueueItem(
                        id: "offline-\(runId.uuidString.lowercased())",
                        kind: .careAction,
                        payloadJson: json,
                        idempotencyKey: runId.uuidString,
                        createdAt: nowMs
                    )
                    try? await databaseClient.enqueueOfflineItem(item)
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
                try? await databaseClient.upsertPhoto(response.photo)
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

    private func toggleStep(state: inout State, itemId: String, cardId: String, stepId: String) {
        guard var item = state.items[id: itemId],
              case .assistantMessage(let text, let chips, var cards, let quietChanges) = item.kind,
              let cardIdx = cards.firstIndex(where: { $0.id == cardId }),
              let stepIdx = cards[cardIdx].steps.firstIndex(where: { $0.id == stepId }) else {
            return
        }
        cards[cardIdx].steps[stepIdx].isCompleted.toggle()
        item.kind = .assistantMessage(
            text: text,
            quickChips: chips,
            actionCards: cards,
            quietChanges: quietChanges
        )
        state.items[id: itemId] = item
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
        let reply = confirmed
            ? (state.language == .pl ? "Potwierdzam usunięcie." : "Confirmed, please remove it.")
            : (state.language == .pl ? "Zostawmy tę roślinę." : "Keep this plant.")
        return startChatTurn(state: &state, message: reply, attachedPhotoIds: [], appendUserBubble: true)
    }

    func seedInitialConversationIfNeeded(state: inout State) {
        guard let scope = state.conversationScope else { return }
        switch scope {
        case let .singlePlant(plant):
            if plant.healthStatus == .watch || plant.careProfile?.activeRecoveryPlan != nil {
                state.items = [makeFicusHelpItem(plant: plant, state: state)]
            } else {
                state.items = [makeMorningCheckInItem(plant: plant, state: state)]
            }
        case let .wholeRoom(room):
            state.items = [makeRoomScopeIntroItem(room: room, state: state)]
        }
    }

    private func makeFicusHelpItem(plant: PlantRecord, state: State) -> ChatTimelineItem {
        let strings = SaviaStrings(state.language)
        let depth = state.unit.formatDepth(cm: 5.0, language: state.language)
        let card = ActionCard(
            id: "seed-diagnosis-\(plant.id)",
            kind: .diagnosisPlan,
            title: strings.text(
                en: "Too much moisture & winter light",
                pl: "Zbyt wilgotna ziemia i zimowe światło"
            ),
            roomReassurance: strings.text(
                en: "Good news — your Monstera and Golden Pothos look healthy, so it is not spreading.",
                pl: "Dobra wiadomość — Twoja Monstera i Epipremnum wyglądają zdrowo, więc to się nie przenosi."
            ),
            steps: [
                DiagnosisStep(
                    id: "s1",
                    title: strings.text(
                        en: "Skip watering until top \(depth) feels dry",
                        pl: "Wstrzymaj podlewanie aż górne \(depth) przeschnie"
                    ),
                    isCompleted: true
                ),
                DiagnosisStep(
                    id: "s2",
                    title: strings.text(
                        en: "Empty saucer 10 min after watering",
                        pl: "Wylej wodę z podstawki po 10 minutach"
                    )
                ),
                DiagnosisStep(
                    id: "s3",
                    title: strings.text(
                        en: "Send a quick follow-up photo in 4 days",
                        pl: "Wyślij krótkie zdjęcie kontrolne za 4 dni"
                    )
                )
            ],
            sourceAttribution: strings.text(
                en: "Care notes verified with RHS",
                pl: "Wskazówki potwierdzone przez RHS"
            ),
            comparison: PhotoComparisonPayload(
                title: strings.text(en: "Your Ficus · Nov 28 → Today", pl: "Twój Fikus · 28 lis → Dziś"),
                earlierPhotoId: "photo-ficus-nov28",
                recentPhotoId: "photo-ficus-today",
                earlierLabel: strings.text(en: "Nov 28", pl: "28 lis"),
                recentLabel: strings.chatTodayLabel,
                observationNote: strings.text(
                    en: "The lower leaf edge has yellowed over the last two weeks while soil stayed cool.",
                    pl: "Brzeg dolnego liścia zżółkł przez ostatnie dwa tygodnie przy chłodnej ziemi."
                )
            )
        )
        return ChatTimelineItem(
            id: "seed-help-\(plant.id)",
            kind: .assistantMessage(
                text: strings.text(
                    en: "I compared today's leaf check with late November. Here is a calm recovery plan.",
                    pl: "Porównałam dzisiejszy stan z końcem listopada. Oto spokojny plan powrotu do formy."
                ),
                quickChips: [],
                actionCards: [card],
                quietChanges: []
            ),
            timestamp: state.currentDate
        )
    }

    private func makeMorningCheckInItem(plant: PlantRecord, state: State) -> ChatTimelineItem {
        let strings = SaviaStrings(state.language)
        let volumeMl = plant.careProfile?.waterVolumeMl ?? 500
        let formatted = state.unit.formatVolume(ml: volumeMl, language: state.language)
        let interval = plant.careProfile?.baseCheckIntervalDays ?? 8
        let greeting = strings.text(
            en: "It has been \(interval) days since \(plant.nickname)'s last watering. "
                + "If the top soil feels dry, pour about \(formatted) today.",
            pl: "Dzień dobry! Minęło \(strings.dayCount(interval)) od ostatniego podlania (\(plant.nickname)). "
                + "Jeśli ziemia z wierzchu jest sucha, wlej dziś ok. \(formatted)."
        )
        let chips = [
            ActionChip(
                id: "seed-water-\(plant.id)",
                title: strings.wateredVolume(formatted),
                kind: .logWater,
                amountMl: volumeMl,
                plantId: plant.id
            ),
            ActionChip(
                id: "seed-damp-\(plant.id)",
                title: strings.chatStillDampChip,
                kind: .soilStillDamp,
                plantId: plant.id
            ),
            ActionChip(
                id: "seed-photo-\(plant.id)",
                title: strings.chatSendPhotoChip,
                kind: .sendPhoto,
                plantId: plant.id
            )
        ]
        return ChatTimelineItem(
            id: "seed-checkin-\(plant.id)",
            kind: .assistantMessage(
                text: greeting,
                quickChips: chips,
                actionCards: [],
                quietChanges: []
            ),
            timestamp: state.currentDate
        )
    }

    private func makeRoomScopeIntroItem(room: RoomRecord, state: State) -> ChatTimelineItem {
        let strings = SaviaStrings(state.language)
        let roomLabel = strings.localizedRoomName(room.name)
        let count = state.availablePlants.filter { $0.roomId == room.id }.count
        let greeting = strings.text(
            en: "You are chatting about \(roomLabel) (\(strings.plantCount(count))). "
                + "Tell me if you watered the room or want to adjust reminders.",
            pl: "Rozmawiasz o pokoju \(roomLabel) (\(strings.plantCount(count))). "
                + "Daj znać, jeśli podlałeś wszystkie rośliny lub chcesz coś zmienić."
        )
        return ChatTimelineItem(
            id: "seed-room-\(room.id)",
            kind: .assistantMessage(
                text: greeting,
                quickChips: [],
                actionCards: [],
                quietChanges: []
            ),
            timestamp: state.currentDate
        )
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

    private func lastUserMessageText(in items: IdentifiedArrayOf<ChatTimelineItem>) -> String {
        for item in items.reversed() {
            if case let .userMessage(text) = item.kind {
                return text
            }
        }
        return ""
    }
}
