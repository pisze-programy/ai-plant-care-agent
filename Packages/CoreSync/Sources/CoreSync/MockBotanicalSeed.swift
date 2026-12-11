import CoreDomain
import Foundation

/// Deterministic botanical seed data powering standalone Simulator previews and local mock runs.
/// Differentiates genuinely distinct species: Floor Monstera, recovering Fiddle Leaf Fig,
/// trailing Golden Pothos, and compact terracotta Pearl Echeveria succulent.
public enum MockBotanicalSeed {
    public static let userId = "user-savia-local"
    public static let livingRoomId = "room-living"
    public static let bedroomId = "room-bedroom"

    public static let monsteraId = "plant-monstera"
    public static let ficusId = "plant-ficus"
    public static let pothosId = "plant-pothos"
    public static let succulentId = "plant-succulent"

    public static func makeDefaultUser(nowMs: Int64) -> UserRecord {
        UserRecord(
            id: userId,
            appleSub: "apple.local.preview",
            emailHash: nil,
            preferredLanguage: .en,
            measurementUnit: .metric,
            aiDailyQuota: -1,
            reminderTime: "08:30",
            quietHoursStart: "22:00",
            quietHoursEnd: "08:00",
            timezone: TimeZone.current.identifier,
            createdAt: nowMs - 86_400_000 * 30,
            updatedAt: nowMs
        )
    }

    public static func makeDefaultRooms(nowMs: Int64) -> [RoomRecord] {
        [
            RoomRecord(
                id: livingRoomId,
                userId: userId,
                name: "Living Room",
                lightNotes: "Bright indirect light near east window",
                placementPhotoId: "photo-room-living",
                agentNotesJson: #"{"light":"East window, gentle morning sun","heating":"Radiator warms air in winter"}"#,
                createdAt: nowMs - 86_400_000 * 30,
                updatedAt: nowMs
            ),
            RoomRecord(
                id: bedroomId,
                userId: userId,
                name: "Bedroom",
                lightNotes: "Sunny south windowsill",
                placementPhotoId: "photo-room-bedroom",
                agentNotesJson: #"{"light":"Direct afternoon sun on sill"}"#,
                createdAt: nowMs - 86_400_000 * 25,
                updatedAt: nowMs
            )
        ]
    }

    public static func makeDefaultPlants(nowMs: Int64) -> [PlantRecord] {
        [
            makeMonsteraPlant(nowMs: nowMs),
            makeFicusPlant(nowMs: nowMs),
            makePothosPlant(nowMs: nowMs),
            makeSucculentPlant(nowMs: nowMs)
        ]
    }

    public static func makeDefaultCareActions(nowMs: Int64) -> [CareActionRecord] {
        let dayMs: Int64 = 86_400_000
        return [
            CareActionRecord(
                id: "care-seed-1",
                userId: userId,
                plantId: monsteraId,
                roomId: livingRoomId,
                actionType: .water,
                amountMl: 500,
                summary1Line: "Watered 500 ml",
                source: .chatChip,
                performedAt: nowMs - dayMs * 8,
                updatedAt: nowMs - dayMs * 8
            ),
            CareActionRecord(
                id: "care-seed-2",
                userId: userId,
                plantId: ficusId,
                roomId: livingRoomId,
                actionType: .soilCheck,
                amountMl: nil,
                summary1Line: "Checked soil · Still damp deeper down",
                source: .chatChip,
                performedAt: nowMs - dayMs * 2,
                updatedAt: nowMs - dayMs * 2
            ),
            CareActionRecord(
                id: "care-seed-3",
                userId: userId,
                plantId: succulentId,
                roomId: bedroomId,
                actionType: .water,
                amountMl: 45,
                summary1Line: "Watered 45 ml",
                source: .chatChip,
                performedAt: nowMs - dayMs * 10,
                updatedAt: nowMs - dayMs * 10
            )
        ]
    }

    public static func makeDefaultProactiveJobs(nowMs: Int64) -> [ProactiveJobRecord] {
        let dayMs: Int64 = 86_400_000
        return [
            ProactiveJobRecord(
                id: "job-seed-monstera",
                userId: userId,
                roomId: livingRoomId,
                plantId: monsteraId,
                jobType: .waterCheck,
                dueAt: nowMs,
                promptGoal: "Morning soil check for Monstera",
                status: .pending,
                createdAt: nowMs - dayMs * 7,
                updatedAt: nowMs
            ),
            ProactiveJobRecord(
                id: "job-seed-ficus",
                userId: userId,
                roomId: livingRoomId,
                plantId: ficusId,
                jobType: .photoFollowup,
                dueAt: nowMs + dayMs * 3,
                promptGoal: "Follow-up leaf check on Fiddle Leaf Fig recovery",
                status: .pending,
                createdAt: nowMs - dayMs * 2,
                updatedAt: nowMs
            )
        ]
    }

