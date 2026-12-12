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
@Suite("PlantDetailFeature Tests")
struct PlantDetailFeatureTests {
    @Test("Safe plant detail computes 8-bar rhythm, logs watering, and removes care entry")
    func safePlantWateringAndCareTimelineManagement() async throws {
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
        for action in MockBotanicalSeed.makeDefaultCareActions(nowMs: nowMs) {
            try await db.upsertCareAction(action)
        }

        let monstera = try #require(plants.first(where: { $0.id == MockBotanicalSeed.monsteraId }))
        let api = MockAPIClient(nowMs: nowMs).asAPIClient()

        let store = TestStore(
            initialState: PlantDetailFeature.State(
                plant: monstera,
                roomName: "Living Room",
                currentDate: fixedNow
            )
        ) {
            PlantDetailFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = api
            $0.mediaClient = .previewValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(.onAppear)
        await store.receive(\.detailsLoaded)

        #expect(!store.state.isResting)
        #expect(store.state.canWaterToday)
        #expect(store.state.wateringIntervals.count == 8)
        #expect(store.state.wateringIntervals.last?.isLatest == true)
        #expect(store.state.daysSinceWatering == 9)
        #expect(!store.state.rememberedNotes.isEmpty)
        #expect(store.state.careActions.count == 1)

        // Primary watering button logs care action & marks plant healthy
        await store.send(.waterPlantTapped) {
            $0.isWatering = true
        }
        await store.receive(\.waterPlantCompleted) {
            $0.isWatering = false
            $0.justWatered = true
        }
        await store.receive(\.delegate.plantDidChange)

        #expect(store.state.plant.healthStatus == .healthy)
        #expect(!store.state.canWaterToday)
        #expect(store.state.careActions.count == 2)

        // Tapping a care journal entry opens sheet; removing reverts it in SQLite
        let latestAction = try #require(store.state.careActions.first)
        await store.send(.careActionTapped(latestAction)) {
            $0.selectedCareAction = latestAction
        }
        await store.send(.removeCareActionTapped(latestAction)) {
            $0.selectedCareAction = nil
        }
        await store.receive(\.careActionRemoved)
        await store.receive(\.delegate.plantDidChange)
        #expect(!store.state.careActions.contains(where: { $0.id == latestAction.id }))
    }

    @Test("Resting plant refuses direct watering and destructive removal soft-deletes cleanly")
    func restingPlantSafetyGuardAndRemovalFlow() async throws {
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

        let ficus = try #require(plants.first(where: { $0.id == MockBotanicalSeed.ficusId }))
        let careLogCalls = LockIsolated<Int>(0)
        var api = MockAPIClient(nowMs: nowMs).asAPIClient()
        let baseLog = api.logCareAction
        api.logCareAction = { req in
            careLogCalls.withValue { $0 += 1 }
            return try await baseLog(req)
        }

        let store = TestStore(
            initialState: PlantDetailFeature.State(
                plant: ficus,
                roomName: "Living Room",
                currentDate: fixedNow
            )
        ) {
            PlantDetailFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = api
            $0.mediaClient = .previewValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        #expect(store.state.isResting)

        // Resting plant MUST NEVER water directly; delegates to chat instead
        await store.send(.waterPlantTapped)
        await store.receive(\.delegate.openPlantChat)
        #expect(careLogCalls.value == 0)

        // Check soil button opens plant chat with prefill
        await store.send(.checkSoilWithSaviaTapped)
        await store.receive(\.delegate.openPlantChat)

        // Explicit removal flow soft-deletes plant in SQLite
        await store.send(.removePlantMenuTapped) {
            $0.isShowingRemovePlantConfirmation = true
        }
        await store.send(.confirmRemovePlantTapped) {
            $0.isShowingRemovePlantConfirmation = false
        }
        await store.receive(\.plantRemoved)
        await store.receive(\.delegate.plantDeleted)

        let activePlants = try await db.fetchActivePlants(nil)
        #expect(!activePlants.contains(where: { $0.id == ficus.id }))
    }
}
