import CoreDomain
import Foundation

/// One calm grouped morning notification representing a single room.
public struct ScheduledRoomNotification: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let roomId: String
    public let roomName: String
    public let plantIds: [String]
    public let primaryPlantId: String
    public let primaryAmountMl: Int?
    public let title: String
    public let body: String
    public let deliverAt: Date
    public let categoryIdentifier: String

    public init(
        id: String,
        roomId: String,
        roomName: String,
        plantIds: [String],
        primaryPlantId: String,
        primaryAmountMl: Int?,
        title: String,
        body: String,
        deliverAt: Date,
        categoryIdentifier: String = NotificationIdentifiers.morningCheckInCategory
    ) {
        self.id = id
        self.roomId = roomId
        self.roomName = roomName
        self.plantIds = plantIds
        self.primaryPlantId = primaryPlantId
        self.primaryAmountMl = primaryAmountMl
        self.title = title
        self.body = body
        self.deliverAt = deliverAt
        self.categoryIdentifier = categoryIdentifier
    }
}

/// Configuration for building calm grouped room notifications.
public struct RoomNotificationSettings: Equatable, Hashable, Sendable {
    public let language: AppLanguage
    public let unit: MeasurementUnit
    public let schedule: QuietHoursSchedule
    public let now: Date
    public let horizonDays: Int

    public init(
        language: AppLanguage,
        unit: MeasurementUnit,
        schedule: QuietHoursSchedule,
        now: Date = Date(),
        horizonDays: Int = 7
    ) {
        self.language = language
        self.unit = unit
        self.schedule = schedule
        self.now = now
        self.horizonDays = max(1, horizonDays)
    }
}

/// Groups upcoming plant checks into at most ONE calm morning check-in per room.
/// Applies Smart Silence when a room has no due care and respects Quiet Hours strictly.
public struct RoomNotificationGrouper: Sendable {
    public init() {}

    public func buildGroupedNotifications(
        jobs: [ProactiveJobRecord],
        plants: [PlantRecord],
        rooms: [RoomRecord],
        settings: RoomNotificationSettings
    ) -> [ScheduledRoomNotification] {
        let nowMs = Int64(settings.now.timeIntervalSince1970 * 1000)
        let horizonMs = nowMs + Int64(settings.horizonDays) * 86_400_000
        let plantsById = Dictionary(uniqueKeysWithValues: plants.map { ($0.id, $0) })
        let roomsById = Dictionary(uniqueKeysWithValues: rooms.map { ($0.id, $0) })

        let eligibleJobs = filterEligibleJobs(jobs, plantsById: plantsById, horizonMs: horizonMs)
        guard !eligibleJobs.isEmpty else { return [] }

        let groupedByRoom = groupJobsByRoom(eligibleJobs, plantsById: plantsById)
        let notifications = groupedByRoom.compactMap { roomId, roomJobs in
            buildRoomAlert(
                roomId: roomId,
                roomJobs: roomJobs,
                lookup: RoomLookup(plantsById: plantsById, roomsById: roomsById),
                settings: settings
            )
        }

        return notifications.sorted { lhs, rhs in
            lhs.deliverAt == rhs.deliverAt ? lhs.roomName < rhs.roomName : lhs.deliverAt < rhs.deliverAt
        }
    }

    /// Formats Polish CLDR cardinal plural for plants (`1 roślina`, `2 rośliny`, `5 roślin`).
    public static func polishPlantCountPhrase(_ count: Int) -> String {
        let mod10 = count % 10
        let mod100 = count % 100
        if count == 1 {
            return "1 roślina"
        }
        if (2 ... 4).contains(mod10) && !(12 ... 14).contains(mod100) {
            return "\(count) rośliny"
        }
        return "\(count) roślin"
    }

    private func filterEligibleJobs(
        _ jobs: [ProactiveJobRecord],
        plantsById: [String: PlantRecord],
        horizonMs: Int64
    ) -> [ProactiveJobRecord] {
        jobs.filter { job in
            guard job.status == .pending, job.dueAt <= horizonMs else { return false }
            guard let plant = plantsById[job.plantId], plant.deletedAt == nil else { return false }
            if let pausedUntil = plant.pausedUntil, pausedUntil > job.dueAt {
                return false
            }
            return true
        }
    }

