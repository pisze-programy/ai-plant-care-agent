import AppIntents
import CoreDomain
import CorePersistence
import DesignSystem
import OSLog
import SaviaFeatures
import SwiftUI
import WidgetKit

private let widgetLogger = Logger(subsystem: "com.piszeprogramy.savia", category: "SaviaWidget")

/// Interactive 1-tap AppIntent allowing users to mark a due plant watered right from Home Screen.
struct MarkPlantWateredIntent: AppIntent {
    static var title: LocalizedStringResource { "Mark Plant Watered" }
    static var description: IntentDescription {
        IntentDescription("Logs watering for a due houseplant directly from your Savia widget.")
    }

    @Parameter(title: "Plant ID")
    var plantId: String

    @Parameter(title: "Water Amount")
    var amountMl: Int?

    init() {
        self.plantId = ""
        self.amountMl = nil
    }

    init(plantId: String, amountMl: Int?) {
        self.plantId = plantId
        self.amountMl = amountMl
    }

    func perform() async throws -> some IntentResult {
        guard !plantId.isEmpty else { return .result() }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        if let db = try? AppDatabase.appGroupDatabase(),
           var plant = try? await db.fetchPlant(id: plantId) {
            // Safety guard: never water a paused, recovering, or same-day watered plant from widget intent.
            guard plant.canQuickWater(nowMs: nowMs),
                  let plannedVolume = amountMl ?? plant.careProfile?.waterVolumeMl else {
                return .result()
            }
            let defaults = UserDefaults(suiteName: AppGroupConstants.suiteName) ?? .standard
            let langRaw = defaults.string(forKey: AppGroupConstants.appLanguageKey) ?? "en"
            let unitRaw = defaults.string(forKey: AppGroupConstants.measurementUnitKey) ?? "metric"
            let lang = AppLanguage(rawValue: langRaw) ?? .en
            let unit = MeasurementUnit(rawValue: unitRaw) ?? .metric
            let volume = plannedVolume
            let formatted = unit.formatVolume(ml: volume, language: lang)
            let summary = SaviaStrings(lang).wateredVolume(formatted)

            let days = Int64(plant.careProfile?.baseCheckIntervalDays ?? 9)
            plant.lastWateredAt = nowMs
            plant.nextCheckAt = nowMs + days * 86_400_000
            plant.healthStatus = .healthy
            plant.updatedAt = nowMs

            let actionId = "care-widget-\(UUID().uuidString.lowercased())"
            let action = CareActionRecord(
                id: actionId,
                userId: plant.userId,
                plantId: plant.id,
                roomId: plant.roomId,
                actionType: .water,
                amountMl: volume,
                summary1Line: summary,
                source: .chatChip,
                performedAt: nowMs,
                updatedAt: nowMs
            )

            let idempotencyKey = "widget-water-\(plant.id)-\(nowMs)"
            let syncRequest = CareActionLogRequest(
                plantId: plant.id,
                roomId: plant.roomId,
                actionType: .water,
                amountMl: volume,
                summary1Line: summary,
                source: .chatChip,
                performedAt: nowMs,
                idempotencyKey: idempotencyKey
            )
            do {
                try await db.upsertPlant(plant)
                try await db.completePendingWaterChecks(plantId: plant.id, updatedAt: nowMs)
                try await db.upsertCareAction(action)
                let encoded = try JSONEncoder().encode(syncRequest)
                if let payloadJson = String(data: encoded, encoding: .utf8) {
                    let offlineItem = OfflineQueueItem(
                        id: "offline-widget-\(UUID().uuidString.lowercased())",
                        kind: .careAction,
                        payloadJson: payloadJson,
                        idempotencyKey: idempotencyKey,
                        createdAt: nowMs
                    )
                    try await db.enqueueOfflineItem(offlineItem)
                }
            } catch {
                widgetLogger.error("Widget watering persistence failed: \(error.localizedDescription)")
            }
        }

        if var snapshot = SaviaWidgetSnapshotStore.load() {
            snapshot.duePlants.removeAll { $0.id == plantId }
            snapshot.updatedAtMs = nowMs
            SaviaWidgetSnapshotStore.save(snapshot)
        }

        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct SaviaWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: SaviaWidgetSnapshot
}

struct SaviaWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> SaviaWidgetEntry {
        SaviaWidgetEntry(date: Date(), snapshot: Self.sampleSnapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (SaviaWidgetEntry) -> Void) {
        let snapshot = SaviaWidgetSnapshotStore.load() ?? Self.sampleSnapshot()
        completion(SaviaWidgetEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SaviaWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = SaviaWidgetSnapshotStore.load() ?? Self.emptySnapshot()
        let entry = SaviaWidgetEntry(date: now, snapshot: snapshot)
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 30, to: now) ?? now.addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }

