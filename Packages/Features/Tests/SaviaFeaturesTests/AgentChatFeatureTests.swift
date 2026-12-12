import ComposableArchitecture
import CoreDomain
import CorePersistence
import CoreSync
import Dependencies
import Foundation
import SaviaFeatures
import SaviaMedia
import Testing

@MainActor
@Suite("AgentChatFeature Tests")
struct AgentChatFeatureTests {
    @Test("Anti-loop guard blocks concurrent double-sends and manual retry recovers after error")
    func antiLoopGuardAndManualRetry() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        let callCount = LockIsolated<Int>(0)
        let (gateStream, gateContinuation) = AsyncStream.makeStream(of: Void.self)
        let mock = MockAPIClient(nowMs: nowMs)
        var api = mock.asAPIClient()
        api.sendChatTurn = { request in
            let current = callCount.withValue { val -> Int in
                val += 1
                return val
            }
            if current == 1 {
                for await _ in gateStream { break }
                throw SaviaError.serverUnavailable
            }
            return try await mock.asAPIClient().sendChatTurn(request)
        }

        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        let monstera = try #require(plants.first)

        let store = TestStore(
            initialState: AgentChatFeature.State(
                conversationScope: .singlePlant(monstera),
                availableRooms: MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs),
                availablePlants: plants,
                composerText: "How is my Monstera doing?"
            )
        ) {
            AgentChatFeature()
        } withDependencies: {
            $0.apiClient = api
            $0.databaseClient = db
            $0.mediaClient = .previewValue
            $0.undoReceiptClient = .live(apiClient: api)
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        // Start turn #1 (held in-flight by gateStream)
        await store.send(.sendMessageTapped) {
            $0.inFlightRunID = UUID(0)
            $0.composerText = ""
        }

        // Concurrent double-send while inFlightRunID != nil is strictly ignored!
        await store.send(.sendQuickPrompt("Double tap attempt"))
        #expect(store.state.inFlightRunID == UUID(0))
        #expect(callCount.value <= 1)

        // Release turn #1 -> fails with serverUnavailable -> shows calm error banner (never auto-retries)
        gateContinuation.yield(())
        gateContinuation.finish()

        await store.receive(\.chatTurnResponse) {
            $0.inFlightRunID = nil
            $0.pendingRetry = PendingChatRetry(
                message: "How is my Monstera doing?",
                errorMessage: SaviaError.serverUnavailable.consumerMessage(in: .en)
            )
        }
        #expect(callCount.value == 1)

        // Explicit manual Retry succeeds
        await store.send(.retryTapped) {
            $0.pendingRetry = nil
            $0.inFlightRunID = UUID(1)
        }
        await store.receive(\.chatTurnResponse) {
            $0.inFlightRunID = nil
        }
        #expect(callCount.value == 2)
        #expect(store.state.pendingRetry == nil)
    }

    @Test("Quick chip watering + QuietChangePopover silent undo via UndoReceiptClient")
    func quickChipAndQuietChangeUndo() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        for room in MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs) {
            try await db.upsertRoom(room)
        }
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        for plant in plants {
            try await db.upsertPlant(plant)
        }
        let monstera = try #require(plants.first(where: { $0.id == MockBotanicalSeed.monsteraId }))
        let api = MockAPIClient(nowMs: nowMs).asAPIClient()
        let undoneAuditIds = LockIsolated<[String]>([])
        let undoClient = UndoReceiptClient(undo: { auditId in
            undoneAuditIds.withValue { $0.append(auditId) }
            return try await api.undoTool(auditId)
        })

        let store = TestStore(
            initialState: AgentChatFeature.State(
                conversationScope: .singlePlant(monstera),
                availableRooms: MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs),
                availablePlants: plants
            )
        ) {
            AgentChatFeature()
        } withDependencies: {
            $0.apiClient = api
            $0.undoReceiptClient = undoClient
            $0.databaseClient = db
            $0.mediaClient = .previewValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        let waterChip = ActionChip(
            id: "chip-water",
            title: "Watered 500 ml",
            kind: .logWater,
            amountMl: 500,
            plantId: monstera.id
        )

        await store.send(.quickChipTapped(waterChip))
        await store.receive(\.chipCareLogged)
        await store.receive(\.delegate.plantsDidChange)

        // Extract quiet change reference from logged whisper pill
        let whisperChange: QuietChangeReference? = store.state.items.compactMap { item -> QuietChangeReference? in
            if case let .loggedWhisper(_, change, _) = item.kind {
                return change
            }
            return nil
        }.first
        let changeRef = try #require(whisperChange)

        // Tap Change -> open QuietChangePopover -> tap Remove entry
        await store.send(.quietChangeTapped(changeRef)) {
            $0.activePopoverChange = changeRef
        }
        await store.send(.removeEntryTapped(changeRef)) {
            $0.activePopoverChange = nil
        }
        await store.receive(\.undoCompleted)
        await store.receive(\.delegate.plantsDidChange)

        #expect(undoneAuditIds.value == [changeRef.auditId])
        let restoredMonstera = store.state.availablePlants.first(where: { $0.id == monstera.id })
        #expect(restoredMonstera?.healthStatus == .actionNeeded)
        let activeCareActions = try await db.fetchCareActions(monstera.id, nil, 10)
        #expect(activeCareActions.isEmpty)
    }

    @Test("Room-wide watering skips recovering plants, handles mixed soil outcomes, and corrects volumes")
    func roomWideWateringAndConversationalCorrection() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        for room in rooms {
            try await db.upsertRoom(room)
        }
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        for plant in plants {
            try await db.upsertPlant(plant)
        }
        let livingRoom = try #require(rooms.first(where: { $0.id == MockBotanicalSeed.livingRoomId }))
        let api = MockAPIClient(nowMs: nowMs).asAPIClient()

        let store = TestStore(
            initialState: AgentChatFeature.State(
                conversationScope: .wholeRoom(livingRoom),
                availableRooms: rooms,
                availablePlants: plants,
                composerText: "I watered everything in Living Room"
            )
        ) {
            AgentChatFeature()
        } withDependencies: {
            $0.apiClient = api
            $0.undoReceiptClient = .live(apiClient: api)
            $0.databaseClient = db
            $0.mediaClient = .previewValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(.sendMessageTapped)
        await store.receive(\.chatTurnResponse)
        await store.receive(\.delegate.plantsDidChange)

        // Safe Living Room plants (Monstera + Golden Pothos) logged; recovering Fiddle Leaf Fig safely skipped!
        let lastAssistant = store.state.items.last
        guard case let .assistantMessage(text, _, _, changes) = lastAssistant?.kind else {
            Issue.record("Expected room-wide assistant reply")
            return
        }
        #expect(text.contains("2"))
        #expect(text.localizedCaseInsensitiveContains("skipped"))
        #expect(changes.count == 2)
        #expect(!changes.contains(where: { $0.plantId == MockBotanicalSeed.ficusId }))

        // Natural conversational correction ("Actually 300 ml")
        await store.send(.adjustInChatTapped(try #require(changes.first))) {
            $0.composerText = "Actually "
        }
        await store.send(.sendQuickPrompt("Actually 300 ml"))
        await store.receive(\.chatTurnResponse)
        guard case let .assistantMessage(correctionText, _, _, _) = store.state.items.last?.kind else {
            Issue.record("Expected correction reply")
            return
        }
        #expect(correctionText.contains("300 ml"))

        // Same-day guard prevents duplicate Monstera watering when already watered today,
        // while still logging damp soil for Golden Pothos.
        await store.send(.sendQuickPrompt("I watered Monstera in Living Room, but Golden Pothos was still damp"))
        await store.receive(\.chatTurnResponse)
        guard case let .assistantMessage(sameDayMixedText, _, _, sameDayMixedChanges) = store.state.items.last?.kind else {
            Issue.record("Expected mixed room reply")
            return
        }
        #expect(sameDayMixedChanges.count == 1)
        #expect(sameDayMixedText.localizedCaseInsensitiveContains("damp"))

        // Fresh day mixed-outcome room turn ("watered Monstera, but Pothos was still damp") logs both!
        let freshAPI = MockAPIClient(nowMs: nowMs).asAPIClient()
        let freshStore = TestStore(
            initialState: AgentChatFeature.State(
                conversationScope: .wholeRoom(livingRoom),
                availableRooms: rooms,
                availablePlants: plants
            )
        ) {
            AgentChatFeature()
        } withDependencies: {
            $0.apiClient = freshAPI
            $0.undoReceiptClient = .live(apiClient: freshAPI)
            $0.databaseClient = db
            $0.mediaClient = .previewValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        freshStore.exhaustivity = .off(showSkippedAssertions: false)
        await freshStore.send(.sendQuickPrompt("I watered Monstera in Living Room, but Golden Pothos was still damp"))
        await freshStore.receive(\.chatTurnResponse)
        guard case let .assistantMessage(mixedText, _, _, mixedChanges) = freshStore.state.items.last?.kind else {
            Issue.record("Expected fresh mixed room reply")
            return
        }
        #expect(mixedChanges.count == 2)
        #expect(mixedText.localizedCaseInsensitiveContains("damp"))
    }

    @Test("Blurry photo triggers calm retake guidance and offline quick chip queues silently")
    func blurryPhotoAndOfflineQueueFallback() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        for room in rooms { try await db.upsertRoom(room) }
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        for plant in plants { try await db.upsertPlant(plant) }
        let monstera = try #require(plants.first)

        var api = MockAPIClient(nowMs: nowMs).asAPIClient()
        api.logCareAction = { _ in throw SaviaError.offline }

        let store = TestStore(
            initialState: AgentChatFeature.State(
                conversationScope: .singlePlant(monstera),
                availableRooms: MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs),
                availablePlants: plants
            )
        ) {
            AgentChatFeature()
        } withDependencies: {
            $0.apiClient = api
            $0.undoReceiptClient = .live(apiClient: api)
            $0.databaseClient = db
            $0.mediaClient = .previewValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        // Submit blurry photo -> friendly retake guidance + Retake photo chip
        let blurryData = SamplePlantPhotoPreset.blurryTestShot.makeSampleJPEGData()
        await store.send(.photoAttachmentSubmitted(blurryData, caption: nil))
        await store.receive(\.photoIngestFinished)

        guard case let .assistantMessage(retakeText, chips, _, _) = store.state.items.last?.kind else {
            Issue.record("Expected retake guidance message")
            return
        }
        #expect(retakeText.lowercased().contains("blurry"))
        #expect(chips.contains(where: { $0.kind == .sendPhoto }))

        // Tap quick chip while offline -> queues locally and sets hasPendingOfflineSync
        let chip = ActionChip(id: "c1", title: "Watered 500 ml", kind: .logWater, amountMl: 500, plantId: monstera.id)
        await store.send(.quickChipTapped(chip))
        await store.receive(\.chipCareLogged) {
            $0.hasPendingOfflineSync = true
        }
        let queued = try await db.fetchPendingOfflineItems()
        #expect(queued.count == 1)
    }

    @Test("Custom reply clarification chips send a chat turn instead of logging a soil check")
    func customReplyClarificationChipSendsChatTurnNotSoilCheck() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        for room in rooms { try await db.upsertRoom(room) }
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        for plant in plants { try await db.upsertPlant(plant) }
        let monstera = try #require(plants.first)

        let sentMessages = LockIsolated<[String]>([])
        let careLogCalls = LockIsolated<Int>(0)
        let mock = MockAPIClient(nowMs: nowMs)
        var api = mock.asAPIClient()
        api.sendChatTurn = { request in
            sentMessages.withValue { $0.append(request.message) }
            return try await mock.asAPIClient().sendChatTurn(request)
        }
        api.logCareAction = { request in
            careLogCalls.withValue { $0 += 1 }
            return try await mock.asAPIClient().logCareAction(request)
        }

        let store = TestStore(
            initialState: AgentChatFeature.State(
                conversationScope: .singlePlant(monstera),
                availableRooms: MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs),
                availablePlants: plants
            )
        ) {
            AgentChatFeature()
        } withDependencies: {
            $0.apiClient = api
            $0.undoReceiptClient = .live(apiClient: api)
            $0.databaseClient = db
            $0.mediaClient = .previewValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        let clarificationChip = ActionChip(
            id: "clarify-sunday",
            title: "Move to Sunday",
            kind: .customReply,
            plantId: monstera.id,
            payloadText: "Move my Monstera reminder to Sunday"
        )
        await store.send(.quickChipTapped(clarificationChip))
        await store.receive(\.chatTurnResponse)

        #expect(sentMessages.value == ["Move my Monstera reminder to Sunday"])
        #expect(careLogCalls.value == 0)
    }

    @Test("Checklist starts unchecked on Day 0 and persists across plant scope switches")
    func checklistStartsUncheckedAndPersistsAcrossScopes() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        for room in rooms { try await db.upsertRoom(room) }
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        for plant in plants { try await db.upsertPlant(plant) }

        let ficus = try #require(plants.first(where: { $0.id == MockBotanicalSeed.ficusId }))
        let monstera = try #require(plants.first(where: { $0.id == MockBotanicalSeed.monsteraId }))
        let api = MockAPIClient(nowMs: nowMs).asAPIClient()

        let store = TestStore(
            initialState: AgentChatFeature.State(
                conversationScope: .singlePlant(ficus),
                availableRooms: rooms,
                availablePlants: plants
            )
        ) {
            AgentChatFeature()
        } withDependencies: {
            $0.apiClient = api
            $0.undoReceiptClient = .live(apiClient: api)
            $0.databaseClient = db
            $0.mediaClient = .previewValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(.onAppear)
        await store.receive(\.contextLoaded)
        await store.receive(\.persistedThreadLoaded)

        // All Day-0 recovery steps MUST start unchecked
        let firstItem = try #require(store.state.items.first)
        guard case let .assistantMessage(_, _, cards, _) = firstItem.kind,
              let card = cards.first,
              let step1 = card.steps.first else {
            Issue.record("Expected seeded diagnosis card")
            return
        }
        #expect(card.steps.allSatisfy { !$0.isCompleted })

        // Toggle Step 1 done -> switch to Monstera -> switch back to Ficus -> Step 1 stays done!
        await store.send(.toggleDiagnosisStep(itemId: firstItem.id, cardId: card.id, stepId: step1.id))
        await store.send(.selectScope(.singlePlant(monstera)))
        await store.receive(\.persistedThreadLoaded)
        await store.send(.selectScope(.singlePlant(ficus)))

        let restoredItem = try #require(store.state.items[id: firstItem.id])
        guard case let .assistantMessage(_, _, restoredCards, _) = restoredItem.kind else {
            Issue.record("Expected restored diagnosis item")
            return
        }
        #expect(restoredCards.first?.steps.first?.isCompleted == true)
    }

    @Test("Attaching photo preserves typed composer question and retry keeps attachedPhotoIds")
    func photoAttachmentPreservesComposerAndRetryKeepsPhotoIds() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        let ficus = try #require(plants.first(where: { $0.id == MockBotanicalSeed.ficusId }))

        let capturedRequests = LockIsolated<[ChatTurnRequest]>([])
        var api = MockAPIClient(nowMs: nowMs).asAPIClient()
        api.sendChatTurn = { request in
            capturedRequests.withValue { $0.append(request) }
            throw SaviaError.serverUnavailable
        }

        let store = TestStore(
            initialState: AgentChatFeature.State(
                conversationScope: .singlePlant(ficus),
                availableRooms: MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs),
                availablePlants: plants,
                composerText: "Are these brown spots from overwatering?"
            )
        ) {
            AgentChatFeature()
        } withDependencies: {
            $0.apiClient = api
            $0.undoReceiptClient = .live(apiClient: api)
            $0.databaseClient = db
            $0.mediaClient = .previewValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        let samplePhoto = SamplePlantPhotoPreset.fiddleLeafFig.makeSampleJPEGData()
        await store.send(.photoAttachmentSubmitted(samplePhoto, caption: nil)) {
            $0.composerText = ""
        }
        await store.receive(\.photoIngestFinished)
        await store.receive(\.chatTurnResponse)

        // First request carried Maya's typed question AND the uploaded photo ID
        let firstReq = try #require(capturedRequests.value.first)
        #expect(firstReq.message == "Are these brown spots from overwatering?")
        #expect(firstReq.attachedPhotoIds.count == 1)

        // Retry MUST preserve attachedPhotoIds
        let retry = try #require(store.state.pendingRetry)
        #expect(retry.attachedPhotoIds == firstReq.attachedPhotoIds)
        await store.send(.retryTapped)
        await store.receive(\.chatTurnResponse)
        #expect(capturedRequests.value.last?.attachedPhotoIds == firstReq.attachedPhotoIds)
    }

    @Test("Polish evening greeting avoids Dzień dobry at night and sanitizes duplicate Change suffix")
    func polishEveningGreetingAndQuietChangeSanitization() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 11
        comps.hour = 21
        comps.minute = 53
        let eveningDate = Calendar.current.date(from: comps) ?? Date()
        let pl = SaviaStrings(.pl)
        #expect(pl.timeAwareGreeting(at: eveningDate) == "Cześć!")

        comps.hour = 9
        let morningDate = Calendar.current.date(from: comps) ?? Date()
        #expect(pl.timeAwareGreeting(at: morningDate) == "Dzień dobry!")

        #expect(sanitizeQuietChangeSummary("Reminder set · Dec 19 · Change") == "Reminder set · Dec 19")
        #expect(sanitizeQuietChangeSummary("Przypomnienie: 19 gru · Zmień") == "Przypomnienie: 19 gru")
    }
}
