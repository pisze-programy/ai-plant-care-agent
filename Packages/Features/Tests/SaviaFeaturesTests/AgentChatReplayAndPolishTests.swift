import Clocks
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
@Suite("AgentChatFeature Replay Polling & Polish Tests")
struct AgentChatReplayAndPolishTests {
    @Test("In-progress replay polls pollRunResult with bounded backoff and renders hydrated reply")
    func inProgressReplayPollsAndRendersCompletedReply() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let clock = TestClock()
        let pollCount = LockIsolated<Int>(0)

        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        let monstera = try #require(plants.first(where: { $0.id == MockBotanicalSeed.monsteraId }))
        let threadId = ChatConversationScope.singlePlant(monstera).threadId
        let hydratedReply = makeHydratedMonsteraReply(threadId: threadId, plantId: monstera.id, nowMs: nowMs)

        var api = MockAPIClient(nowMs: nowMs).asAPIClient()
        api.sendChatTurn = { _ in
            ChatTurnResponse.pendingReplay(
                runId: "run-replay-100",
                threadId: threadId,
                runState: .executingTools,
                userId: MockBotanicalSeed.userId,
                nowMs: nowMs
            )
        }
        api.pollRunResult = { runId in
            #expect(runId == "run-replay-100")
            let attempt = pollCount.withValue { count -> Int in
                count += 1
                return count
            }
            let state: AIRunState = attempt == 1 ? .executingTools : (attempt == 2 ? .escalatedExpert : .completed)
            let run = AIRunRecord(
                id: runId,
                userId: MockBotanicalSeed.userId,
                threadId: threadId,
                idempotencyKey: runId,
                state: state,
                createdAt: nowMs,
                completedAt: state == .completed ? nowMs + 3_000 : nil
            )
            return PolledRunResult(run: run, response: state == .completed ? hydratedReply : nil)
        }

        let store = try makeTestStore(
            TestStoreConfig(
                scope: .singlePlant(monstera),
                rooms: rooms,
                plants: plants,
                composerText: "Should I water Monstera today?",
                api: api,
                clock: clock,
                now: fixedNow
            )
        )

        await store.send(.sendMessageTapped) {
            $0.inFlightRunID = UUID(0)
            $0.composerText = ""
        }

        await clock.advance(by: .milliseconds(500))
        #expect(pollCount.value == 1)
        #expect(store.state.inFlightRunID == UUID(0))

        await clock.advance(by: .seconds(1))
        #expect(pollCount.value == 2)
        #expect(store.state.inFlightRunID == UUID(0))

        await clock.advance(by: .milliseconds(1_500))
        await store.receive(\.chatTurnResponse) {
            $0.inFlightRunID = nil
        }

