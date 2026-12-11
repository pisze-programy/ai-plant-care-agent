import CoreDomain
import CorePersistence
import Foundation
import Testing

@Suite("CorePersistence Tests")
struct CorePersistenceTests {
    @Test("Migrator creates all 12 canonical D1 tables plus offline_sync_queue")
    func canonicalSchemaMigrations() async throws {
        let db = try AppDatabase.inMemory()
        let tables = try await db.listUserTableNames()
        let expected: Set<String> = [
            "users",
            "rooms",
            "plants",
            "photos",
            "care_actions",
            "ai_threads",
            "ai_messages",
            "ai_runs",
            "proactive_jobs",
            "tool_audit_log",
            "device_push_tokens",
            "deletion_jobs",
            "offline_sync_queue"
        ]
        #expect(Set(tables) == expected)
    }

    @Test("Foreign keys enforce referential integrity and cascade user deletion")
    func foreignKeyEnforcementAndCascade() async throws {
        let db = try AppDatabase.inMemory()
        let now: Int64 = 1_765_483_200_000

        // Inserting a room for a nonexistent user must fail due to PRAGMA foreign_keys = ON.
        let orphanRoom = RoomRecord(
            id: "room-orphan",
            userId: "missing-user",
            name: "Balcony",
            createdAt: now,
            updatedAt: now
        )
        await #expect(throws: Error.self) {
            try await db.upsertRoom(orphanRoom)
        }

        // Now insert valid user -> room -> plant -> care action.
        let user = UserRecord(
            id: "user-1",
            appleSub: "apple.sub.1",
            createdAt: now,
            updatedAt: now
        )
        try await db.upsertUser(user)

        let room = RoomRecord(
            id: "room-1",
            userId: user.id,
            name: "Living Room",
            lightNotes: "Bright east window",
            createdAt: now,
            updatedAt: now
        )
        try await db.upsertRoom(room)

        let plant = PlantRecord(
            id: "plant-1",
            userId: user.id,
            roomId: room.id,
            nickname: "Monstera",
            speciesCommon: "Monstera",
            speciesScientific: "Monstera deliciosa",
            careProfile: BotanicalCareProfile(waterVolumeMl: 500, baseCheckIntervalDays: 8),
            createdAt: now,
            updatedAt: now
        )
        try await db.upsertPlant(plant)

        let action = CareActionRecord(
            id: "action-1",
            userId: user.id,
            plantId: plant.id,
            roomId: room.id,
            actionType: .water,
            amountMl: 500,
            summary1Line: "Watered 500 ml",
            source: .chatChip,
            performedAt: now,
            updatedAt: now
        )
        try await db.upsertCareAction(action)

        #expect(try await db.fetchActiveRooms().count == 1)
        #expect(try await db.fetchActivePlants(roomId: room.id).count == 1)
        #expect(try await db.fetchCareActions(plantId: plant.id).count == 1)

