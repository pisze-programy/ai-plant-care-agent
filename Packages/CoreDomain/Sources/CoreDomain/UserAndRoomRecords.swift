import Foundation

/// Mirrors D1 `users` table (table 1 of 12).
public struct UserRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var appleSub: String
    public var emailHash: String?
    public var preferredLanguage: AppLanguage
    public var measurementUnit: MeasurementUnit
    public var appleRefreshTokenEnc: String?
    public var storekitOriginalTxId: String?
    public var aiDailyQuota: Int
    public var featureOverridesJson: String
    public var reminderTime: String
    public var quietHoursStart: String
    public var quietHoursEnd: String
    public var timezone: String
    public var createdAt: Int64
    public var updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case appleSub = "apple_sub"
        case emailHash = "email_hash"
        case preferredLanguage = "preferred_language"
        case measurementUnit = "measurement_unit"
        case appleRefreshTokenEnc = "apple_refresh_token_enc"
        case storekitOriginalTxId = "storekit_original_tx_id"
        case aiDailyQuota = "ai_daily_quota"
        case featureOverridesJson = "feature_overrides_json"
        case reminderTime = "reminder_time"
        case quietHoursStart = "quiet_hours_start"
        case quietHoursEnd = "quiet_hours_end"
        case timezone
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(
        id: String,
        appleSub: String,
        emailHash: String? = nil,
        preferredLanguage: AppLanguage = .en,
        measurementUnit: MeasurementUnit = .metric,
        appleRefreshTokenEnc: String? = nil,
        storekitOriginalTxId: String? = nil,
        aiDailyQuota: Int = 20,
        featureOverridesJson: String = "{}",
        reminderTime: String = "08:30",
        quietHoursStart: String = "22:00",
        quietHoursEnd: String = "08:00",
        timezone: String = "UTC",
        createdAt: Int64,
        updatedAt: Int64
    ) {
        self.id = id
        self.appleSub = appleSub
        self.emailHash = emailHash
        self.preferredLanguage = preferredLanguage
        self.measurementUnit = measurementUnit
        self.appleRefreshTokenEnc = appleRefreshTokenEnc
        self.storekitOriginalTxId = storekitOriginalTxId
        self.aiDailyQuota = aiDailyQuota
        self.featureOverridesJson = featureOverridesJson
        self.reminderTime = reminderTime
        self.quietHoursStart = quietHoursStart
        self.quietHoursEnd = quietHoursEnd
        self.timezone = timezone
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Mirrors D1 `rooms` table (table 2 of 12).
public struct RoomRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var name: String
    public var lightNotes: String?
    public var placementPhotoId: String?
    public var agentNotesJson: String
    public var createdAt: Int64
    public var updatedAt: Int64
    public var deletedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case name
        case lightNotes = "light_notes"
        case placementPhotoId = "placement_photo_id"
        case agentNotesJson = "agent_notes_json"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }

    public init(
        id: String,
        userId: String,
        name: String,
        lightNotes: String? = nil,
        placementPhotoId: String? = nil,
        agentNotesJson: String = "{}",
        createdAt: Int64,
        updatedAt: Int64,
        deletedAt: Int64? = nil
    ) {
        self.id = id
        self.userId = userId
        self.name = name
        self.lightNotes = lightNotes
        self.placementPhotoId = placementPhotoId
        self.agentNotesJson = agentNotesJson
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}