        #expect(pollCount.value == 3)
        guard case let .assistantMessage(text, chips, _, changes) = store.state.items.last?.kind else {
            Issue.record("Expected hydrated assistant message after polling completed")
            return
        }
        #expect(text == "Your Monstera is ready for 500 ml once the top feels dry.")
        #expect(chips.count == 1)
        #expect(changes.first?.auditId == "aud-100")
    }

    @Test("Polling caps at 6 attempts and surfaces calm retry banner when run never completes")
    func pollRunCapsAtSixAttempts() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let clock = TestClock()
        let pollCount = LockIsolated<Int>(0)

        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        let monstera = try #require(plants.first(where: { $0.id == MockBotanicalSeed.monsteraId }))
        let threadId = ChatConversationScope.singlePlant(monstera).threadId

        var api = MockAPIClient(nowMs: nowMs).asAPIClient()
        api.sendChatTurn = { _ in
            ChatTurnResponse.pendingReplay(runId: "run-stuck-6", threadId: threadId, runState: .queued, nowMs: nowMs)
        }
        api.pollRunResult = { runId in
            pollCount.withValue { $0 += 1 }
            let run = AIRunRecord(
                id: runId,
                userId: MockBotanicalSeed.userId,
                threadId: threadId,
                idempotencyKey: runId,
                state: .executingTools,
                createdAt: nowMs
            )
            return PolledRunResult(run: run, response: nil)
        }

        let store = try makeTestStore(
            TestStoreConfig(
                scope: .singlePlant(monstera),
                rooms: rooms,
                plants: plants,
                composerText: "Check my plant",
                api: api,
                clock: clock,
                now: fixedNow
            )
        )

        await store.send(.sendMessageTapped) {
            $0.inFlightRunID = UUID(0)
            $0.composerText = ""
        }

        await clock.advance(by: .milliseconds(500))
        await clock.advance(by: .seconds(1))
        for _ in 0 ..< 4 {
            await clock.advance(by: .milliseconds(1_500))
        }

        await store.receive(\.chatTurnResponse) {
            $0.inFlightRunID = nil
            $0.pendingRetry = PendingChatRetry(
                message: "Check my plant",
                errorMessage: SaviaError.serverUnavailable.consumerMessage(in: .en)
            )
        }
        #expect(pollCount.value == 6)
    }

    @Test("Polling stops immediately when GET /v1/runs/:id reports failed state")
    func pollRunStopsImmediatelyOnFailedRun() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let clock = TestClock()
        let pollCount = LockIsolated<Int>(0)

        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        let monstera = try #require(plants.first(where: { $0.id == MockBotanicalSeed.monsteraId }))
        let threadId = ChatConversationScope.singlePlant(monstera).threadId

        var api = MockAPIClient(nowMs: nowMs).asAPIClient()
        api.sendChatTurn = { _ in
            ChatTurnResponse.pendingReplay(runId: "run-fail-fast", threadId: threadId, runState: .queued, nowMs: nowMs)
        }
        api.pollRunResult = { runId in
            pollCount.withValue { $0 += 1 }
            let run = AIRunRecord(
                id: runId,
                userId: MockBotanicalSeed.userId,
                threadId: threadId,
                idempotencyKey: runId,
                state: .failed,
                errorCode: "TURN_EXECUTION_ERROR",
                createdAt: nowMs,
                completedAt: nowMs + 500
            )
            return PolledRunResult(run: run, response: nil)
        }

        let store = try makeTestStore(
            TestStoreConfig(
                scope: .singlePlant(monstera),
                rooms: rooms,
                plants: plants,
                composerText: "Check status",
                api: api,
                clock: clock,
                now: fixedNow
            )
        )

        await store.send(.sendMessageTapped) {
            $0.inFlightRunID = UUID(0)
            $0.composerText = ""
        }
        await clock.advance(by: .milliseconds(500))
        await store.receive(\.chatTurnResponse) {
            $0.inFlightRunID = nil
            $0.pendingRetry = PendingChatRetry(
                message: "Check status",
                errorMessage: SaviaError.serverUnavailable.consumerMessage(in: .en)
            )
        }
        #expect(pollCount.value == 1)
    }

    @Test("Switching plant or room scope mid-poll cancels polling cleanly and clears inFlightRunID")
    func switchingScopeAndClosingThreadCancelsInFlightPoll() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let clock = TestClock()
        let pollCount = LockIsolated<Int>(0)

        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        let monstera = try #require(plants.first(where: { $0.id == MockBotanicalSeed.monsteraId }))
        let livingRoom = try #require(rooms.first(where: { $0.id == MockBotanicalSeed.livingRoomId }))
        let threadId = ChatConversationScope.singlePlant(monstera).threadId

        var api = MockAPIClient(nowMs: nowMs).asAPIClient()
        api.sendChatTurn = { _ in
            ChatTurnResponse.pendingReplay(
                runId: "run-cancel-1",
                threadId: threadId,
                runState: .executingTools,
                nowMs: nowMs
            )
        }
        api.pollRunResult = { runId in
            pollCount.withValue { $0 += 1 }
            let run = AIRunRecord(
                id: runId,
                userId: MockBotanicalSeed.userId,
                threadId: threadId,
                idempotencyKey: runId,
                state: .executingTools,
                createdAt: nowMs
            )
            return PolledRunResult(run: run, response: nil)
        }

        let store = try makeTestStore(
            TestStoreConfig(
                scope: .singlePlant(monstera),
                rooms: rooms,
                plants: plants,
                composerText: "Quick soil check",
                api: api,
                clock: clock,
                now: fixedNow
            )
        )

        await store.send(.sendMessageTapped) {
            $0.inFlightRunID = UUID(0)
            $0.composerText = ""
        }
        await clock.advance(by: .milliseconds(500))
        #expect(pollCount.value == 1)
        #expect(store.state.inFlightRunID == UUID(0))

        await store.send(.selectScope(.wholeRoom(livingRoom))) {
            $0.conversationScope = .wholeRoom(livingRoom)
            $0.inFlightRunID = nil
        }
        await store.receive(\.persistedThreadLoaded)

        await clock.advance(by: .seconds(10))
        #expect(pollCount.value == 1)
        #expect(store.state.inFlightRunID == nil)

        await store.send(.sendQuickPrompt("Room status")) {
            $0.inFlightRunID = UUID(1)
        }
        await clock.advance(by: .milliseconds(500))
        #expect(pollCount.value == 2)

        await store.send(.backTapped) {
            $0.inFlightRunID = nil
        }
        await store.receive(\.delegate.dismiss)
        await clock.advance(by: .seconds(10))
        #expect(pollCount.value == 2)
    }
}