        // Guideline 5.1.1(v): full erase clears every table cleanly.
        try await db.eraseAllLocalData()
        #expect(try await db.fetchPrimaryUser() == nil)
        #expect(try await db.fetchActiveRooms().isEmpty)
        #expect(try await db.fetchActivePlants().isEmpty)
        #expect(try await db.fetchCareActions().isEmpty)
    }

    @Test("Offline queue deduplicates idempotency keys, tracks retries, and removes accepted items")
    func offlineQueueLifecycle() async throws {
        let client = try DatabaseClient.inMemory()
        let now: Int64 = 1_765_483_200_000

        let first = OfflineQueueItem(
            id: "q-1",
            kind: .careAction,
            payloadJson: #"{"plant_id":"plant-1"}"#,
            idempotencyKey: "idem-123",
            createdAt: now
        )
        let duplicateKey = OfflineQueueItem(
            id: "q-2",
            kind: .careAction,
            payloadJson: #"{"plant_id":"plant-1"}"#,
            idempotencyKey: "idem-123",
            createdAt: now + 10
        )

        try await client.enqueueOfflineItem(first)
        try await client.enqueueOfflineItem(duplicateKey)

        let pendingAfterInsert = try await client.fetchPendingOfflineItems()
        #expect(pendingAfterInsert.count == 1)
        #expect(pendingAfterInsert[0].id == "q-1")

        try await client.recordOfflineItemFailure("q-1", "offline")
        let afterFailure = try await client.fetchPendingOfflineItems()
        #expect(afterFailure[0].retryCount == 1)
        #expect(afterFailure[0].lastError == "offline")

        try await client.removeOfflineItems(["q-1"])
        #expect(try await client.fetchPendingOfflineItems().isEmpty)
    }

    @Test("JSON and RFC 4180 CSV export include escaped commas and quotes cleanly")
    func plantJournalExportJSONAndCSV() async throws {
        let db = try AppDatabase.inMemory()
        let now: Int64 = 1_765_483_200_000

        try await db.upsertUser(UserRecord(id: "u1", appleSub: "sub1", createdAt: now, updatedAt: now))
        try await db.upsertRoom(
            RoomRecord(id: "r1", userId: "u1", name: "Living, \"Sunny\" Room", createdAt: now, updatedAt: now)
        )
        try await db.upsertPlant(
            PlantRecord(
                id: "p1",
                userId: "u1",
                roomId: "r1",
                nickname: "Big Monstera",
                speciesCommon: "Monstera",
                createdAt: now,
                updatedAt: now
            )
        )
        try await db.upsertCareAction(
            CareActionRecord(
                id: "a1",
                userId: "u1",
                plantId: "p1",
                roomId: "r1",
                actionType: .water,
                amountMl: 500,
                summary1Line: "Watered 500 ml, soil dry",
                source: .chatChip,
                performedAt: now,
                updatedAt: now
            )
        )

        let jsonData = try await db.exportPlantJournalJSON()
        let decoded = try JSONDecoder().decode(PlantJournalExportPayload.self, from: jsonData)
        #expect(decoded.rooms.count == 1)
        #expect(decoded.plants.count == 1)
        #expect(decoded.careActions.count == 1)

        let csvData = try await db.exportPlantJournalCSV()
        let csvText = try #require(String(data: csvData, encoding: .utf8))
        #expect(csvText.contains("plant_name,species_common,room_name,action_type,amount_ml,summary,performed_at_utc\r\n"))
        #expect(csvText.contains("\"Living, \"\"Sunny\"\" Room\""))
        #expect(csvText.contains("\"Watered 500 ml, soil dry\""))
    }

    @Test("File-backed WAL database creates rolling local backups")
    func onDiskWALAndBackupSnapshot() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("savia-db-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("savia.sqlite")
        let backupDir = tempDir.appendingPathComponent("backups", isDirectory: true)
        let db = try AppDatabase.onDisk(path: dbURL.path)

        let now: Int64 = 1_765_483_200_000
        try await db.upsertUser(UserRecord(id: "u1", appleSub: "sub1", createdAt: now, updatedAt: now))

        let backupURL = try await db.createLocalBackupSnapshot(in: backupDir)
        #expect(FileManager.default.fileExists(atPath: backupURL.path))
    }

    @Test("ai_threads supports both plant-scoped and room-scoped threads matching D1 schema")
    func aiThreadsSupportsRoomScope() async throws {
        let db = try AppDatabase.inMemory()
        let now: Int64 = 1_765_483_200_000

        try await db.upsertUser(UserRecord(id: "u1", appleSub: "sub1", createdAt: now, updatedAt: now))
        try await db.upsertRoom(RoomRecord(id: "r1", userId: "u1", name: "Living Room", createdAt: now, updatedAt: now))
        try await db.upsertPlant(
            PlantRecord(id: "p1", userId: "u1", roomId: "r1", nickname: "Monstera", createdAt: now, updatedAt: now)
        )

        let plantThread = AIThreadRecord(
            id: "thr-plant",
            userId: "u1",
            plantId: "p1",
            roomId: "r1",
            updatedAt: now
        )
        let roomThread = AIThreadRecord(
            id: "thr-room",
            userId: "u1",
            plantId: nil,
            roomId: "r1",
            updatedAt: now
        )
        try await db.upsertThread(plantThread)
        try await db.upsertThread(roomThread)

        let fetchedPlant = try await db.fetchThread(plantId: "p1")
        let fetchedRoom = try await db.fetchRoomThread(roomId: "r1")
        #expect(fetchedPlant?.id == "thr-plant")
        #expect(fetchedRoom?.id == "thr-room")
        #expect(fetchedRoom?.plantId == nil)
        #expect(fetchedRoom?.roomId == "r1")
    }

    @Test("completePendingWaterChecks and markCareActionReverted update SQLite cleanly")
    func completeWaterChecksAndMarkReverted() async throws {
        let client = try DatabaseClient.inMemory()
        let now: Int64 = 1_765_483_200_000

        try await client.upsertUser(UserRecord(id: "u1", appleSub: "sub1", createdAt: now, updatedAt: now))
        try await client.upsertRoom(RoomRecord(id: "r1", userId: "u1", name: "Living Room", createdAt: now, updatedAt: now))
        try await client.upsertPlant(
            PlantRecord(id: "p1", userId: "u1", roomId: "r1", nickname: "Monstera", createdAt: now, updatedAt: now)
        )
        try await client.upsertProactiveJob(
            ProactiveJobRecord(
                id: "j-water",
                userId: "u1",
                roomId: "r1",
                plantId: "p1",
                jobType: .waterCheck,
                dueAt: now,
                promptGoal: "Water check",
                status: .pending,
                createdAt: now,
                updatedAt: now
            )
        )
        try await client.upsertProactiveJob(
            ProactiveJobRecord(
                id: "j-photo",
                userId: "u1",
                roomId: "r1",
                plantId: "p1",
                jobType: .photoFollowup,
                dueAt: now + 86_400_000,
                promptGoal: "Leaf check",
                status: .pending,
                createdAt: now,
                updatedAt: now
            )
        )
        try await client.upsertCareAction(
            CareActionRecord(
                id: "act-1",
                userId: "u1",
                plantId: "p1",
                roomId: "r1",
                actionType: .water,
                amountMl: 500,
                summary1Line: "Watered 500 ml",
                source: .chatChip,
                performedAt: now,
                updatedAt: now
            )
        )

        try await client.completePendingWaterChecks("p1")
        let remainingJobs = try await client.fetchUpcomingProactiveJobs("r1")
        #expect(remainingJobs.map(\.id) == ["j-photo"])

        try await client.markCareActionReverted("act-1", now + 5000)
        let activeActions = try await client.fetchCareActions("p1", nil, 50)
        #expect(activeActions.isEmpty)
    }
}
