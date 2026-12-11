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
@Suite("CameraOnboardingFeature Tests")
struct CameraOnboardingFeatureTests {
    @Test("Single save persists plant, photo pair, and first check reminder")
    func singleSavePersistsPlantAndReminder() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let db = try DatabaseClient.inMemory()
        let savedPhotos = LockIsolated<[String]>([])
        var media = MediaClient.previewValue
        media.savePhotoPair = { _, photoId in
            savedPhotos.withValue { $0.append(photoId) }
        }

        let store = TestStore(initialState: CameraOnboardingFeature.State()) {
            CameraOnboardingFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = MockAPIClient().asAPIClient()
            $0.mediaClient = media
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(.samplePresetTapped(.fiddleLeafFig))
        await store.receive(\.photoDataCaptured)
        await store.receive(\.photoIdentified)

        #expect(store.state.stage == .review)
        #expect(store.state.selectedCandidate?.scientificName == "Ficus lyrata")

        // Create a custom "+ New" room chip without any plant form
        await store.send(.toggleNewRoomInput) {
            $0.isAddingNewRoom = true
        }
        await store.send(.binding(.set(\.newRoomDraft, "Sunroom"))) {
            $0.newRoomDraft = "Sunroom"
        }
        await store.send(.confirmNewRoomTapped) {
            $0.selectedRoomName = "Sunroom"
            $0.isAddingNewRoom = false
            $0.newRoomDraft = ""
            $0.availableRooms = ["Living Room", "Bedroom", "Kitchen", "Sunroom"]
        }

        await store.send(.saveSingleTapped) {
            $0.isSaving = true
        }
        await store.receive(\.plantSaved) {
            $0.isSaving = false
            $0.savedBatchCount = 1
        }
        await store.receive(\.delegate.plantSavedRefreshNeeded)
        await store.receive(\.delegate.finished)

        let storedPlants = try await db.fetchActivePlants(nil)
        let storedRooms = try await db.fetchActiveRooms()
        let storedJobs = try await db.fetchUpcomingProactiveJobs(nil)
        #expect(storedPlants.count == 1)
        #expect(storedRooms.contains(where: { $0.name == "Sunroom" }))
        #expect(storedJobs.count == 1)
        #expect(savedPhotos.value.count == 1)
    }

