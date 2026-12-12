import ComposableArchitecture
import CoreDomain
import CoreNotifications
import CorePersistence
import CoreSync
import Dependencies
import Foundation
import SaviaFeatures
import SaviaMedia
import Testing

@MainActor
@Suite("AppFeature Tests")
struct AppFeatureTests {
    @Test("Tab switching, empty state demo seeding, and deep link routing")
    func tabSwitchingAndDemoSeeding() async throws {
        let db = try DatabaseClient.inMemory()
        let fixedNow = Date(timeIntervalSince1970: 1_765_441_800)

        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = MockAPIClient.makeClient()
            $0.mediaClient = .previewValue
            $0.flagClient = .previewValue
            $0.notificationClient = .previewValue
            $0.widgetClient = .testValue
            $0.date.now = fixedNow
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(.task)
        await store.receive(\.flagsLoaded) {
            $0.flags = .localDefaults
            $0.settings.flags = .localDefaults
        }

        await store.send(.roomsFeed(.onAppear))
        await store.receive(\.roomsFeed.feedLoaded) {
            $0.roomsFeed.isLoading = false
            $0.roomsFeed.rooms = []
            $0.roomsFeed.plants = []
            $0.roomsFeed.currentDate = fixedNow
        }
        #expect(store.state.roomsFeed.isEmpty)

        // Seed sample home from First-Run Empty State (zero forced login wall)
        await store.send(.roomsFeed(.loadDemoCollectionTapped)) {
            $0.roomsFeed.isLoading = true
        }
        await store.receive(\.roomsFeed.demoCollectionSeeded)
        await store.receive(\.roomsFeed.feedLoaded)
        #expect(store.state.roomsFeed.rooms.count == 2)
        #expect(store.state.roomsFeed.plants.count == 4)
        #expect(!store.state.roomsFeed.isEmpty)

        // Switch tabs
        await store.send(.tabSelected(.chat)) {
            $0.selectedTab = .chat
            $0.agentChat.isShowingBackButton = false
        }
        await store.receive(\.agentChat.onAppear)
        await store.receive(\.agentChat.contextLoaded)

        await store.send(.tabSelected(.settings)) {
            $0.selectedTab = .settings
        }

        // Deep link to camera
        let cameraURL = URL(string: "savia://camera")
        #expect(cameraURL != nil)
        if let cameraURL {
            await store.send(.handleDeepLink(cameraURL)) {
                $0.cameraOnboarding = CameraOnboardingFeature.State()
            }
        }

        // Deep link directly to a specific plant chat
        let plantURL = URL(string: "savia://plant/\(MockBotanicalSeed.monsteraId)")
        #expect(plantURL != nil)
        if let plantURL {
            await store.send(.handleDeepLink(plantURL))
            await store.receive(\.deepLinkPlantResolved) {
                $0.selectedTab = .chat
                $0.agentChat.isShowingBackButton = true
            }
        }

        // Push navigation to Plant Detail & Room Detail hides floating bar
        if let monstera = store.state.roomsFeed.plants.first(where: { $0.id == MockBotanicalSeed.monsteraId }) {
            await store.send(.roomsFeed(.delegate(.openPlantDetail(monstera))))
            #expect(store.state.selectedTab == .plants)
            #expect(store.state.plantsPath.count == 1)
            #expect(store.state.isShowingPushedDetail)
        }
    }

    @Test("Runtime language and unit switches propagate immediately across AppFeature")
    func runtimeLanguageAndUnitPropagation() async throws {
        let db = try DatabaseClient.inMemory()
        let store = TestStore(initialState: AppFeature.State(selectedTab: .settings)) {
            AppFeature()
        } withDependencies: {
            $0.databaseClient = db
            $0.apiClient = MockAPIClient.makeClient()
            $0.mediaClient = .previewValue
            $0.notificationClient = .previewValue
            $0.widgetClient = .testValue
            $0.date.now = Date(timeIntervalSince1970: 1_765_441_800)
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        // Open searchable Language Picker sheet and switch EN -> PL
        await store.send(.settings(.languageRowTapped)) {
            $0.settings.languagePicker = LanguagePickerFeature.State()
        }
        await store.send(.settings(.languagePicker(.presented(.selectLanguage(.pl)))))
        await store.receive(\.settings.languagePicker.presented.delegate.languageChanged)
        await store.receive(\.settings.delegate.languageChanged)

        #expect(store.state.language == .pl)
        #expect(store.state.roomsFeed.language == .pl)
        #expect(store.state.agentChat.language == .pl)

        // Switch units Metric -> Imperial
        await store.send(.settings(.selectMeasurementUnit(.imperial)))
        await store.receive(\.settings.delegate.unitChanged)
        #expect(store.state.unit == .imperial)
        #expect(store.state.roomsFeed.unit == .imperial)
        #expect(store.state.agentChat.unit == .imperial)

        // Switch back to EN & Metric cleanly
        await store.send(.settings(.languageRowTapped))
        await store.send(.settings(.languagePicker(.presented(.selectLanguage(.en)))))
        await store.send(.settings(.selectMeasurementUnit(.metric)))
        #expect(store.state.language == .en)
        #expect(store.state.unit == .metric)
    }
}