extension AgentChatReplayAndPolishTests {
    @Test("Neighbor reassurance uses singular verb for 1 healthy neighbor and plural for 2+ in EN and PL")
    func singularAndPluralNeighborReassuranceGrammar() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        let defaultPlants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        let ficus = try #require(defaultPlants.first(where: { $0.id == MockBotanicalSeed.ficusId }))

        let enSingular = try await loadSeededReassurance(
            plant: ficus,
            rooms: rooms,
            plants: defaultPlants,
            language: .en,
            now: fixedNow
        )
        #expect(enSingular.contains("Your Golden Pothos in the Living Room is healthy"))
        #expect(!enSingular.contains("are healthy"))

        let plSingular = try await loadSeededReassurance(
            plant: ficus,
            rooms: rooms,
            plants: defaultPlants,
            language: .pl,
            now: fixedNow
        )
        #expect(plSingular.contains("ma się świetnie"))
        #expect(!plSingular.contains("mają się świetnie"))

        let twoHealthyPlants = defaultPlants.map { plant -> PlantRecord in
            var copy = plant
            if copy.id == MockBotanicalSeed.monsteraId {
                copy.healthStatus = .healthy
            }
            return copy
        }
        let enPlural = try await loadSeededReassurance(
            plant: ficus,
            rooms: rooms,
            plants: twoHealthyPlants,
            language: .en,
            now: fixedNow
        )
        #expect(enPlural.contains("are healthy"))

