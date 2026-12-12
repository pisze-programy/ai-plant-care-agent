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
@Suite("RoomsFeedFeature Tests")
struct RoomsFeedFeatureTests {
    @Test("1-tap Today watering marks plant healthy and updates WidgetKit snapshot")
    func oneTapWateringMarksHealthy() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        for room in MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs) {
            try await db.upsertRoom(room)
        }
        let seedPlants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        for plant in seedPlants {
            try await db.upsertPlant(plant)
        }

        let capturedSnapshots = LockIsolated<[SaviaWidgetSnapshot]>([])
        let monstera = try #require(seedPlants.first(where: { $0.id == MockBotanicalSeed.monsteraId }))

        let store = TestStore(
            initialState: RoomsFeedFeature.State(
                rooms: MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs),
                plants: seedPlants,
                currentDate: fixedNow
            )
        ) {
            RoomsFeedFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = MockAPIClient(nowMs: nowMs).asAPIClient()
            $0.mediaClient = .previewValue
            $0.widgetClient = WidgetClient(
                updateSnapshot: { snapshot in
                    capturedSnapshots.withValue { $0.append(snapshot) }
                },
                reloadTimelines: {}
            )
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }

        store.exhaustivity = .off(showSkippedAssertions: false)
        #expect(store.state.duePlants.count == 2) // Monstera (actionNeeded) + Ficus (watch)

        await store.send(.waterPlantTapped(monstera)) {
            $0.wateringPlantIds = [monstera.id]
        }
        await store.receive(\.waterPlantCompleted) {
            $0.wateringPlantIds = []
        }

        // Monstera is now healthy with updated watering timestamps; only Ficus remains due
        let updatedMonstera = try #require(store.state.plants.first(where: { $0.id == monstera.id }))
        #expect(updatedMonstera.healthStatus == .healthy)
        #expect(updatedMonstera.lastWateredAt == nowMs)
        #expect(updatedMonstera.nextCheckAt == nowMs + 9 * 86_400_000)
        #expect(!updatedMonstera.canQuickWater(nowMs: nowMs))
        #expect(store.state.duePlants.count == 1)
        #expect(store.state.waterDuePlants.isEmpty)
        #expect(store.state.watchingDuePlants.count == 1)
        #expect(store.state.duePlants.first?.id == MockBotanicalSeed.ficusId)
        #expect(capturedSnapshots.value.last?.duePlants.count == 1)
    }

    @Test("Smart Silence activates when every plant in the home is happy")
    func smartSilenceWhenAllHealthy() async {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let happyPlant = PlantRecord(
            id: "plant-happy",
            userId: MockBotanicalSeed.userId,
            roomId: MockBotanicalSeed.livingRoomId,
            nickname: "Golden Pothos",
            healthStatus: .healthy,
            lastWateredAt: nowMs - 86_400_000 * 2,
            nextCheckAt: nowMs + 86_400_000 * 5,
            createdAt: nowMs - 86_400_000 * 20,
            updatedAt: nowMs
        )
        let state = RoomsFeedFeature.State(
            rooms: MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs),
            plants: [happyPlant],
            currentDate: fixedNow
        )

        #expect(!state.isEmpty)
        #expect(state.duePlants.isEmpty)
    }

    @Test("Offline watering queues locally in SQLite and shows calm offline banner")
    func offlineWateringQueuesLocally() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        for room in MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs) {
            try await db.upsertRoom(room)
        }
        let seedPlants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        for plant in seedPlants {
            try await db.upsertPlant(plant)
        }
        let monstera = try #require(seedPlants.first(where: { $0.id == MockBotanicalSeed.monsteraId }))

        var offlineAPI = MockAPIClient(nowMs: nowMs).asAPIClient()
        offlineAPI.logCareAction = { _ in throw SaviaError.offline }

        let store = TestStore(
            initialState: RoomsFeedFeature.State(
                rooms: MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs),
                plants: seedPlants,
                currentDate: fixedNow
            )
        ) {
            RoomsFeedFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = offlineAPI
            $0.mediaClient = .previewValue
            $0.widgetClient = .testValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }

        await store.send(.waterPlantTapped(monstera)) {
            $0.wateringPlantIds = [monstera.id]
        }
        await store.receive(\.waterPlantCompleted) {
            $0.wateringPlantIds = []
            $0.pendingOfflineCount = 1
            $0.calmNotice = SaviaStrings(.en).offlineBannerCaption
            if let idx = $0.plants.firstIndex(where: { $0.id == monstera.id }) {
                $0.plants[idx].healthStatus = .healthy
                $0.plants[idx].lastWateredAt = nowMs
                $0.plants[idx].nextCheckAt = nowMs + 9 * 86_400_000
                $0.plants[idx].updatedAt = nowMs
            }
        }

        let queued = try await db.fetchPendingOfflineItems()
        #expect(queued.count == 1)
        #expect(queued.first?.kind == .careAction)
    }

    @Test("Paused or recovering plant refuses 1-tap watering and watering completes local water_check jobs")
    func pausedPlantRefusesQuickWaterAndWateringCompletesPendingJob() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()
        try await db.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        for room in MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs) {
            try await db.upsertRoom(room)
        }
        let seedPlants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        for plant in seedPlants {
            try await db.upsertPlant(plant)
        }
        for job in MockBotanicalSeed.makeDefaultProactiveJobs(nowMs: nowMs) {
            try await db.upsertProactiveJob(job)
        }

        // Plant marked .actionNeeded by backend but paused with waterVolumeMl = nil
        let pausedProfile = BotanicalCareProfile(waterVolumeMl: nil, baseCheckIntervalDays: 6)
        let pausedFicus = PlantRecord(
            id: "plant-paused-ficus",
            userId: MockBotanicalSeed.userId,
            roomId: MockBotanicalSeed.livingRoomId,
            nickname: "Fiddle Leaf Fig",
            careProfile: pausedProfile,
            healthStatus: .actionNeeded,
            createdAt: nowMs - 86_400_000 * 20,
            updatedAt: nowMs
        )
        let monstera = try #require(seedPlants.first(where: { $0.id == MockBotanicalSeed.monsteraId }))
        let careLogCalls = LockIsolated<[String]>([])
        var api = MockAPIClient(nowMs: nowMs).asAPIClient()
        let baseLog = api.logCareAction
        api.logCareAction = { req in
            careLogCalls.withValue { $0.append(req.plantId) }
            return try await baseLog(req)
        }

        let store = TestStore(
            initialState: RoomsFeedFeature.State(
                rooms: MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs),
                plants: [monstera, pausedFicus],
                currentDate: fixedNow
            )
        ) {
            RoomsFeedFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = api
            $0.mediaClient = .previewValue
            $0.widgetClient = .testValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        // Paused plant MUST NOT quick-water; opens chat instead
        #expect(!RoomsFeedFeature.isSafeToQuickWater(pausedFicus))
        await store.send(.waterPlantTapped(pausedFicus))
        await store.receive(\.delegate.openPlantChat)
        #expect(careLogCalls.value.isEmpty)

        // Normal due Monstera waters cleanly AND completes local pending water_check job
        #expect(RoomsFeedFeature.isSafeToQuickWater(monstera))
        await store.send(.waterPlantTapped(monstera))
        await store.receive(\.waterPlantCompleted)
        #expect(careLogCalls.value == [monstera.id])
        let remainingJobs = try await db.fetchUpcomingProactiveJobs(nil)
        #expect(!remainingJobs.contains(where: { $0.plantId == monstera.id && $0.jobType == .waterCheck }))
    }

    @Test("Every plant appears exactly once on Home across Today and Room cards")
    func everyPlantAppearsExactlyOnceOnHome() {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        let state = RoomsFeedFeature.State(rooms: rooms, plants: plants, currentDate: fixedNow)

        let dueIds = state.duePlantIds
        #expect(dueIds.count == 2)
        #expect(state.waterDuePlants.map(\.id) == [MockBotanicalSeed.monsteraId])
        #expect(state.watchingDuePlants.map(\.id) == [MockBotanicalSeed.ficusId])
        #expect(state.duePlants(inRoomId: MockBotanicalSeed.livingRoomId).count == 2)

        var renderedIds = Array(dueIds)
        for room in rooms {
            let roomRows = state.nonDuePlants(inRoomId: room.id)
            for plant in roomRows {
                #expect(!dueIds.contains(plant.id))
                renderedIds.append(plant.id)
            }
        }
        #expect(Set(renderedIds).count == renderedIds.count)
        #expect(Set(renderedIds) == Set(plants.map(\.id)))
    }
}