    private static func emptySnapshot() -> SaviaWidgetSnapshot {
        let defaults = UserDefaults(suiteName: AppGroupConstants.suiteName) ?? .standard
        let lang = AppLanguage(rawValue: defaults.string(forKey: AppGroupConstants.appLanguageKey) ?? "en") ?? .en
        let unit = MeasurementUnit(rawValue: defaults.string(forKey: AppGroupConstants.measurementUnitKey) ?? "metric") ?? .metric
        return SaviaWidgetSnapshot(
            updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            language: lang,
            unit: unit,
            totalPlantCount: 0,
            duePlants: []
        )
    }

    private static func sampleSnapshot() -> SaviaWidgetSnapshot {
        SaviaWidgetSnapshot(
            updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            language: .en,
            unit: .metric,
            totalPlantCount: 4,
            duePlants: [
                WidgetDuePlantItem(
                    id: "plant-monstera",
                    nickname: "Monstera",
                    roomName: "Living Room",
                    waterVolumeMl: 490,
                    healthStatus: .actionNeeded,
                    canQuickWater: true
                ),
                WidgetDuePlantItem(
                    id: "plant-ficus",
                    nickname: "Fiddle Leaf Fig",
                    roomName: "Living Room",
                    waterVolumeMl: nil,
                    healthStatus: .watch,
                    canQuickWater: false
                )
            ]
        )
    }
}

struct SaviaWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SaviaWidgetEntry

    var body: some View {
        let strings = SaviaStrings(entry.snapshot.language)
        switch family {
        case .accessoryInline:
            accessoryInlineView(strings: strings)
        case .accessoryRectangular:
            accessoryRectangularView(strings: strings)
        case .systemSmall:
            smallWidgetView(strings: strings)
        default:
            mediumWidgetView(strings: strings)
        }
    }

    private func accessoryInlineView(strings: SaviaStrings) -> some View {
        if let first = entry.snapshot.duePlants.first {
            Text("\(first.nickname) · \(entry.snapshot.duePlants.count)")
        } else {
            Text(strings.allPlantsHappyLine(entry.snapshot.totalPlantCount))
        }
    }

