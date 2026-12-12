import CoreDomain
import Foundation
import Testing

@Suite("CoreDomain Tests")
struct CoreDomainTests {
    @Test("Metric and Imperial formatters produce deterministic consumer strings")
    func measurementUnitFormatting() {
        #expect(MeasurementUnit.metric.formatVolume(ml: 500, language: .en) == "500 ml")
        #expect(MeasurementUnit.imperial.formatVolume(ml: 500, language: .en) == "17 fl oz")
        #expect(MeasurementUnit.imperial.formatVolume(ml: 45, language: .en) == "1.5 fl oz")
        #expect(MeasurementUnit.imperial.formatVolume(ml: 45, language: .pl) == "1,5 fl oz")

        #expect(MeasurementUnit.metric.formatDepth(cm: 3, language: .en) == "3 cm")
        #expect(MeasurementUnit.imperial.formatDepth(cm: 3, language: .en) == "1.2 in")
        #expect(MeasurementUnit.imperial.formatDepth(cm: 3, language: .pl) == "1,2 in")

        #expect(MeasurementUnit.metric.formatHeight(cm: 120, language: .en) == "120 cm")
        #expect(MeasurementUnit.imperial.formatHeight(cm: 120, language: .en) == "47 in")
        #expect(MeasurementUnit.imperial.formatPotDiameter(cm: 28, language: .en) == "11 in")
    }

    @Test("Scalable AppLanguage search matches native, localized, and ISO tokens")
    func scalableLanguageSearch() {
        #expect(AppLanguage.search("").count == AppLanguage.supportedCatalog.count)
        #expect(AppLanguage.search("pol") == [.pl])
        #expect(AppLanguage.search("Polski") == [.pl])
        #expect(AppLanguage.search("Polish") == [.pl])
        #expect(AppLanguage.search("Angielski", viewerLanguage: .pl) == [.en])
        #expect(AppLanguage.search("en") == [.en])
        #expect(AppLanguage.search("klingon").isEmpty)
        #expect(AppLanguage.resolve(fromIdentifier: "pl-PL") == .pl)
        #expect(AppLanguage.resolve(fromIdentifier: "en-US") == .en)
        #expect(AppLanguage.resolve(fromIdentifier: "fr-FR") == .en)
    }

    @Test("BotanicalCareProfile encodes exact canonical snake_case contract")
    func botanicalCareProfileCoding() throws {
        let recovery = ActiveRecoveryPlan(
            issue: "Too much moisture",
            steps: ["Let top 5 cm dry", "Empty saucer"],
            nextReviewAtUTC: "2026-12-19T08:30:00Z",
            photoCheckReason: "Check lower leaves"
        )
        let profile = BotanicalCareProfile(
            canopySize: .large,
            plantHeightCm: 135,
            potDiameterCm: 28,
            potMaterial: .ceramicGlazed,
            hasDrainageHole: true,
            soilMix: "Chunky aroid bark mix",
            growthStage: .recovering,
            lightExposure: .brightIndirect,
            microclimateNotes: "Near radiator in winter",
            waterVolumeMl: 500,
            baseCheckIntervalDays: 8,
            activeRecoveryPlan: recovery
        )

        let json = profile.toJSONString()
        #expect(json.contains("\"canopy_size\":\"large\""))
        #expect(json.contains("\"plant_height_cm\":135"))
        #expect(json.contains("\"pot_diameter_cm\":28"))
        #expect(json.contains("\"pot_material\":\"ceramic_glazed\""))
        #expect(json.contains("\"has_drainage_hole\":true"))
        #expect(json.contains("\"soil_mix\":\"Chunky aroid bark mix\""))
        #expect(json.contains("\"growth_stage\":\"recovering\""))
        #expect(json.contains("\"light_exposure\":\"bright_indirect\""))
        #expect(json.contains("\"water_volume_ml\":500"))
        #expect(json.contains("\"base_check_interval_days\":8"))
        #expect(json.contains("\"active_recovery_plan\""))

        let decoded = try #require(BotanicalCareProfile.fromJSONString(json))
        #expect(decoded == profile)
    }

    @Test("FeatureFlagSet localDefaults keeps paywall off and core AI enabled")
    func featureFlagDefaults() throws {
        let defaults = FeatureFlagSet.localDefaults
        #expect(defaults.aiAgentEnabled == true)
        #expect(defaults.aiPhotoOnboardingEnabled == true)
        #expect(defaults.aiProactiveCronsEnabled == true)
        #expect(defaults.aiExpertSubagentEnabled == true)
        #expect(defaults.aiWebSearchEnabled == true)
        #expect(defaults.aiPaywallEnabled == false)
        #expect(defaults.aiProvider == .gemini)

        let encoded = try JSONEncoder().encode(defaults)
        let decoded = try JSONDecoder().decode(FeatureFlagSet.self, from: encoded)
        #expect(decoded == defaults)
    }

