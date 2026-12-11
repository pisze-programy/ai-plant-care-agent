import CoreDomain
import Dependencies
import DependenciesMacros
import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Lightweight consumer snapshot shared between `Savia` and `SaviaWidget` via App Group storage.
public struct WidgetDuePlantItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var nickname: String
    public var roomName: String
    public var waterVolumeMl: Int?
    public var healthStatus: PlantHealthStatus
    public var canQuickWater: Bool

    public init(
        id: String,
        nickname: String,
        roomName: String,
        waterVolumeMl: Int?,
        healthStatus: PlantHealthStatus,
        canQuickWater: Bool = true
    ) {
        self.id = id
        self.nickname = nickname
        self.roomName = roomName
        self.waterVolumeMl = waterVolumeMl
        self.healthStatus = healthStatus
        self.canQuickWater = canQuickWater
    }
}

public struct SaviaWidgetSnapshot: Codable, Equatable, Sendable {
    public var updatedAtMs: Int64
    public var language: AppLanguage
    public var unit: MeasurementUnit
    public var totalPlantCount: Int
    public var duePlants: [WidgetDuePlantItem]

    public init(
        updatedAtMs: Int64,
        language: AppLanguage,
        unit: MeasurementUnit,
        totalPlantCount: Int,
        duePlants: [WidgetDuePlantItem]
    ) {
        self.updatedAtMs = updatedAtMs
        self.language = language
        self.unit = unit
        self.totalPlantCount = totalPlantCount
        self.duePlants = duePlants
    }
}

/// Reads and writes the shared App Group JSON snapshot used by Home Screen & Lock Screen widgets.
public enum SaviaWidgetSnapshotStore {
    private static let fileName = "savia-widget-snapshot.json"

    public static func snapshotURL() -> URL {
        let fm = FileManager.default
        if let groupURL = fm.containerURL(forSecurityApplicationGroupIdentifier: AppGroupConstants.suiteName) {
            return groupURL.appendingPathComponent(fileName)
        }
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        return appSupport.appendingPathComponent(fileName)
    }

    public static func save(_ snapshot: SaviaWidgetSnapshot) {
        let url = snapshotURL()
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: url, options: [.atomic])
        }
    }

    public static func load() -> SaviaWidgetSnapshot? {
        let url = snapshotURL()
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SaviaWidgetSnapshot.self, from: data)
    }
}

/// TCA dependency interface for updating WidgetKit snapshots and reloading timelines cleanly.
@DependencyClient
public struct WidgetClient: Sendable {
    public var updateSnapshot: @Sendable (SaviaWidgetSnapshot) async -> Void
    public var reloadTimelines: @Sendable () async -> Void
}

extension WidgetClient: DependencyKey {
    public static var liveValue: WidgetClient {
        WidgetClient(
            updateSnapshot: { snapshot in
                SaviaWidgetSnapshotStore.save(snapshot)
                #if canImport(WidgetKit)
                WidgetCenter.shared.reloadAllTimelines()
                #endif
            },
            reloadTimelines: {
                #if canImport(WidgetKit)
                WidgetCenter.shared.reloadAllTimelines()
                #endif
            }
        )
    }

    public static var previewValue: WidgetClient {
        WidgetClient(
            updateSnapshot: { _ in },
            reloadTimelines: {}
        )
    }

    public static var testValue: WidgetClient {
        WidgetClient(
            updateSnapshot: { _ in },
            reloadTimelines: {}
        )
    }
}

extension DependencyValues {
    public var widgetClient: WidgetClient {
        get { self[WidgetClient.self] }
        set { self[WidgetClient.self] = newValue }
    }
}
