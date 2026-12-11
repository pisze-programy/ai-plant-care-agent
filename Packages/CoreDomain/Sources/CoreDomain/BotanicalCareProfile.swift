import Foundation

public enum CanopySize: String, CaseIterable, Codable, Hashable, Sendable {
    case compact
    case medium
    case large
    case trailing
}

public enum PotMaterial: String, CaseIterable, Codable, Hashable, Sendable {
    case terracotta
    case ceramicGlazed = "ceramic_glazed"
    case plastic
    case selfWatering = "self_watering"
    case cachepot
    case other
}

public enum GrowthStage: String, CaseIterable, Codable, Hashable, Sendable {
    case seedling
    case juvenile
    case mature
    case flowering
    case dormant
    case recovering
}

public enum LightExposure: String, CaseIterable, Codable, Hashable, Sendable {
    case brightDirect = "bright_direct"
    case brightIndirect = "bright_indirect"
    case medium
    case low
    case growLight = "grow_light"

    public func consumerCaption(in language: AppLanguage) -> String {
        switch (self, language) {
        case (.brightDirect, .en): return "Bright direct sun"
        case (.brightDirect, .pl): return "Mocne bezpośrednie słońce"
        case (.brightIndirect, .en): return "Bright indirect light"
        case (.brightIndirect, .pl): return "Jasne rozproszone światło"
        case (.medium, .en): return "Medium light"
        case (.medium, .pl): return "Średnie światło"
        case (.low, .en): return "Gentle low light"
        case (.low, .pl): return "Półcień"
        case (.growLight, .en): return "Grow lamp light"
        case (.growLight, .pl): return "Doświetlanie lampą"
        }
    }
}

/// Structured recovery plan for plants experiencing stress, pests, or overwatering.
public struct ActiveRecoveryPlan: Codable, Equatable, Hashable, Sendable {
    public var issue: String
    public var steps: [String]
    public var nextReviewAtUTC: String
    public var photoCheckReason: String?

    enum CodingKeys: String, CodingKey {
        case issue
        case steps
        case nextReviewAtUTC = "next_review_at_utc"
        case photoCheckReason = "photo_check_reason"
    }

    public init(
        issue: String,
        steps: [String],
        nextReviewAtUTC: String,
        photoCheckReason: String? = nil
    ) {
        self.issue = issue
        self.steps = steps
        self.nextReviewAtUTC = nextReviewAtUTC
        self.photoCheckReason = photoCheckReason
    }
}

/// Twelve-field canonical botanical care profile stored in `plants.care_profile_json`.
public struct BotanicalCareProfile: Codable, Equatable, Hashable, Sendable {
    public var canopySize: CanopySize
    public var plantHeightCm: Int?
    public var potDiameterCm: Int?
    public var potMaterial: PotMaterial
    public var hasDrainageHole: Bool?
    public var soilMix: String
    public var growthStage: GrowthStage
    public var lightExposure: LightExposure
    public var microclimateNotes: String
    public var waterVolumeMl: Int?
    public var baseCheckIntervalDays: Int
    public var activeRecoveryPlan: ActiveRecoveryPlan?

    enum CodingKeys: String, CodingKey {
        case canopySize = "canopy_size"
        case plantHeightCm = "plant_height_cm"
        case potDiameterCm = "pot_diameter_cm"
        case potMaterial = "pot_material"
        case hasDrainageHole = "has_drainage_hole"
        case soilMix = "soil_mix"
        case growthStage = "growth_stage"
        case lightExposure = "light_exposure"
        case microclimateNotes = "microclimate_notes"
        case waterVolumeMl = "water_volume_ml"
        case baseCheckIntervalDays = "base_check_interval_days"
        case activeRecoveryPlan = "active_recovery_plan"
    }

    public init(
        canopySize: CanopySize = .medium,
        plantHeightCm: Int? = nil,
        potDiameterCm: Int? = nil,
        potMaterial: PotMaterial = .ceramicGlazed,
        hasDrainageHole: Bool? = true,
        soilMix: String = "Well-draining indoor mix",
        growthStage: GrowthStage = .mature,
        lightExposure: LightExposure = .brightIndirect,
        microclimateNotes: String = "",
        waterVolumeMl: Int? = nil,
        baseCheckIntervalDays: Int = 7,
        activeRecoveryPlan: ActiveRecoveryPlan? = nil
    ) {
        self.canopySize = canopySize
        self.plantHeightCm = plantHeightCm
        self.potDiameterCm = potDiameterCm
        self.potMaterial = potMaterial
        self.hasDrainageHole = hasDrainageHole
        self.soilMix = soilMix
        self.growthStage = growthStage
        self.lightExposure = lightExposure
        self.microclimateNotes = microclimateNotes
        self.waterVolumeMl = waterVolumeMl
        self.baseCheckIntervalDays = min(max(baseCheckIntervalDays, 1), 90)
        self.activeRecoveryPlan = activeRecoveryPlan
    }

    /// Encodes the profile to a canonical JSON string suitable for `plants.care_profile_json`.
    public func toJSONString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    /// Decodes a `BotanicalCareProfile` from `plants.care_profile_json`, returning `nil` if empty or invalid.
    public static func fromJSONString(_ json: String) -> BotanicalCareProfile? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(BotanicalCareProfile.self, from: data)
    }
}
