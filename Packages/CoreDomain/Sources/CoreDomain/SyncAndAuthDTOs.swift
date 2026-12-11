import Foundation

public struct PhotoIngestRequest: Equatable, Hashable, Sendable {
    public var plantId: String?
    public var roomId: String?
    public var kind: PhotoKind
    public var fullJPEGData: Data
    public var thumbJPEGData: Data
    public var sha256: String
    public var width: Int
    public var height: Int
    public var triggerOnboarding: Bool
    public var language: AppLanguage
    public var measurementUnit: MeasurementUnit
    public var idempotencyKey: String
    public var sampleHint: String?

    public init(
        plantId: String? = nil,
        roomId: String? = nil,
        kind: PhotoKind,
        fullJPEGData: Data,
        thumbJPEGData: Data,
        sha256: String,
        width: Int,
        height: Int,
        triggerOnboarding: Bool = false,
        language: AppLanguage = .en,
        measurementUnit: MeasurementUnit = .metric,
        idempotencyKey: String = UUID().uuidString,
        sampleHint: String? = nil
    ) {
        self.plantId = plantId
        self.roomId = roomId
        self.kind = kind
        self.fullJPEGData = fullJPEGData
        self.thumbJPEGData = thumbJPEGData
        self.sha256 = sha256
        self.width = width
        self.height = height
        self.triggerOnboarding = triggerOnboarding
        self.language = language
        self.measurementUnit = measurementUnit
        self.idempotencyKey = idempotencyKey
        self.sampleHint = sampleHint
    }
}

public struct PhotoIngestResponse: Codable, Equatable, Hashable, Sendable {
    public var photo: PhotoRecord
    public var photoQuality: OnboardingPhotoQuality
    public var retakeGuidance: String?
    public var candidates: [OnboardingCandidate]
    public var isLowConfidence: Bool

    enum CodingKeys: String, CodingKey {
        case photo
        case photoQuality = "photo_quality"
        case retakeGuidance = "retake_guidance"
        case candidates
        case isLowConfidence = "is_low_confidence"
    }

    public init(
        photo: PhotoRecord,
        photoQuality: OnboardingPhotoQuality = .clear,
        retakeGuidance: String? = nil,
        candidates: [OnboardingCandidate] = [],
        isLowConfidence: Bool = false
    ) {
        self.photo = photo
        self.photoQuality = photoQuality
        self.retakeGuidance = retakeGuidance
        self.candidates = candidates
        self.isLowConfidence = isLowConfidence
    }
}

public struct CareActionLogRequest: Codable, Equatable, Hashable, Sendable {
    public var plantId: String
    public var roomId: String?
    public var actionType: CareActionType
    public var amountMl: Int?
    public var summary1Line: String?
    public var photoId: String?
    public var source: CareActionSource
    public var performedAt: Int64
    public var idempotencyKey: String

    enum CodingKeys: String, CodingKey {
        case plantId = "plant_id"
        case roomId = "room_id"
        case actionType = "action_type"
        case amountMl = "amount_ml"
        case summary1Line = "summary_1line"
        case photoId = "photo_id"
        case source
        case performedAt = "performed_at"
        case idempotencyKey = "idempotency_key"
    }

    public init(
        plantId: String,
        roomId: String? = nil,
        actionType: CareActionType,
        amountMl: Int? = nil,
        summary1Line: String? = nil,
        photoId: String? = nil,
        source: CareActionSource,
        performedAt: Int64,
        idempotencyKey: String = UUID().uuidString
    ) {
        self.plantId = plantId
        self.roomId = roomId
        self.actionType = actionType
        self.amountMl = amountMl
        self.summary1Line = summary1Line
        self.photoId = photoId
        self.source = source
        self.performedAt = performedAt
        self.idempotencyKey = idempotencyKey
    }
}

public struct CareActionLogResponse: Codable, Equatable, Hashable, Sendable {
    public var careAction: CareActionRecord
    public var updatedPlant: PlantRecord?
    public var quietChange: QuietChangeReference?

    enum CodingKeys: String, CodingKey {
        case careAction = "care_action"
        case updatedPlant = "updated_plant"
        case quietChange = "quiet_change"
    }

    public init(
        careAction: CareActionRecord,
        updatedPlant: PlantRecord? = nil,
        quietChange: QuietChangeReference? = nil
    ) {
        self.careAction = careAction
        self.updatedPlant = updatedPlant
        self.quietChange = quietChange
    }
}

public struct UndoActionResponse: Codable, Equatable, Hashable, Sendable {
    public var auditId: String
    public var undoneAt: Int64
    public var restoredPlant: PlantRecord?
    public var revertedActionId: String?
    public var consumerConfirmation: String

    enum CodingKeys: String, CodingKey {
        case auditId = "audit_id"
        case undoneAt = "undone_at"
        case restoredPlant = "restored_plant"
        case revertedActionId = "reverted_action_id"
        case consumerConfirmation = "consumer_confirmation"
    }

    public init(
        auditId: String,
        undoneAt: Int64,
        restoredPlant: PlantRecord? = nil,
        revertedActionId: String? = nil,
        consumerConfirmation: String
    ) {
        self.auditId = auditId
        self.undoneAt = undoneAt
        self.restoredPlant = restoredPlant
        self.revertedActionId = revertedActionId
        self.consumerConfirmation = consumerConfirmation
    }
}