    public static func onboardingCandidates(
        language: AppLanguage,
        unit: MeasurementUnit,
        sequenceIndex: Int
    ) -> [OnboardingCandidate] {
        switch sequenceIndex % 3 {
        case 0:
            return [makeFicusCandidate(language: language, unit: unit)]
        case 1:
            return [makeSucculentCandidate(language: language, unit: unit)]
        default:
            return [makeMonsteraCandidate(language: language, unit: unit)]
        }
    }

    private static func makeMonsteraPlant(nowMs: Int64) -> PlantRecord {
        let dayMs: Int64 = 86_400_000
        let profile = BotanicalCareProfile(
            canopySize: .large,
            plantHeightCm: 135,
            potDiameterCm: 28,
            potMaterial: .ceramicGlazed,
            hasDrainageHole: true,
            soilMix: "Chunky aroid bark and perlite mix",
            growthStage: .mature,
            lightExposure: .brightIndirect,
            microclimateNotes: "2 m from east window; dries slightly faster near winter radiator",
            waterVolumeMl: 500,
            baseCheckIntervalDays: 8
        )
        return PlantRecord(
            id: monsteraId,
            userId: userId,
            roomId: livingRoomId,
            nickname: "Monstera",
            speciesCommon: "Monstera",
            speciesScientific: "Monstera deliciosa",
            careProfile: profile,
            healthStatus: .actionNeeded,
            primaryPhotoId: "photo-monstera-1",
            lastWateredAt: nowMs - dayMs * 8,
            nextCheckAt: nowMs,
            createdAt: nowMs - dayMs * 30,
            updatedAt: nowMs
        )
    }

    private static func makeFicusPlant(nowMs: Int64) -> PlantRecord {
        let dayMs: Int64 = 86_400_000
        let profile = BotanicalCareProfile(
            canopySize: .large,
            plantHeightCm: 112,
            potDiameterCm: 24,
            potMaterial: .cachepot,
            hasDrainageHole: true,
            soilMix: "Aerated indoor foliage mix",
            growthStage: .recovering,
            lightExposure: .brightIndirect,
            microclimateNotes: "Sensitive to cold drafts and standing water in saucer",
            waterVolumeMl: 350,
            baseCheckIntervalDays: 10,
            activeRecoveryPlan: ActiveRecoveryPlan(
                issue: "Too much moisture and lower winter light",
                steps: [
                    "Let the top 5 cm of soil dry fully before watering again",
                    "Empty any standing water from the saucer right away",
                    "Move 1 m closer to the bright east window away from drafts"
                ],
                nextReviewAtUTC: "2026-12-19T08:30:00Z",
                photoCheckReason: "Check lower leaves for any new brown spots"
            )
        )
        return PlantRecord(
            id: ficusId,
            userId: userId,
            roomId: livingRoomId,
            nickname: "Fiddle Leaf Fig",
            speciesCommon: "Fiddle Leaf Fig",
            speciesScientific: "Ficus lyrata",
            careProfile: profile,
            healthStatus: .watch,
            primaryPhotoId: "photo-ficus-today",
            lastWateredAt: nowMs - dayMs * 5,
            nextCheckAt: nowMs + dayMs * 3,
            createdAt: nowMs - dayMs * 28,
            updatedAt: nowMs
        )
    }

    private static func makePothosPlant(nowMs: Int64) -> PlantRecord {
        let dayMs: Int64 = 86_400_000
        let profile = BotanicalCareProfile(
            canopySize: .trailing,
            plantHeightCm: 85,
            potDiameterCm: 15,
            potMaterial: .plastic,
            hasDrainageHole: true,
            soilMix: "Light indoor potting mix",
            growthStage: .mature,
            lightExposure: .medium,
            microclimateNotes: "High shelf out of direct afternoon sun",
            waterVolumeMl: 220,
            baseCheckIntervalDays: 7
        )
        return PlantRecord(
            id: pothosId,
            userId: userId,
            roomId: livingRoomId,
            nickname: "Golden Pothos",
            speciesCommon: "Golden Pothos",
            speciesScientific: "Epipremnum aureum",
            careProfile: profile,
            healthStatus: .healthy,
            primaryPhotoId: "photo-pothos-1",
            lastWateredAt: nowMs - dayMs * 3,
            nextCheckAt: nowMs + dayMs * 4,
            createdAt: nowMs - dayMs * 24,
            updatedAt: nowMs
        )
    }

