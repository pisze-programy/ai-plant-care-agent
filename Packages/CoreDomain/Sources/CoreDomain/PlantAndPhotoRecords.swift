import Foundation

public enum PlantHealthStatus: String, CaseIterable, Codable, Hashable, Sendable {
    case healthy
    case watch
    case actionNeeded = "action_needed"
    case urgent

    public func consumerLabel(in language: AppLanguage) -> String {
        switch (self, language) {
        case (.healthy, .en): return "Happy"
        case (.healthy, .pl): return "Świetna forma"
        case (.watch, .en): return "Check soil"
        case (.watch, .pl): return "Sprawdź ziemię"
        case (.actionNeeded, .en): return "Needs attention"
        case (.actionNeeded, .pl): return "Wymaga uwagi"
        case (.urgent, .en): return "Needs care"
        case (.urgent, .pl): return "Pilna opieka"
        }
    }
}

/// Mirrors D1 `plants` table (table 3 of 12).
public struct PlantRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var roomId: String?
    public var nickname: String
    public var speciesCommon: String?
    public var speciesScientific: String?
    public var potType: String?
    public var potSizeCm: Int?
    public var soilType: String?
    public var careProfileJson: String
    public var healthStatus: PlantHealthStatus
    public var primaryPhotoId: String?
    public var lastWateredAt: Int64?
    public var nextCheckAt: Int64?
    public var pausedUntil: Int64?
    public var createdAt: Int64
    public var updatedAt: Int64
    public var deletedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case roomId = "room_id"
        case nickname
        case speciesCommon = "species_common"
        case speciesScientific = "species_scientific"
        case potType = "pot_type"
        case potSizeCm = "pot_size_cm"
        case soilType = "soil_type"
        case careProfileJson = "care_profile_json"
        case healthStatus = "health_status"
        case primaryPhotoId = "primary_photo_id"
        case lastWateredAt = "last_watered_at"
        case nextCheckAt = "next_check_at"
        case pausedUntil = "paused_until"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }

    public init(
        id: String,
        userId: String,
        roomId: String? = nil,
        nickname: String,
        speciesCommon: String? = nil,
        speciesScientific: String? = nil,
        potType: String? = nil,
        potSizeCm: Int? = nil,
        soilType: String? = nil,
        careProfileJson: String = "{}",
        healthStatus: PlantHealthStatus = .healthy,
        primaryPhotoId: String? = nil,
        lastWateredAt: Int64? = nil,
        nextCheckAt: Int64? = nil,
        pausedUntil: Int64? = nil,
        createdAt: Int64,
        updatedAt: Int64,
        deletedAt: Int64? = nil
    ) {
        self.id = id
        self.userId = userId
        self.roomId = roomId
        self.nickname = nickname
        self.speciesCommon = speciesCommon
        self.speciesScientific = speciesScientific
        self.potType = potType
        self.potSizeCm = potSizeCm
        self.soilType = soilType
        self.careProfileJson = careProfileJson
        self.healthStatus = healthStatus
        self.primaryPhotoId = primaryPhotoId
        self.lastWateredAt = lastWateredAt
        self.nextCheckAt = nextCheckAt
        self.pausedUntil = pausedUntil
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    /// Convenience initializer accepting a typed `BotanicalCareProfile`.
    public init(
        id: String,
        userId: String,
        roomId: String? = nil,
        nickname: String,
        speciesCommon: String? = nil,
        speciesScientific: String? = nil,
        careProfile: BotanicalCareProfile,
        healthStatus: PlantHealthStatus = .healthy,
        primaryPhotoId: String? = nil,
        lastWateredAt: Int64? = nil,
        nextCheckAt: Int64? = nil,
        pausedUntil: Int64? = nil,
        createdAt: Int64,
        updatedAt: Int64,
        deletedAt: Int64? = nil
    ) {
        self.init(
            id: id,
            userId: userId,
            roomId: roomId,
            nickname: nickname,
            speciesCommon: speciesCommon,
            speciesScientific: speciesScientific,
            potType: careProfile.potMaterial.rawValue,
            potSizeCm: careProfile.potDiameterCm,
            soilType: careProfile.soilMix,
            careProfileJson: careProfile.toJSONString(),
            healthStatus: healthStatus,
            primaryPhotoId: primaryPhotoId,
            lastWateredAt: lastWateredAt,
            nextCheckAt: nextCheckAt,
            pausedUntil: pausedUntil,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }

    /// Decoded structured botanical care profile from `careProfileJson`.
    public var careProfile: BotanicalCareProfile? {
        get { BotanicalCareProfile.fromJSONString(careProfileJson) }
        set {
            if let newValue {
                careProfileJson = newValue.toJSONString()
                potType = newValue.potMaterial.rawValue
                potSizeCm = newValue.potDiameterCm
                soilType = newValue.soilMix
            } else {
                careProfileJson = "{}"
            }
        }
    }

    /// Returns `true` only when a plant can safely accept a 1-tap quick-water button at `nowMs`.
    /// Recovering, watched, urgent, paused-watering, or plants watered within 24 hours return `false`.
    public func canQuickWater(nowMs: Int64) -> Bool {
        guard healthStatus != .watch, healthStatus != .urgent else { return false }
        guard let profile = careProfile else { return false }
        guard profile.activeRecoveryPlan == nil else { return false }
        guard let volumeMl = profile.waterVolumeMl, volumeMl > 0 else { return false }
        if let pausedUntil, pausedUntil > nowMs {
            return false
        }
        if let lastWateredAt, nowMs - lastWateredAt < 86_400_000 {
            return false
        }
        return true
    }

    /// Returns `true` only when a plant can safely accept a 1-tap quick-water button right now.
    /// Recovering, watched, urgent, paused-watering, or plants watered within 24 hours return `false`.
    public var canQuickWater: Bool {
        canQuickWater(nowMs: Int64(Date().timeIntervalSince1970 * 1000))
    }
}

public enum PhotoKind: String, CaseIterable, Codable, Hashable, Sendable {
    case plantTimeline = "plant_timeline"
    case roomPlacement = "room_placement"
    case onboarding
    case chatAttachment = "chat_attachment"
}

/// Mirrors D1 `photos` table (table 4 of 12).
/// Internal captioning metadata (`altTextShort`, `visualObservationsJson`, `captionModel`, byte sizes)
/// must NEVER be displayed in consumer UI views.
public struct PhotoRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var userId: String
    public var plantId: String?
    public var roomId: String?
    public var kind: PhotoKind
    public var r2FullKey: String
    public var r2ThumbKey: String
    public var sha256: String
    public var mimeType: String
    public var bytesFull: Int
    public var bytesThumb: Int
    public var width: Int
    public var height: Int
    public var altTextShort: String
    public var visualObservationsJson: String
    public var captionModel: String
    public var capturedAt: Int64
    public var updatedAt: Int64
    public var deletedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case plantId = "plant_id"
        case roomId = "room_id"
        case kind
        case r2FullKey = "r2_full_key"
        case r2ThumbKey = "r2_thumb_key"
        case sha256
        case mimeType = "mime_type"
        case bytesFull = "bytes_full"
        case bytesThumb = "bytes_thumb"
        case width
        case height
        case altTextShort = "alt_text_short"
        case visualObservationsJson = "visual_observations_json"
        case captionModel = "caption_model"
        case capturedAt = "captured_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }

    public init(
        id: String,
        userId: String,
        plantId: String? = nil,
        roomId: String? = nil,
        kind: PhotoKind,
        r2FullKey: String,
        r2ThumbKey: String,
        sha256: String,
        mimeType: String = "image/jpeg",
        bytesFull: Int,
        bytesThumb: Int,
        width: Int,
        height: Int,
        altTextShort: String,
        visualObservationsJson: String = "{}",
        captionModel: String,
        capturedAt: Int64,
        updatedAt: Int64,
        deletedAt: Int64? = nil
    ) {
        self.id = id
        self.userId = userId
        self.plantId = plantId
        self.roomId = roomId
        self.kind = kind
        self.r2FullKey = r2FullKey
        self.r2ThumbKey = r2ThumbKey
        self.sha256 = sha256
        self.mimeType = mimeType
        self.bytesFull = bytesFull
        self.bytesThumb = bytesThumb
        self.width = width
        self.height = height
        self.altTextShort = altTextShort
        self.visualObservationsJson = visualObservationsJson
        self.captionModel = captionModel
        self.capturedAt = capturedAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}
