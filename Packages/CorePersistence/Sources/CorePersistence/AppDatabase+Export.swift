import CoreDomain
import Foundation
import GRDB

extension AppDatabase {
    // MARK: - Consumer Export (JSON + RFC 4180 CSV)

    public func exportPlantJournalJSON(now: Date = Date()) async throws -> Data {
        let payload = try await dbWriter.read { db -> PlantJournalExportPayload in
            let rooms = try RoomRecord
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").asc)
                .fetchAll(db)
            let plants = try PlantRecord
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").asc)
                .fetchAll(db)
            let actions = try CareActionRecord
                .filter(Column("reverted_at") == nil)
                .order(Column("performed_at").desc)
                .fetchAll(db)
            let jobs = try ProactiveJobRecord
                .filter(Column("status") == ProactiveJobStatus.pending.rawValue)
                .order(Column("due_at").asc)
                .fetchAll(db)
            let formatter = ISO8601DateFormatter()
            return PlantJournalExportPayload(
                exportedAtUTC: formatter.string(from: now),
                rooms: rooms,
                plants: plants,
                careActions: actions,
                upcomingChecks: jobs
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    public func exportPlantJournalCSV() async throws -> Data {
        let csvString = try await dbWriter.read { db -> String in
            let roomsById = Dictionary(
                uniqueKeysWithValues: try RoomRecord.fetchAll(db).map { ($0.id, $0) }
            )
            let plantsById = Dictionary(
                uniqueKeysWithValues: try PlantRecord.fetchAll(db).map { ($0.id, $0) }
            )
            let actions = try CareActionRecord
                .filter(Column("reverted_at") == nil)
                .order(Column("performed_at").desc)
                .fetchAll(db)

            let formatter = ISO8601DateFormatter()
            var lines: [String] = [
                "plant_name,species_common,room_name,action_type,amount_ml,summary,performed_at_utc"
            ]
            for action in actions {
                let plant = plantsById[action.plantId]
                let roomName = action.roomId.flatMap { roomsById[$0]?.name }
                    ?? plant?.roomId.flatMap { roomsById[$0]?.name }
                    ?? ""
                let timestampDate = Date(timeIntervalSince1970: Double(action.performedAt) / 1000.0)
                let fields: [String] = [
                    plant?.nickname ?? "",
                    plant?.speciesCommon ?? "",
                    roomName,
                    action.actionType.rawValue,
                    action.amountMl.map(String.init) ?? "",
                    action.summary1Line,
                    formatter.string(from: timestampDate)
                ]
                lines.append(fields.map(Self.escapeCSVField).joined(separator: ","))
            }
            return lines.joined(separator: "\r\n") + "\r\n"
        }
        return Data(csvString.utf8)
    }

    // MARK: - Local Backups & Guideline 5.1.1(v) Hard Erase

    public func createLocalBackupSnapshot(in directory: URL, now: Date = Date()) async throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = Int64(now.timeIntervalSince1970 * 1000)
        let targetURL = directory.appendingPathComponent("savia-backup-\(stamp).sqlite")
        let escapedPath = targetURL.path.replacingOccurrences(of: "'", with: "''")
        try await dbWriter.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM INTO '\(escapedPath)';")
        }
        try trimOldBackups(in: directory, maxCount: AppGroupConstants.maxLocalBackupSnapshots)
        return targetURL
    }

    /// Permanently erases all local rows across all 12 canonical tables + offline queue
    /// for in-app Account Deletion (App Store Guideline 5.1.1(v)).
    public func eraseAllLocalData() async throws {
        try await dbWriter.write { db in
            let tables = [
                "offline_sync_queue",
                "deletion_jobs",
                "device_push_tokens",
                "tool_audit_log",
                "proactive_jobs",
                "ai_runs",
                "ai_messages",
                "ai_threads",
                "care_actions",
                "photos",
                "plants",
                "rooms",
                "users"
            ]
            for table in tables {
                try db.execute(sql: "DELETE FROM \(table);")
            }
        }
    }

    /// Lists table names in SQLite for schema integrity verification.
    public func listUserTableNames() async throws -> [String] {
        try await dbWriter.read { db in
            try String.fetchAll(
                db,
                sql: """
                SELECT name FROM sqlite_master
                WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations'
                ORDER BY name ASC
                """
            )
        }
    }

    private func trimOldBackups(in directory: URL, maxCount: Int) throws {
        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension == "sqlite" }
        .sorted { $0.lastPathComponent > $1.lastPathComponent }

        if files.count > maxCount {
            for staleFile in files.dropFirst(maxCount) {
                try? FileManager.default.removeItem(at: staleFile)
            }
        }
    }

    private static func escapeCSVField(_ value: String) -> String {
        let needsQuoting = value.contains(",")
            || value.contains("\"")
            || value.contains("\n")
            || value.contains("\r")
        guard needsQuoting else { return value }
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
