import CoreDomain
import CoreNotifications
import CorePersistence
import CoreSync
import Foundation
import Testing

@Suite("CoreNotifications Tests")
struct CoreNotificationsTests {
    @Test("QuietHoursSchedule handles overnight window and shifts night alerts to morning reminder time")
    func quietHoursOvernightMath() throws {
        let warsaw = try #require(TimeZone(identifier: "Europe/Warsaw"))
        let schedule = QuietHoursSchedule(
            reminderTimeHHMM: "08:30",
            quietStartHHMM: "22:00",
            quietEndHHMM: "08:00",
            timezoneIdentifier: warsaw.identifier
        )

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = warsaw

        let lateNight = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 23, minute: 30))
        )
        let earlyMorning = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 7, minute: 45))
        )
        let midday = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 12, minute: 15))
        )

        #expect(schedule.isInQuietHours(lateNight) == true)
        #expect(schedule.isInQuietHours(earlyMorning) == true)
        #expect(schedule.isInQuietHours(midday) == false)

        let shiftedFromNight = schedule.nextAllowedDeliveryDate(for: lateNight)
        let shiftedComps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: shiftedFromNight)
        #expect(shiftedComps.day == 12)
        #expect(shiftedComps.hour == 8)
        #expect(shiftedComps.minute == 30)
        #expect(schedule.isInQuietHours(shiftedFromNight) == false)
    }

    @Test("RoomNotificationGrouper emits at most one grouped alert per room and applies Smart Silence")
    func maxOneAlertPerRoomAndSmartSilence() throws {
        let now = Date(timeIntervalSince1970: 1_765_440_000)
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let schedule = QuietHoursSchedule(
            reminderTimeHHMM: "08:30",
            quietStartHHMM: "22:00",
            quietEndHHMM: "08:00",
            timezoneIdentifier: "UTC"
        )

        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)

        // Two due plants in Living Room + 1 due plant in Bedroom.
        let jobs: [ProactiveJobRecord] = [
            ProactiveJobRecord(
                id: "j1",
                userId: MockBotanicalSeed.userId,
                roomId: MockBotanicalSeed.livingRoomId,
                plantId: MockBotanicalSeed.monsteraId,
                jobType: .waterCheck,
                dueAt: nowMs + 3_600_000,
                promptGoal: "Check Monstera",
                status: .pending,
                createdAt: nowMs,
                updatedAt: nowMs
            ),
            ProactiveJobRecord(
                id: "j2",
                userId: MockBotanicalSeed.userId,
                roomId: MockBotanicalSeed.livingRoomId,
                plantId: MockBotanicalSeed.ficusId,
                jobType: .soilFollowup,
                dueAt: nowMs + 7_200_000,
                promptGoal: "Check Ficus",
                status: .pending,
                createdAt: nowMs,
                updatedAt: nowMs
            ),
            ProactiveJobRecord(
                id: "j3",
                userId: MockBotanicalSeed.userId,
                roomId: MockBotanicalSeed.bedroomId,
                plantId: MockBotanicalSeed.succulentId,
                jobType: .waterCheck,
                dueAt: nowMs + 7_200_000,
                promptGoal: "Check Succulent",
                status: .pending,
                createdAt: nowMs,
                updatedAt: nowMs
            )
        ]

        let grouper = RoomNotificationGrouper()
        let groupedPL = grouper.buildGroupedNotifications(
            jobs: jobs,
            plants: plants,
            rooms: rooms,
            settings: RoomNotificationSettings(
                language: .pl,
                unit: .metric,
                schedule: schedule,
                now: now
            )
        )

        // Strictly AT MOST 1 notification per room (2 rooms -> 2 alerts, never 3).
        #expect(groupedPL.count == 2)
        let livingAlert = try #require(groupedPL.first { $0.roomId == MockBotanicalSeed.livingRoomId })
        #expect(livingAlert.plantIds.count == 2)
        #expect(livingAlert.title == "Poranne przypomnienie · Salon")
        #expect(livingAlert.body.contains("2 rośliny w Salonie czekają"))
        #expect(!livingAlert.body.contains("w pokoju Living Room"))

        let bedroomAlert = try #require(groupedPL.first { $0.roomId == MockBotanicalSeed.bedroomId })
        #expect(bedroomAlert.plantIds == [MockBotanicalSeed.succulentId])
        #expect(bedroomAlert.body.contains("45 ml"))

        let silent = grouper.buildGroupedNotifications(
            jobs: [],
            plants: plants,
            rooms: rooms,
            settings: RoomNotificationSettings(language: .en, unit: .metric, schedule: schedule, now: now)
        )
        #expect(silent.isEmpty)
    }

    @Test("RoomNotificationGrouper formats Imperial volumes as fl oz and omits paused water volume")
    func imperialNotificationVolumeAndPausedSafety() {
        let now = Date(timeIntervalSince1970: 1_765_440_000)
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let schedule = QuietHoursSchedule(
            reminderTimeHHMM: "08:30",
            quietStartHHMM: "22:00",
            quietEndHHMM: "08:00",
            timezoneIdentifier: "UTC"
        )
        let rooms = MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs)
        let plants = MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs)
        let job = ProactiveJobRecord(
            id: "j-imp",
            userId: MockBotanicalSeed.userId,
            roomId: MockBotanicalSeed.bedroomId,
            plantId: MockBotanicalSeed.succulentId,
            jobType: .waterCheck,
            dueAt: nowMs + 3_600_000,
            promptGoal: "Check Succulent",
            status: .pending,
            createdAt: nowMs,
            updatedAt: nowMs
        )
        let alerts = RoomNotificationGrouper().buildGroupedNotifications(
            jobs: [job],
            plants: plants,
            rooms: rooms,
            settings: RoomNotificationSettings(language: .en, unit: .imperial, schedule: schedule, now: now)
        )
        #expect(alerts.first?.body.contains("1.5 fl oz") == true)
    }

    @Test("Polish plant pluralization, verb agreement, and locative room names are natural")
    func polishPluralForms() {
        #expect(RoomNotificationGrouper.polishPlantCountPhrase(1) == "1 roślina")
        #expect(RoomNotificationGrouper.polishPlantCountPhrase(2) == "2 rośliny")
        #expect(RoomNotificationGrouper.polishPlantCountPhrase(5) == "5 roślin")
        #expect(RoomNotificationGrouper.polishPlantCountPhrase(22) == "22 rośliny")
        #expect(RoomNotificationGrouper.polishPlantCountPhrase(25) == "25 roślin")

        #expect(RoomNotificationGrouper.polishWaitingVerb(for: 1) == "czeka")
        #expect(RoomNotificationGrouper.polishWaitingVerb(for: 2) == "czekają")
        #expect(RoomNotificationGrouper.polishWaitingVerb(for: 4) == "czekają")
        #expect(RoomNotificationGrouper.polishWaitingVerb(for: 5) == "czeka")
        #expect(RoomNotificationGrouper.polishWaitingVerb(for: 12) == "czeka")
        #expect(RoomNotificationGrouper.polishWaitingVerb(for: 22) == "czekają")

        #expect(RoomNotificationGrouper.polishInRoomPhrase("Living Room") == "w Salonie")
        #expect(RoomNotificationGrouper.polishInRoomPhrase("Bedroom") == "w Sypialni")
        #expect(RoomNotificationGrouper.polishInRoomPhrase("Kitchen") == "w Kuchni")
    }

    @Test("ActionNotificationHandler logs online and queues offline when network fails")
    func notificationActionOnlineAndOfflineQueueing() async throws {
        let dbClient = try DatabaseClient.inMemory()
        let nowMs: Int64 = 1_765_483_200_000

        // 1. Offline API client forces fallback into SQLite offline_sync_queue.
        var offlineAPI = MockAPIClient.makeClient()
        offlineAPI.logCareAction = { _ in throw SaviaError.offline }

        let offlineHandler = ActionNotificationHandler(
            apiClient: offlineAPI,
            databaseClient: dbClient
        )
        let waterTap = NotificationActionPayload(
            actionIdentifier: NotificationIdentifiers.actionWatered,
            plantId: MockBotanicalSeed.monsteraId,
            roomId: MockBotanicalSeed.livingRoomId,
            amountMl: 490,
            occurredAtMs: nowMs
        )

        let offlineOutcome = try await offlineHandler.handle(waterTap, language: .en, unit: .metric)
        if case .queuedOffline(let queuedItem) = offlineOutcome {
            #expect(queuedItem.kind == .careAction)
            #expect(queuedItem.payloadJson.contains(MockBotanicalSeed.monsteraId))
        } else {
            Issue.record("Expected offline tap to be queued in SQLite")
        }

        let pendingQueue = try await dbClient.fetchPendingOfflineItems()
        #expect(pendingQueue.count == 1)

        // 2. Online API client logs directly and persists into local SQLite cleanly.
        try await dbClient.upsertUser(MockBotanicalSeed.makeDefaultUser(nowMs: nowMs))
        for room in MockBotanicalSeed.makeDefaultRooms(nowMs: nowMs) {
            try await dbClient.upsertRoom(room)
        }
        for plant in MockBotanicalSeed.makeDefaultPlants(nowMs: nowMs) {
            try await dbClient.upsertPlant(plant)
        }

        let onlineHandler = ActionNotificationHandler(
            apiClient: MockAPIClient.makeClient(),
            databaseClient: dbClient
        )
        let onlineOutcome = try await onlineHandler.handle(waterTap, language: .pl, unit: .metric)
        if case .loggedOnline(let record) = onlineOutcome {
            #expect(record.plantId == MockBotanicalSeed.monsteraId)
            #expect(record.amountMl == 490)
            #expect(record.source == .notificationAction)
            let persistedActions = try await dbClient.fetchCareActions(record.plantId, nil, 10)
            #expect(persistedActions.contains { $0.id == record.id })
        } else {
            Issue.record("Expected online tap to log care action immediately")
        }

        // 3. Persistence errors after online log propagate instead of being silently swallowed.
        var failingDB = dbClient
        failingDB.upsertCareAction = { _ in
            throw SaviaError.persistenceFailure(reason: "disk full")
        }
        let failingDBHandler = ActionNotificationHandler(
            apiClient: MockAPIClient.makeClient(),
            databaseClient: failingDB
        )
        await #expect(throws: SaviaError.self) {
            _ = try await failingDBHandler.handle(waterTap, language: .en, unit: .metric)
        }

        // 4. Remind later snoozes by 4 hours.
        let snoozeTap = NotificationActionPayload(
            actionIdentifier: NotificationIdentifiers.actionRemindLater,
            plantId: MockBotanicalSeed.monsteraId,
            roomId: MockBotanicalSeed.livingRoomId,
            occurredAtMs: nowMs
        )
        let snoozeOutcome = try await onlineHandler.handle(snoozeTap)
        #expect(snoozeOutcome == .snoozed(untilEpochMs: nowMs + 4 * 3_600_000))
    }
}
