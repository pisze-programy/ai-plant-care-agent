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
    }

    @Test("Room-wide watering turn and conversational correction update plants atomically")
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

        // All 3 Living Room plants logged in one atomic turn
        let lastAssistant = store.state.items.last
        guard case let .assistantMessage(text, _, _, changes) = lastAssistant?.kind else {
            Issue.record("Expected room-wide assistant reply")
            return
        }
        #expect(text.contains("3"))
        #expect(changes.count == 3)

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
    }

    @Test("Blurry photo triggers calm retake guidance and offline quick chip queues silently")
    func blurryPhotoAndOfflineQueueFallback() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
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
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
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
}