    private func groupJobsByRoom(
        _ jobs: [ProactiveJobRecord],
        plantsById: [String: PlantRecord]
    ) -> [String: [ProactiveJobRecord]] {
        var result: [String: [ProactiveJobRecord]] = [:]
        for job in jobs {
            let roomId = job.roomId ?? plantsById[job.plantId]?.roomId ?? "unassigned"
            result[roomId, default: []].append(job)
        }
        return result
    }

    private struct RoomLookup {
        let plantsById: [String: PlantRecord]
        let roomsById: [String: RoomRecord]
    }

    private func buildRoomAlert(
        roomId: String,
        roomJobs: [ProactiveJobRecord],
        lookup: RoomLookup,
        settings: RoomNotificationSettings
    ) -> ScheduledRoomNotification? {
        let nowMs = Int64(settings.now.timeIntervalSince1970 * 1000)
        let sortedJobs = roomJobs.sorted { $0.dueAt < $1.dueAt }
        guard let earliestJob = sortedJobs.first else { return nil }

        let orderedPlants = deduplicatedPlants(from: sortedJobs, plantsById: lookup.plantsById)
        guard let primaryPlant = orderedPlants.first else { return nil }

        let fallbackRoomName = settings.language == .pl ? "Moje rośliny" : "My Plants"
        let roomName = lookup.roomsById[roomId]?.name ?? fallbackRoomName
        let rawDueDate = Date(timeIntervalSince1970: Double(max(earliestJob.dueAt, nowMs)) / 1000.0)
        let deliveryDate = settings.schedule.nextAllowedDeliveryDate(for: rawDueDate, alignToMorningReminder: true)
        let (title, body) = formatCalmCopy(
            roomName: roomName,
            plants: orderedPlants,
            language: settings.language,
            unit: settings.unit
        )

        return ScheduledRoomNotification(
            id: "savia.room.\(roomId)",
            roomId: roomId,
            roomName: roomName,
            plantIds: orderedPlants.map(\.id),
            primaryPlantId: primaryPlant.id,
            primaryAmountMl: primaryPlant.careProfile?.waterVolumeMl,
            title: title,
            body: body,
            deliverAt: deliveryDate
        )
    }

    private func deduplicatedPlants(
        from sortedJobs: [ProactiveJobRecord],
        plantsById: [String: PlantRecord]
    ) -> [PlantRecord] {
        var seen: Set<String> = []
        var result: [PlantRecord] = []
        for job in sortedJobs {
            if seen.insert(job.plantId).inserted, let plant = plantsById[job.plantId] {
                result.append(plant)
            }
        }
        return result
    }

    private func formatCalmCopy(
        roomName: String,
        plants: [PlantRecord],
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> (title: String, body: String) {
        if plants.count == 1, let onlyPlant = plants.first {
            return formatSinglePlantCopy(roomName: roomName, plant: onlyPlant, language: language, unit: unit)
        }
        let namesList = plants.prefix(2).map(\.nickname).joined(separator: ", ")
        switch language {
        case .en:
            return (
                "Morning check-in · \(roomName)",
                "\(plants.count) plants want a quick look today (\(namesList))."
            )
        case .pl:
            let countPhrase = Self.polishPlantCountPhrase(plants.count)
            return (
                "Poranne przypomnienie · \(roomName)",
                "\(countPhrase) w pokoju \(roomName) czeka dziś na krótkie spojrzenie (\(namesList))."
            )
        }
    }

    private func formatSinglePlantCopy(
        roomName: String,
        plant: PlantRecord,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> (title: String, body: String) {
        let volumeHint: String
        if let volumeMl = plant.careProfile?.waterVolumeMl {
            let formatted = unit.formatVolume(ml: volumeMl, language: language)
            volumeHint = language == .pl ? " · około \(formatted)" : " · about \(formatted)"
        } else {
            volumeHint = ""
        }
        switch language {
        case .en:
            return (
                "Morning check-in · \(roomName)",
                "\(plant.nickname) is ready for a quick soil check\(volumeHint)."
            )
        case .pl:
            return (
                "Poranne przypomnienie · \(roomName)",
                "\(plant.nickname) czeka na szybkie sprawdzenie ziemi\(volumeHint)."
            )
        }
    }
}