    private static func makeSucculentPlant(nowMs: Int64) -> PlantRecord {
        let dayMs: Int64 = 86_400_000
        let profile = BotanicalCareProfile(
            canopySize: .compact,
            plantHeightCm: 7,
            potDiameterCm: 9,
            potMaterial: .terracotta,
            hasDrainageHole: true,
            soilMix: "Gritty cactus and pumice mineral mix",
            growthStage: .mature,
            lightExposure: .brightDirect,
            microclimateNotes: "Breathable unglazed terracotta on warm south sill",
            waterVolumeMl: 45,
            baseCheckIntervalDays: 16
        )
        return PlantRecord(
            id: succulentId,
            userId: userId,
            roomId: bedroomId,
            nickname: "Pearl Echeveria",
            speciesCommon: "Pearl Echeveria",
            speciesScientific: "Echeveria elegans",
            careProfile: profile,
            healthStatus: .healthy,
            primaryPhotoId: "photo-succulent-1",
            lastWateredAt: nowMs - dayMs * 10,
            nextCheckAt: nowMs + dayMs * 6,
            createdAt: nowMs - dayMs * 20,
            updatedAt: nowMs
        )
    }

    private static func makeFicusCandidate(language: AppLanguage, unit: MeasurementUnit) -> OnboardingCandidate {
        let volume = unit.formatVolume(ml: 400, language: language)
        let summary = language == .pl
            ? "Sprawdź ziemię co 8 dni · Około \(volume)"
            : "Check soil every 8 days · About \(volume)"
        return OnboardingCandidate(
            commonName: language == .pl ? "Fikus lirolistny" : "Fiddle Leaf Fig",
            scientificName: "Ficus lyrata",
            confidence: 0.94,
            suggestedRoomName: language == .pl ? "Salon" : "Living Room",
            careSummary: summary,
            careProfile: BotanicalCareProfile(
                canopySize: .large,
                plantHeightCm: 105,
                potDiameterCm: 24,
                potMaterial: .ceramicGlazed,
                hasDrainageHole: true,
                soilMix: "Well-draining indoor foliage mix",
                growthStage: .mature,
                lightExposure: .brightIndirect,
                waterVolumeMl: 400,
                baseCheckIntervalDays: 8
            )
        )
    }

    private static func makeSucculentCandidate(language: AppLanguage, unit: MeasurementUnit) -> OnboardingCandidate {
        let volume = unit.formatVolume(ml: 45, language: language)
        let summary = language == .pl
            ? "Pozwól ziemi wyschnąć · Co 16 dni · Około \(volume)"
            : "Let soil dry completely · Every 16 days · About \(volume)"
        return OnboardingCandidate(
            commonName: language == .pl ? "Eszeweria perłowa" : "Pearl Echeveria",
            scientificName: "Echeveria elegans",
            confidence: 0.91,
            suggestedRoomName: language == .pl ? "Sypialnia" : "Bedroom",
            careSummary: summary,
            careProfile: BotanicalCareProfile(
                canopySize: .compact,
                plantHeightCm: 7,
                potDiameterCm: 9,
                potMaterial: .terracotta,
                hasDrainageHole: true,
                soilMix: "Gritty succulent mineral mix",
                growthStage: .mature,
                lightExposure: .brightDirect,
                waterVolumeMl: 45,
                baseCheckIntervalDays: 16
            )
        )
    }

    private static func makeMonsteraCandidate(language: AppLanguage, unit: MeasurementUnit) -> OnboardingCandidate {
        let volume = unit.formatVolume(ml: 500, language: language)
        let summary = language == .pl
            ? "Sprawdź ziemię co 8 dni · Około \(volume)"
            : "Check soil every 8 days · About \(volume)"
        return OnboardingCandidate(
            commonName: "Monstera",
            scientificName: "Monstera deliciosa",
            confidence: 0.89,
            suggestedRoomName: language == .pl ? "Salon" : "Living Room",
            careSummary: summary,
            careProfile: BotanicalCareProfile(
                canopySize: .large,
                plantHeightCm: 130,
                potDiameterCm: 28,
                potMaterial: .ceramicGlazed,
                hasDrainageHole: true,
                soilMix: "Chunky aroid mix",
                growthStage: .mature,
                lightExposure: .brightIndirect,
                waterVolumeMl: 500,
                baseCheckIntervalDays: 8
            )
        )
    }
}
