import CoreDomain
import Dependencies
import DependenciesMacros
import Foundation
import UserNotifications

/// Canonical local & Direct APNs notification identifiers (zero third-party push SDKs).
public enum NotificationIdentifiers {
    public static let morningCheckInCategory = "SAVIA_MORNING_CHECKIN"
    public static let actionWatered = "WATER_DONE"
    public static let actionStillDamp = "SOIL_DAMP"
    public static let actionRemindLater = "REMIND_LATER"
    public static let actionOpenChat = "OPEN_CHAT"

    public static let userInfoPlantId = "plant_id"
    public static let userInfoRoomId = "room_id"
    public static let userInfoAmountMl = "amount_ml"

    public static func makeMorningCheckInCategory(language: AppLanguage) -> UNNotificationCategory {
        let wateredTitle = language == .pl ? "Podlano" : "Watered"
        let dampTitle = language == .pl ? "Ziemia wilgotna" : "Still damp"
        let laterTitle = language == .pl ? "Przypomnij później" : "Remind later"

        let watered = UNNotificationAction(
            identifier: actionWatered,
            title: wateredTitle,
            options: []
        )
        let stillDamp = UNNotificationAction(
            identifier: actionStillDamp,
            title: dampTitle,
            options: []
        )
        let remindLater = UNNotificationAction(
            identifier: actionRemindLater,
            title: laterTitle,
            options: []
        )

        return UNNotificationCategory(
            identifier: morningCheckInCategory,
            actions: [watered, stillDamp, remindLater],
            intentIdentifiers: [],
            options: []
        )
    }
}

/// TCA / swift-dependencies interface wrapping Apple's `UNUserNotificationCenter`.
@DependencyClient
public struct NotificationClient: Sendable {
    public var requestAuthorization: @Sendable () async throws -> Bool
    public var authorizationStatus: @Sendable () async -> UNAuthorizationStatus = { .notDetermined }
    public var registerCategories: @Sendable (_ language: AppLanguage) async -> Void
    public var scheduleGroupedRoomAlerts: @Sendable (_ alerts: [ScheduledRoomNotification]) async throws -> Void
    public var cancelAllScheduled: @Sendable () async -> Void
}

extension NotificationClient {
    public static var live: NotificationClient {
        NotificationClient(
            requestAuthorization: {
                let center = UNUserNotificationCenter.current()
                return try await center.requestAuthorization(options: [.alert, .sound, .badge])
            },
            authorizationStatus: {
                let settings = await UNUserNotificationCenter.current().notificationSettings()
                return settings.authorizationStatus
            },
            registerCategories: { language in
                let category = NotificationIdentifiers.makeMorningCheckInCategory(language: language)
                UNUserNotificationCenter.current().setNotificationCategories([category])
            },
            scheduleGroupedRoomAlerts: { alerts in
                let center = UNUserNotificationCenter.current()
                let pending = await center.pendingNotificationRequests()
                let saviaIds = pending
                    .map(\.identifier)
                    .filter { $0.hasPrefix("savia.room.") }
                if !saviaIds.isEmpty {
                    center.removePendingNotificationRequests(withIdentifiers: saviaIds)
                }

                for alert in alerts {
                    let content = UNMutableNotificationContent()
                    content.title = alert.title
                    content.body = alert.body
                    content.sound = .default
                    content.categoryIdentifier = alert.categoryIdentifier
                    var userInfo: [String: Any] = [
                        NotificationIdentifiers.userInfoPlantId: alert.primaryPlantId,
                        NotificationIdentifiers.userInfoRoomId: alert.roomId
                    ]
                    if let amountMl = alert.primaryAmountMl {
                        userInfo[NotificationIdentifiers.userInfoAmountMl] = amountMl
                    }
                    content.userInfo = userInfo

                    let components = Calendar.current.dateComponents(
                        [.year, .month, .day, .hour, .minute],
                        from: alert.deliverAt
                    )
                    let trigger = UNCalendarNotificationTrigger(
                        dateMatching: components,
                        repeats: false
                    )
                    let request = UNNotificationRequest(
                        identifier: alert.id,
                        content: content,
                        trigger: trigger
                    )
                    try await center.add(request)
                }
            },
            cancelAllScheduled: {
                let center = UNUserNotificationCenter.current()
                center.removeAllPendingNotificationRequests()
                center.removeAllDeliveredNotifications()
            }
        )
    }
}

extension NotificationClient: DependencyKey {
    public static var liveValue: NotificationClient {
        .live
    }

    public static var previewValue: NotificationClient {
        NotificationClient(
            requestAuthorization: { true },
            authorizationStatus: { .authorized },
            registerCategories: { _ in },
            scheduleGroupedRoomAlerts: { _ in },
            cancelAllScheduled: {}
        )
    }
}

extension DependencyValues {
    public var notificationClient: NotificationClient {
        get { self[NotificationClient.self] }
        set { self[NotificationClient.self] = newValue }
    }
}
