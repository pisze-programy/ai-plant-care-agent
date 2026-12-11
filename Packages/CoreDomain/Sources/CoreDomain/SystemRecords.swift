import Foundation

public enum ProactiveJobType: String, CaseIterable, Codable, Hashable, Sendable {
    case waterCheck = "water_check"
    case soilFollowup = "soil_followup"
    case photoFollowup = "photo_followup"
    case careReminder = "care_reminder"
}

public enum ProactiveJobStatus: String, CaseIterable, Codable, Hashable, Sendable {
    case pending
    case processing
    case sent
    case completed
    case snoozed
    case cancelled
    case deadLetter = "dead_letter"
}

/// Mirrors D1 `proactive_jobs` table (table 9 of 12).
public struct ProactiveJobRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var roomId: String?
    public var plantId: String
    public var jobType: ProactiveJobType
    public var dueAt: Int64
    public var suggestedActionJson: String
    public var promptGoal: String
    public var status: ProactiveJobStatus
    public var retryCount: Int
    public var lockedAt: Int64?
    public var lastError: String?
    public var createdAt: Int64
    public var updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case roomId = "room_id"
        case plantId = "plant_id"
        case jobType = "job_type"
        case dueAt = "due_at"
        case suggestedActionJson = "suggested_action_json"
        case promptGoal = "prompt_goal"
        case status
        case retryCount = "retry_count"
        case lockedAt = "locked_at"
        case lastError = "last_error"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(
        id: String,
        userId: String,
        roomId: String? = nil,
        plantId: String,
        jobType: ProactiveJobType,
        dueAt: Int64,
        suggestedActionJson: String = "{}",
        promptGoal: String,
        status: ProactiveJobStatus = .pending,
        retryCount: Int = 0,
        lockedAt: Int64? = nil,
        lastError: String? = nil,
        createdAt: Int64,
        updatedAt: Int64
    ) {
        self.id = id
        self.userId = userId
        self.roomId = roomId
        self.plantId = plantId
        self.jobType = jobType
        self.dueAt = dueAt
        self.suggestedActionJson = suggestedActionJson
        self.promptGoal = promptGoal
        self.status = status
        self.retryCount = retryCount
        self.lockedAt = lockedAt
        self.lastError = lastError
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Mirrors D1 `tool_audit_log` table (table 10 of 12).
public struct ToolAuditRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var runId: String?
    public var toolName: String
    public var entityType: String
    public var entityId: String
    public var beforeJson: String?
    public var afterJson: String?
    public var undoneAt: Int64?
    public var createdAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case runId = "run_id"
        case toolName = "tool_name"
        case entityType = "entity_type"
        case entityId = "entity_id"
        case beforeJson = "before_json"
        case afterJson = "after_json"
        case undoneAt = "undone_at"
        case createdAt = "created_at"
    }

    public init(
        id: String,
        userId: String,
        runId: String? = nil,
        toolName: String,
        entityType: String,
        entityId: String,
        beforeJson: String? = nil,
        afterJson: String? = nil,
        undoneAt: Int64? = nil,
        createdAt: Int64
    ) {
        self.id = id
        self.userId = userId
        self.runId = runId
        self.toolName = toolName
        self.entityType = entityType
        self.entityId = entityId
        self.beforeJson = beforeJson
        self.afterJson = afterJson
        self.undoneAt = undoneAt
        self.createdAt = createdAt
    }
}

public enum APNsEnvironment: String, CaseIterable, Codable, Hashable, Sendable {
    case production
    case sandbox
}

/// Mirrors D1 `device_push_tokens` table (table 11 of 12).
public struct DevicePushTokenRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var deviceName: String?
    public var apnsToken: String?
    public var apnsEnv: APNsEnvironment
    public var refreshTokenHash: String
    public var refreshExpiresAt: Int64
    public var revokedAt: Int64?
    public var createdAt: Int64
    public var updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case deviceName = "device_name"
        case apnsToken = "apns_token"
        case apnsEnv = "apns_env"
        case refreshTokenHash = "refresh_token_hash"
        case refreshExpiresAt = "refresh_expires_at"
        case revokedAt = "revoked_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(
        id: String,
        userId: String,
        deviceName: String? = nil,
        apnsToken: String? = nil,
        apnsEnv: APNsEnvironment = .production,
        refreshTokenHash: String,
        refreshExpiresAt: Int64,
        revokedAt: Int64? = nil,
        createdAt: Int64,
        updatedAt: Int64
    ) {
        self.id = id
        self.userId = userId
        self.deviceName = deviceName
        self.apnsToken = apnsToken
        self.apnsEnv = apnsEnv
        self.refreshTokenHash = refreshTokenHash
        self.refreshExpiresAt = refreshExpiresAt
        self.revokedAt = revokedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum DeletionJobStatus: String, CaseIterable, Codable, Hashable, Sendable {
    case pending
    case completed
}

/// Mirrors D1 `deletion_jobs` table (table 12 of 12).
public struct DeletionJobRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var r2Prefix: String
    public var status: DeletionJobStatus
    public var createdAt: Int64
    public var completedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case r2Prefix = "r2_prefix"
        case status
        case createdAt = "created_at"
        case completedAt = "completed_at"
    }

    public init(
        id: String,
        r2Prefix: String,
        status: DeletionJobStatus = .pending,
        createdAt: Int64,
        completedAt: Int64? = nil
    ) {
        self.id = id
        self.r2Prefix = r2Prefix
        self.status = status
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}

public enum OfflineQueueKind: String, CaseIterable, Codable, Hashable, Sendable {
    case careAction = "care_action"
    case photoUpload = "photo_upload"
    case preferencesPatch = "preferences_patch"
    case undoAction = "undo_action"
}

/// Local SQLite offline outbox item synced automatically via `POST /v1/sync/push`.
public struct OfflineQueueItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var kind: OfflineQueueKind
    public var payloadJson: String
    public var idempotencyKey: String
    public var createdAt: Int64
    public var retryCount: Int
    public var lastError: String?

    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case payloadJson = "payload_json"
        case idempotencyKey = "idempotency_key"
        case createdAt = "created_at"
        case retryCount = "retry_count"
        case lastError = "last_error"
    }

    public init(
        id: String = UUID().uuidString,
        kind: OfflineQueueKind,
        payloadJson: String,
        idempotencyKey: String = UUID().uuidString,
        createdAt: Int64,
        retryCount: Int = 0,
        lastError: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.payloadJson = payloadJson
        self.idempotencyKey = idempotencyKey
        self.createdAt = createdAt
        self.retryCount = retryCount
        self.lastError = lastError
    }
}