/// Care Journal payload for a room (`GET /v1/rooms/:id/dossier`).
public struct RoomJournalSnapshot: Codable, Equatable, Hashable, Sendable {
    public var room: RoomRecord
    public var plants: [PlantRecord]
    public var roomMemories: [String]
    public var recentCare: [CareActionRecord]
    public var upcomingChecks: [ProactiveJobRecord]

    enum CodingKeys: String, CodingKey {
        case room
        case plants
        case roomMemories = "room_memories"
        case recentCare = "recent_care"
        case upcomingChecks = "upcoming_checks"
    }

    public init(
        room: RoomRecord,
        plants: [PlantRecord],
        roomMemories: [String],
        recentCare: [CareActionRecord],
        upcomingChecks: [ProactiveJobRecord]
    ) {
        self.room = room
        self.plants = plants
        self.roomMemories = roomMemories
        self.recentCare = recentCare
        self.upcomingChecks = upcomingChecks
    }
}

public struct PreferencesPatchRequest: Codable, Equatable, Hashable, Sendable {
    public var preferredLanguage: AppLanguage?
    public var measurementUnit: MeasurementUnit?
    public var reminderTime: String?
    public var quietHoursStart: String?
    public var quietHoursEnd: String?
    public var timezone: String?

    enum CodingKeys: String, CodingKey {
        case preferredLanguage = "preferred_language"
        case measurementUnit = "measurement_unit"
        case reminderTime = "reminder_time"
        case quietHoursStart = "quiet_hours_start"
        case quietHoursEnd = "quiet_hours_end"
        case timezone
    }

    public init(
        preferredLanguage: AppLanguage? = nil,
        measurementUnit: MeasurementUnit? = nil,
        reminderTime: String? = nil,
        quietHoursStart: String? = nil,
        quietHoursEnd: String? = nil,
        timezone: String? = nil
    ) {
        self.preferredLanguage = preferredLanguage
        self.measurementUnit = measurementUnit
        self.reminderTime = reminderTime
        self.quietHoursStart = quietHoursStart
        self.quietHoursEnd = quietHoursEnd
        self.timezone = timezone
    }
}

public struct AppleAuthRequest: Codable, Equatable, Hashable, Sendable {
    public var identityToken: String
    public var authorizationCode: String
    public var deviceName: String?

    enum CodingKeys: String, CodingKey {
        case identityToken = "identity_token"
        case authorizationCode = "authorization_code"
        case deviceName = "device_name"
    }

    public init(
        identityToken: String,
        authorizationCode: String,
        deviceName: String? = nil
    ) {
        self.identityToken = identityToken
        self.authorizationCode = authorizationCode
        self.deviceName = deviceName
    }
}

public struct AuthSession: Codable, Equatable, Hashable, Sendable {
    public var user: UserRecord
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Int64

    enum CodingKeys: String, CodingKey {
        case user
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresAt = "expires_at"
    }

    public init(
        user: UserRecord,
        accessToken: String,
        refreshToken: String,
        expiresAt: Int64
    ) {
        self.user = user
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }
}

public struct AccountDeletionResponse: Codable, Equatable, Hashable, Sendable {
    public var deletedAt: Int64

    enum CodingKeys: String, CodingKey {
        case deletedAt = "deleted_at"
    }

    public init(deletedAt: Int64) {
        self.deletedAt = deletedAt
    }
}

public struct DevicePushTokenRequest: Codable, Equatable, Hashable, Sendable {
    public var apnsToken: String
    public var apnsEnv: APNsEnvironment
    public var deviceName: String?

    enum CodingKeys: String, CodingKey {
        case apnsToken = "apns_token"
        case apnsEnv = "apns_env"
        case deviceName = "device_name"
    }

    public init(
        apnsToken: String,
        apnsEnv: APNsEnvironment,
        deviceName: String? = nil
    ) {
        self.apnsToken = apnsToken
        self.apnsEnv = apnsEnv
        self.deviceName = deviceName
    }
}

public struct SyncPushRequest: Codable, Equatable, Hashable, Sendable {
    public var items: [OfflineQueueItem]

    public init(items: [OfflineQueueItem]) {
        self.items = items
    }
}

public struct SyncPushResponse: Codable, Equatable, Hashable, Sendable {
    public var acceptedIds: [String]
    public var serverTimestamp: Int64

    enum CodingKeys: String, CodingKey {
        case acceptedIds = "accepted_ids"
        case serverTimestamp = "server_timestamp"
    }

    public init(acceptedIds: [String], serverTimestamp: Int64) {
        self.acceptedIds = acceptedIds
        self.serverTimestamp = serverTimestamp
    }
}

public struct SyncPullResponse: Codable, Equatable, Hashable, Sendable {
    public var cursor: Int64
    public var rooms: [RoomRecord]
    public var plants: [PlantRecord]
    public var careActions: [CareActionRecord]
    public var proactiveJobs: [ProactiveJobRecord]

    enum CodingKeys: String, CodingKey {
        case cursor
        case rooms
        case plants
        case careActions = "care_actions"
        case proactiveJobs = "proactive_jobs"
    }

    public init(
        cursor: Int64,
        rooms: [RoomRecord] = [],
        plants: [PlantRecord] = [],
        careActions: [CareActionRecord] = [],
        proactiveJobs: [ProactiveJobRecord] = []
    ) {
        self.cursor = cursor
        self.rooms = rooms
        self.plants = plants
        self.careActions = careActions
        self.proactiveJobs = proactiveJobs
    }
}