        let plPlural = try await loadSeededReassurance(
            plant: ficus,
            rooms: rooms,
            plants: twoHealthyPlants,
            language: .pl,
            now: fixedNow
        )
        #expect(plPlural.contains("mają się świetnie"))
    }

    @Test("Reply chip filter drops photo chips everywhere and suppresses water chips after same-day watering")
    func replyChipFilteringPostWatering() {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        var monstera = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)[0]
        monstera.lastWateredAt = nowMs - 60_000

        let rawChips: [ActionChip] = [
            ActionChip(id: "c1", title: "Watered 490 ml", kind: .logWater, amountMl: 490, plantId: monstera.id),
            ActionChip(id: "c2", title: "Still damp", kind: .soilStillDamp, plantId: monstera.id),
            ActionChip(id: "c3", title: "Send photo", kind: .sendPhoto, plantId: monstera.id),
            ActionChip(id: "c4", title: "Remind me in 9 days", kind: .snoozeCheck, plantId: monstera.id),
            ActionChip(id: "c5", title: "Change date", kind: .customReply, plantId: monstera.id)
        ]

        let filtered = AgentChatFeature.filterReplyChips(
            rawChips,
            wateredPlantIds: [monstera.id],
            activePlant: monstera,
            nowMs: nowMs
        )
        #expect(filtered.map(\.kind) == [.customReply])
    }

    @Test("Diagnosis card advises checking roots and repotting when hasDrainageHole is false")
    func noDrainageStepTwoGuidanceInChat() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        let noDrainagePlant = PlantRecord(
            id: "plant-closed-pot",
            userId: MockBotanicalSeed.userId,
            roomId: MockBotanicalSeed.livingRoomId,
            nickname: "Closed Pot Ficus",
            speciesCommon: "Fiddle Leaf Fig",
            speciesScientific: "Ficus lyrata",
            careProfile: BotanicalCareProfile(
                canopySize: .medium,
                potDiameterCm: 20,
                potMaterial: .ceramicGlazed,
                hasDrainageHole: false,
                waterVolumeMl: 280,
                baseCheckIntervalDays: 10
            ),
            createdAt: nowMs,
            updatedAt: nowMs
        )
        let api = MockAPIClient(nowMs: nowMs, extraPlants: [noDrainagePlant]).asAPIClient()

        let store = try makeTestStore(
            TestStoreConfig(
                scope: .singlePlant(noDrainagePlant),
                rooms: rooms,
                plants: [noDrainagePlant],
                composerText: "Leaves have brown spots",
                api: api,
                clock: ImmediateClock(),
                now: fixedNow
            )
        )

        await store.send(.sendMessageTapped)
        await store.receive(\.chatTurnResponse)

        guard case let .assistantMessage(_, _, cards, _) = store.state.items.last?.kind,
              let step2 = cards.first?.steps.dropFirst().first else {
            Issue.record("Expected diagnosis plan card with Step 2")
            return
        }
        #expect(step2.title.lowercased().contains("roots"))
        #expect(step2.title.lowercased().contains("drainage holes"))
        #expect(!step2.title.lowercased().contains("saucer"))
    }

    private func makeHydratedMonsteraReply(
        threadId: String,
        plantId: String,
        nowMs: Int64
    ) -> ChatTurnResponse {
        ChatTurnResponse(
            runId: "run-replay-100",
            threadId: threadId,
            assistantMessage: AIMessageRecord(
                id: "msg-hydrated-100",
                userId: MockBotanicalSeed.userId,
                threadId: threadId,
                seq: 1,
                role: .assistant,
                contentText: "Your Monstera is ready for 500 ml once the top feels dry.",
                createdAt: nowMs + 3_000
            ),
            quickChips: [
                ActionChip(
                    id: "chip-water-100",
                    title: "Watered 500 ml",
                    kind: .logWater,
                    amountMl: 500,
                    plantId: plantId
                )
            ],
            quietChanges: [
                QuietChangeReference(auditId: "aud-100", summaryText: "Reminder set · Dec 19", plantId: plantId)
            ]
        )
    }

    private struct TestStoreConfig {
        let scope: ChatConversationScope
        let rooms: [RoomRecord]
        let plants: [PlantRecord]
        let composerText: String
        let api: APIClient
        let clock: any Clock<Duration>
        let now: Date
    }

    private func makeTestStore(_ config: TestStoreConfig) throws -> TestStoreOf<AgentChatFeature> {
        let db = try DatabaseClient.inMemory()
        let store = TestStore(
            initialState: AgentChatFeature.State(
                conversationScope: config.scope,
                availableRooms: config.rooms,
                availablePlants: config.plants,
                composerText: config.composerText
            )
        ) {
            AgentChatFeature()
        } withDependencies: {
            $0.apiClient = config.api
            $0.continuousClock = config.clock
            $0.databaseClient = db
            $0.mediaClient = .previewValue
            $0.undoReceiptClient = .live(apiClient: config.api)
            $0.date.now = config.now
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)
        return store
    }

    private func loadSeededReassurance(
        plant: PlantRecord,
        rooms: [RoomRecord],
        plants: [PlantRecord],
        language: AppLanguage,
        now: Date
    ) async throws -> String {
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs, language: language))
        for room in rooms { try await db.upsertRoom(room) }
        for item in plants { try await db.upsertPlant(item) }

        var initialState = AgentChatFeature.State(
            conversationScope: .singlePlant(plant),
            availableRooms: rooms,
            availablePlants: plants
        )
        initialState.$language.withLock { $0 = language }

        let api = MockAPIClient(nowMs: nowMs).asAPIClient()
        let store = TestStore(initialState: initialState) {
            AgentChatFeature()
        } withDependencies: {
            $0.apiClient = api
            $0.databaseClient = db
            $0.mediaClient = .previewValue
            $0.undoReceiptClient = .live(apiClient: api)
            $0.date.now = now
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(.onAppear)
        await store.receive(\.contextLoaded)
        await store.receive(\.persistedThreadLoaded)

        defer {
            store.state.$language.withLock { $0 = .en }
        }

        guard case let .assistantMessage(_, _, cards, _) = store.state.items.first?.kind,
              let reassurance = cards.first?.roomReassurance else {
            Issue.record("Expected seeded recovery card with room reassurance")
            return ""
        }
        return reassurance
    }
}
