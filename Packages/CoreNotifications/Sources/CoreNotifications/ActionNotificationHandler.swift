import CoreDomain
import CorePersistence
import CoreSync
import Foundation
import OSLog

/// Parsed payload from an interactive morning notification response.
public struct NotificationActionPayload: Equatable, Hashable, Sendable {
    public let actionIdentifier: String
    public let plantId: String
    public let roomId: String?
    public let amountMl: Int?
    public let occurredAtMs: Int64

    public init(
        actionIdentifier: String,
        plantId: String,
        roomId: String? = nil,
        amountMl: Int? = nil,
        occurredAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.actionIdentifier = actionIdentifier
        self.plantId = plantId
        self.roomId = roomId
        self.amountMl = amountMl
        self.occurredAtMs = occurredAtMs
    }
}

public enum NotificationActionOutcome: Equatable, Sendable {
    case loggedOnline(CareActionRecord)
    case queuedOffline(OfflineQueueItem)
    case snoozed(untilEpochMs: Int64)
    case openChat(plantId: String, roomId: String?)
    case ignored
}

/// Handles morning check-in notification taps (`Watered`, `Still damp`, `Remind later`).
/// Calls `APIClient.logCareAction` online and falls back to queueing in `CorePersistence` offline.
public struct ActionNotificationHandler: Sendable {
    private static let logger = Logger(subsystem: "com.piszeprogramy.savia", category: "notifications")
    private let apiClient: APIClient
    private let databaseClient: DatabaseClient
    private let snoozeDurationMs: Int64

    public init(
        apiClient: APIClient,
        databaseClient: DatabaseClient,
        snoozeDurationMs: Int64 = 4 * 3_600_000
    ) {
        self.apiClient = apiClient
        self.databaseClient = databaseClient
        self.snoozeDurationMs = snoozeDurationMs
    }

    public func handle(
        _ payload: NotificationActionPayload,
        language: AppLanguage = .en,
        unit: MeasurementUnit = .metric
    ) async throws -> NotificationActionOutcome {
        switch payload.actionIdentifier {
        case NotificationIdentifiers.actionWatered:
            let amount = payload.amountMl
            let summary = Self.formatWaterSummary(amountMl: amount, language: language, unit: unit)
            return try await submitOrQueueCareAction(
                payload: payload,
                actionType: .water,
                amountMl: amount,
                summary: summary
            )

        case NotificationIdentifiers.actionStillDamp:
            let summary = language == .pl
                ? "Sprawdzono ziemię · Wciąż wilgotna"
                : "Checked soil · Still damp"
            return try await submitOrQueueCareAction(
                payload: payload,
                actionType: .soilCheck,
                amountMl: nil,
                summary: summary
            )

        case NotificationIdentifiers.actionRemindLater:
            return .snoozed(untilEpochMs: payload.occurredAtMs + snoozeDurationMs)

        case NotificationIdentifiers.actionOpenChat, "com.apple.UNNotificationDefaultActionIdentifier":
            return .openChat(plantId: payload.plantId, roomId: payload.roomId)

        default:
            return .ignored
        }
    }

    private func submitOrQueueCareAction(
        payload: NotificationActionPayload,
        actionType: CareActionType,
        amountMl: Int?,
        summary: String
    ) async throws -> NotificationActionOutcome {
        let idempotencyKey = "notif-\(payload.actionIdentifier)-\(payload.plantId)-\(payload.occurredAtMs)"
        let request = CareActionLogRequest(
            plantId: payload.plantId,
            roomId: payload.roomId,
            actionType: actionType,
            amountMl: amountMl,
            summary1Line: summary,
            source: .notificationAction,
            performedAt: payload.occurredAtMs,
            idempotencyKey: idempotencyKey
        )

        let response: CareActionLogResponse
        do {
            response = try await apiClient.logCareAction(request)
        } catch {
            // Queue in SQLite when offline or unreachable so user taps are never lost.
            let encoded = try JSONEncoder().encode(request)
            let payloadJson = String(data: encoded, encoding: .utf8) ?? "{}"
            let queueItem = OfflineQueueItem(
                id: "offline-\(UUID().uuidString.lowercased())",
                kind: .careAction,
                payloadJson: payloadJson,
                idempotencyKey: idempotencyKey,
                createdAt: payload.occurredAtMs
            )
            try await databaseClient.enqueueOfflineItem(queueItem)
            return .queuedOffline(queueItem)
        }

        do {
            if let updatedPlant = response.updatedPlant {
                try await databaseClient.upsertPlant(updatedPlant)
            }
            try await databaseClient.upsertCareAction(response.careAction)
        } catch {
            Self.logger.error(
                "Failed to persist online care action locally: \(error.localizedDescription, privacy: .public)"
            )
            throw SaviaError.persistenceFailure(reason: error.localizedDescription)
        }
        return .loggedOnline(response.careAction)
    }

    private static func formatWaterSummary(
        amountMl: Int?,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> String {
        if let amountMl {
            let volume = unit.formatVolume(ml: amountMl, language: language)
            return language == .pl ? "Podlano \(volume)" : "Watered \(volume)"
        }
        return language == .pl ? "Podlano" : "Watered"
    }
}