    private func accessoryRectangularView(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "leaf.fill")
                Text("Savia")
                    .font(.caption.weight(.semibold))
            }
            if let first = entry.snapshot.duePlants.first {
                Text(first.nickname)
                    .font(.headline)
                    .lineLimit(1)
                if let ml = first.waterVolumeMl {
                    let vol = entry.snapshot.unit.formatVolume(ml: ml, language: entry.snapshot.language)
                    Text(strings.waterAboutVolume(vol))
                        .font(.caption2)
                        .saviaTabularNumerals()
                }
            } else {
                Text(strings.allPlantsHappyLine(entry.snapshot.totalPlantCount))
                    .font(.caption)
                    .lineLimit(2)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func smallWidgetView(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let first = entry.snapshot.duePlants.first {
                HStack(spacing: 8) {
                    widgetPlantThumb(for: first, size: 42)
                    Spacer(minLength: 0)
                    if first.canQuickWater, let ml = first.waterVolumeMl {
                        Button(intent: MarkPlantWateredIntent(plantId: first.id, amountMl: ml)) {
                            ZStack {
                                Circle()
                                    .fill(SaviaColors.waterTint)
                                    .frame(width: 36, height: 36)
                                Image(systemName: "drop.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(SaviaColors.waterPrimary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer(minLength: 0)

                Text(first.nickname)
                    .font(SaviaTypography.rowTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .lineLimit(1)

                if first.canQuickWater, let ml = first.waterVolumeMl {
                    let vol = entry.snapshot.unit.formatVolume(ml: ml, language: entry.snapshot.language)
                    Text("~\(vol) · \(first.roomName)")
                        .font(SaviaTypography.captionTabular)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .lineLimit(1)
                } else {
                    Text(strings.recoveringDueLine)
                        .font(SaviaTypography.captionTabular)
                        .foregroundStyle(SaviaColors.ochreText)
                        .lineLimit(1)
                }
            } else {
                Spacer(minLength: 0)
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(SaviaColors.sagePrimary)
                Text(strings.allPlantsHappyLine(entry.snapshot.totalPlantCount))
                    .font(SaviaTypography.rowTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .lineLimit(3)
            }
        }
        .padding(14)
        .containerBackground(SaviaColors.canvasCeramic, for: .widget)
    }

    private func mediumWidgetView(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                entry.snapshot.duePlants.isEmpty
                    ? strings.allPlantsHappyLine(entry.snapshot.totalPlantCount)
                    : strings.todayDueHeadline(entry.snapshot.duePlants.count)
            )
            .font(SaviaTypography.editorialHeadline)
            .foregroundStyle(SaviaColors.inkPrimary)
            .lineLimit(1)

            if entry.snapshot.duePlants.isEmpty {
                Text(strings.smartSilenceSubtitle)
                    .font(SaviaTypography.secondary)
                    .foregroundStyle(SaviaColors.inkSecondary)
                Spacer(minLength: 0)
            } else {
                VStack(spacing: 8) {
                    ForEach(entry.snapshot.duePlants.prefix(2)) { item in
                        HStack(spacing: 10) {
                            widgetPlantThumb(for: item, size: 38)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.nickname)
                                    .font(SaviaTypography.rowTitle)
                                    .foregroundStyle(SaviaColors.inkPrimary)
                                    .lineLimit(1)
                                Text(
                                    item.canQuickWater
                                        ? item.roomName
                                        : strings.recoveringDueLine
                                )
                                .font(SaviaTypography.captionTabular)
                                .foregroundStyle(
                                    item.canQuickWater
                                        ? SaviaColors.inkSecondary
                                        : SaviaColors.ochreText
                                )
                                .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if item.canQuickWater, let ml = item.waterVolumeMl {
                                Button(intent: MarkPlantWateredIntent(plantId: item.id, amountMl: ml)) {
                                    ZStack {
                                        Circle()
                                            .fill(SaviaColors.waterTint)
                                            .frame(width: 34, height: 34)
                                        Image(systemName: "drop.fill")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(SaviaColors.waterPrimary)
                                    }
                                }
                                .buttonStyle(.plain)
                            } else if let plantURL = URL(string: "savia://plant/\(item.id)") {
                                Link(destination: plantURL) {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(SaviaColors.inkTertiary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .containerBackground(SaviaColors.canvasCeramic, for: .widget)
    }

    private func widgetPlantThumb(for item: WidgetDuePlantItem, size: CGFloat) -> some View {
        let bundled = SaviaBundledPhoto.forPlant(species: nil, nickname: item.nickname)
        return SaviaPhoto(bundled: bundled, cornerRadius: 10, showsBorder: true, tightCrop: true)
            .frame(width: size, height: size)
    }
}

@main
struct SaviaWidgetBundle: WidgetBundle {
    var body: some Widget {
        SaviaPlantCareWidget()
    }
}

struct SaviaPlantCareWidget: Widget {
    let kind: String = "SaviaPlantCareWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SaviaWidgetProvider()) { entry in
            SaviaWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Savia Plants")
        .description("See which plants need water today and mark them watered in one tap.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
