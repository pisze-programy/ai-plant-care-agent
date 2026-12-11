import ComposableArchitecture
import CoreDomain
import CoreNotifications
import CorePersistence
import CoreSync
import Dependencies
import SaviaFeatures
import Sharing
import SwiftUI
import UserNotifications

@main
struct SaviaApp: App {
    private let store: StoreOf<AppFeature>
    private let notificationDelegate: SaviaNotificationDelegate

    init() {
        let appGroupDefaults = UserDefaults(suiteName: AppGroupConstants.suiteName) ?? .standard
        prepareDependencies {
            $0.defaultAppStorage = appGroupDefaults
        }

        let rootStore = Store(initialState: Self.makeInitialState()) {
            AppFeature()
        }
        self.store = rootStore
        self.notificationDelegate = SaviaNotificationDelegate { url in
            Task { @MainActor in
                rootStore.send(.handleDeepLink(url))
            }
        }
        UNUserNotificationCenter.current().delegate = notificationDelegate

        #if DEBUG
        Self.applyDebugLaunchArgumentsIfPresent(store: rootStore)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            AppView(store: store)
        }
    }

    private static func makeInitialState() -> AppFeature.State {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--lang=pl") {
            let defaults = UserDefaults(suiteName: AppGroupConstants.suiteName) ?? .standard
            defaults.set(AppLanguage.pl.rawValue, forKey: AppGroupConstants.appLanguageKey)
        } else if args.contains("--lang=en") {
            let defaults = UserDefaults(suiteName: AppGroupConstants.suiteName) ?? .standard
            defaults.set(AppLanguage.en.rawValue, forKey: AppGroupConstants.appLanguageKey)
        }
        #endif
        return AppFeature.State()
    }

    #if DEBUG
    @MainActor
    private static func applyDebugLaunchArgumentsIfPresent(store: StoreOf<AppFeature>) {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--demo-plants") {
            store.send(.roomsFeed(.loadDemoCollectionTapped))
        }
        if args.contains("--tab=chat") {
            store.send(.tabSelected(.chat))
        } else if args.contains("--tab=settings") {
            store.send(.tabSelected(.settings))
        }
        if args.contains("--open-language") {
            store.send(.tabSelected(.settings))
            store.send(.settings(.languageRowTapped))
        }
        if args.contains("--open-camera") {
            store.send(.cameraOrbTapped)
        }
        if args.contains("--open-journal") {
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let language = store.language
            if let livingRoom = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs, language: language).first {
                store.send(.roomsFeed(.delegate(.openRoomJournal(livingRoom))))
            }
        }
        if args.contains("--open-ficus-help") {
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let language = store.language
            let unit = store.unit
            let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs, language: language, unit: unit)
            if let ficus = plants.first(where: { $0.id == MockBotanicalSeed.ficusId }) {
                store.send(.roomsFeed(.delegate(.openPlantChat(ficus))))
            }
        }
    }
    #endif
}

private final class SaviaNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    private let onDeepLink: @Sendable (URL) -> Void

    init(onDeepLink: @escaping @Sendable (URL) -> Void) {
        self.onDeepLink = onDeepLink
        super.init()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        guard let plantId = userInfo[NotificationIdentifiers.userInfoPlantId] as? String else {
            return
        }
        let roomId = userInfo[NotificationIdentifiers.userInfoRoomId] as? String
        let amountMl = userInfo[NotificationIdentifiers.userInfoAmountMl] as? Int
        let payload = NotificationActionPayload(
            actionIdentifier: response.actionIdentifier,
            plantId: plantId,
            roomId: roomId,
            amountMl: amountMl
        )

        let defaults = UserDefaults(suiteName: AppGroupConstants.suiteName) ?? .standard
        let langRaw = defaults.string(forKey: AppGroupConstants.appLanguageKey) ?? AppLanguage.en.rawValue
        let unitRaw = defaults.string(forKey: AppGroupConstants.measurementUnitKey) ?? MeasurementUnit.metric.rawValue
        let language = AppLanguage(rawValue: langRaw) ?? .en
        let unit = MeasurementUnit(rawValue: unitRaw) ?? .metric

        let handler = ActionNotificationHandler(
            apiClient: APIClient.liveValue,
            databaseClient: DatabaseClient.liveValue
        )
        if let outcome = try? await handler.handle(payload, language: language, unit: unit),
           case let .openChat(targetPlantId, _) = outcome,
           let url = URL(string: "savia://plant/\(targetPlantId)") {
            onDeepLink(url)
        }
    }
}