    @Test("Batch Save & add another saves multiple plants cleanly in one room walk")
    func batchSaveAndAddAnother() async throws {
        let db = try DatabaseClient.inMemory()
        let store = TestStore(initialState: CameraOnboardingFeature.State()) {
            CameraOnboardingFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = MockAPIClient().asAPIClient()
            $0.mediaClient = .previewValue
            $0.date.now = Date(timeIntervalSince1970: 1_765_441_800)
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        // Plant 1 -> Save & add another
        await store.send(.samplePresetTapped(.fiddleLeafFig))
        await store.receive(\.photoDataCaptured)
        await store.receive(\.photoIdentified)
        await store.send(.saveAndAddAnotherTapped)
        await store.receive(\.plantSaved) {
            $0.savedBatchCount = 1
            $0.stage = .capture
            $0.capturedImageData = nil
        }
        await store.receive(\.delegate.plantSavedRefreshNeeded)

        // Plant 2 -> Save single -> finishes with savedCount == 2 (Pearl Echeveria matches preset)
        await store.send(.samplePresetTapped(.pearlEcheveria))
        await store.receive(\.photoDataCaptured)
        await store.receive(\.photoIdentified)
        #expect(store.state.selectedCandidate?.scientificName == "Echeveria elegans")
        await store.send(.saveSingleTapped)
        await store.receive(\.plantSaved) {
            $0.savedBatchCount = 2
        }
        await store.receive(\.delegate.plantSavedRefreshNeeded)
        await store.receive(\.delegate.finished)

        let storedPlants = try await db.fetchActivePlants(nil)
        #expect(storedPlants.count == 2)
    }

    @Test("Not this plant flow offers alternative species and blurry photo requests friendly retake")
    func notThisPlantAndBlurryPhotoRetake() async throws {
        let db = try DatabaseClient.inMemory()
        let store = TestStore(initialState: CameraOnboardingFeature.State()) {
            CameraOnboardingFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = MockAPIClient().asAPIClient()
            $0.mediaClient = .previewValue
            $0.date.now = Date(timeIntervalSince1970: 1_765_441_800)
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        // Blurry photo -> friendly retake guidance
        await store.send(.samplePresetTapped(.blurryTestShot))
        await store.receive(\.photoDataCaptured)
        await store.receive(\.photoIdentified)
        guard case let .blurryRetake(guidance) = store.state.stage else {
            Issue.record("Expected blurryRetake stage")
            return
        }
        #expect(guidance.lowercased().contains("blurry"))

        // Retake returns cleanly to capture
        await store.send(.retakeTapped) {
            $0.stage = .capture
            $0.capturedImageData = nil
            $0.ingestedPhoto = nil
        }

        // Clear shot -> tap Not this plant? -> choose alternate candidate
        await store.send(.samplePresetTapped(.floorMonstera))
        await store.receive(\.photoDataCaptured)
        await store.receive(\.photoIdentified)
        await store.send(.notThisPlantTapped) {
            $0.isShowingAlternatives = true
        }
        #expect(store.state.candidates.count >= 3)

        await store.send(.selectCandidateIndex(1)) {
            $0.selectedCandidateIndex = 1
            $0.isShowingAlternatives = false
        }
        #expect(store.state.selectedCandidate == store.state.candidates[1])
    }

    @Test("Live onboarding save reuses server-assigned plantId from PhotoIngestResponse")
    func liveOnboardingReusesServerPlantId() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)
        let nowMs = Int64(fixedNow.timeIntervalSince1970 * 1000)
        let db = try DatabaseClient.inMemory()

        var api = MockAPIClient(nowMs: nowMs).asAPIClient()
        let baseIngest = api.ingestPhoto
        api.ingestPhoto = { request in
            var response = try await baseIngest(request)
            response.photo.plantId = "server-plant-99"
            return response
        }

        let store = TestStore(initialState: CameraOnboardingFeature.State()) {
            CameraOnboardingFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = api
            $0.mediaClient = .previewValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(.samplePresetTapped(.fiddleLeafFig))
        await store.receive(\.photoDataCaptured)
        await store.receive(\.photoIdentified)
        await store.send(.saveSingleTapped)
        await store.receive(\.plantSaved)

        let storedPlants = try await db.fetchActivePlants(nil)
        #expect(storedPlants.count == 1)
        #expect(storedPlants.first?.id == "server-plant-99")
        // Newly onboarded plant MUST NOT falsely claim "Watered today"
        #expect(storedPlants.first?.lastWateredAt == nil)
    }

    @Test("Not this plant supports custom plant name and Ask Savia in Chat handoff")
    func customPlantNameAndAskSaviaHandoff() async throws {
        let db = try DatabaseClient.inMemory()
        let store = TestStore(initialState: CameraOnboardingFeature.State()) {
            CameraOnboardingFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = MockAPIClient().asAPIClient()
            $0.mediaClient = .previewValue
            $0.date.now = Date(timeIntervalSince1970: 1_765_441_800)
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(.samplePresetTapped(.calathea))
        await store.receive(\.photoDataCaptured)
        await store.receive(\.photoIdentified)
        #expect(store.state.selectedCandidate?.scientificName == "Goeppertia orbifolia")

        await store.send(.notThisPlantTapped)
        await store.send(.binding(.set(\.customPlantDraft, "Calathea orbifolia")))
        await store.send(.applyCustomPlantNameTapped) {
            $0.isShowingAlternatives = false
            $0.customPlantDraft = ""
        }
        #expect(store.state.selectedCandidate?.commonName == "Calathea orbifolia")

        await store.send(.askSaviaToIdentifyTapped)
        await store.receive(\.delegate.askSaviaInChat)
    }
}