    @Test("All SaviaError consumer messages are warm and free of developer jargon")
    func consumerErrorsZeroJargon() {
        let bannedTerms = [
            "gemini", "hydrogen", "cron", "zod", "alt-text", "dossier",
            "storekit", "exif", "kv", "subagent", "tool receipt", "clinical memory"
        ]
        let allErrors: [SaviaError] = [
            .offline,
            .unauthorized,
            .rateLimited(retryAfterSeconds: 30),
            .requestInFlight,
            .photoUnreadable,
            .photoTooLarge,
            .serverUnavailable,
            .invalidRequest(reason: "test"),
            .decodingFailed,
            .persistenceFailure(reason: "test"),
            .notFound,
            .accountDeletionRequiresFreshSignIn,
            .notificationPermissionDenied,
            .purchaseCancelled,
            .purchaseFailed(reason: "test")
        ]

        for error in allErrors {
            for language in AppLanguage.allCases {
                let message = error.consumerMessage(in: language).lowercased()
                #expect(!message.isEmpty)
                for banned in bannedTerms {
                    #expect(!message.contains(banned), "Found banned term '\(banned)' in: \(message)")
                }
            }
        }
    }

    @Test("PlantRecord.canQuickWater protects recovering, watched, urgent, and paused plants")
    func pausedAndRecoveringPlantWaterSafety() {
        let now: Int64 = 1_765_483_200_000
        #expect(PlantHealthStatus.actionNeeded.consumerLabel(in: .en) == "Needs attention")
        #expect(PlantHealthStatus.actionNeeded.consumerLabel(in: .pl) == "Wymaga uwagi")

        let healthyMonstera = PlantRecord(
            id: "p1",
            userId: "u1",
            nickname: "Monstera",
            careProfile: BotanicalCareProfile(waterVolumeMl: 500, baseCheckIntervalDays: 8),
            healthStatus: .actionNeeded,
            createdAt: now,
            updatedAt: now
        )
        #expect(healthyMonstera.canQuickWater == true)

        let pausedPlant = PlantRecord(
            id: "p2",
            userId: "u1",
            nickname: "Ficus",
            careProfile: BotanicalCareProfile(waterVolumeMl: nil, baseCheckIntervalDays: 10),
            healthStatus: .actionNeeded,
            createdAt: now,
            updatedAt: now
        )
        #expect(pausedPlant.canQuickWater == false)

        let recoveringPlant = PlantRecord(
            id: "p3",
            userId: "u1",
            nickname: "Ficus",
            careProfile: BotanicalCareProfile(
                waterVolumeMl: 300,
                baseCheckIntervalDays: 10,
                activeRecoveryPlan: ActiveRecoveryPlan(
                    issue: "Overwatered",
                    steps: ["Pause water"],
                    nextReviewAtUTC: "2026-12-19T08:30:00Z"
                )
            ),
            healthStatus: .healthy,
            createdAt: now,
            updatedAt: now
        )
        #expect(recoveringPlant.canQuickWater == false)

        let watchedPlant = PlantRecord(
            id: "p4",
            userId: "u1",
            nickname: "Calathea",
            careProfile: BotanicalCareProfile(waterVolumeMl: 180, baseCheckIntervalDays: 5),
            healthStatus: .watch,
            createdAt: now,
            updatedAt: now
        )
        #expect(watchedPlant.canQuickWater == false)
    }

    @Test("PlantRecord.canQuickWater(nowMs:) blocks same-day re-watering and active pause windows")
    func sameDayWateringAndPauseWindowSafety() {
        let now: Int64 = 1_765_483_200_000
        let wateredTwoHoursAgo = PlantRecord(
            id: "p5",
            userId: "u1",
            nickname: "Monstera",
            careProfile: BotanicalCareProfile(waterVolumeMl: 490, baseCheckIntervalDays: 9),
            healthStatus: .healthy,
            lastWateredAt: now - 2 * 3_600_000,
            createdAt: now - 86_400_000 * 30,
            updatedAt: now
        )
        #expect(wateredTwoHoursAgo.canQuickWater(nowMs: now) == false)

        let wateredNineDaysAgo = PlantRecord(
            id: "p6",
            userId: "u1",
            nickname: "Monstera",
            careProfile: BotanicalCareProfile(waterVolumeMl: 490, baseCheckIntervalDays: 9),
            healthStatus: .actionNeeded,
            lastWateredAt: now - 9 * 86_400_000,
            createdAt: now - 86_400_000 * 30,
            updatedAt: now
        )
        #expect(wateredNineDaysAgo.canQuickWater(nowMs: now) == true)

        let pausedUntilTomorrow = PlantRecord(
            id: "p7",
            userId: "u1",
            nickname: "Monstera",
            careProfile: BotanicalCareProfile(waterVolumeMl: 490, baseCheckIntervalDays: 9),
            healthStatus: .healthy,
            pausedUntil: now + 86_400_000,
            createdAt: now - 86_400_000 * 30,
            updatedAt: now
        )
        #expect(pausedUntilTomorrow.canQuickWater(nowMs: now) == false)
    }
}
