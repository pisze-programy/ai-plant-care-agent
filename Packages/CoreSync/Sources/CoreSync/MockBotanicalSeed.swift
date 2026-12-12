import CoreDomain
import Foundation

/// Deterministic botanical seed data powering standalone Simulator previews and local mock runs.
/// Differentiates genuinely distinct species across EN/PL and Metric/Imperial units.
public enum MockBotanicalSeed {
    public enum SamplePreset: String, CaseIterable, Sendable {
        case monstera
        case ficus
        case echeveria
        case calathea
        case pothos
    }

    public static let userId = "user-savia-local"
    public static let livingRoomId = "room-living"
    public static let bedroomId = "room-bedroom"

    public static let monsteraId = "plant-monstera"
    public static let ficusId = "plant-ficus"
    public static let pothosId = "plant-pothos"
    public static let succulentId = "plant-succulent"

    public static func makeDefaultUser(
        nowMs: Int64,
        language: AppLanguage = .en,
        unit: MeasurementUnit = .metric
    ) -> UserRecord {
        UserRecord(
            id: userId,
            appleSub: "apple.local.preview",
            emailHash: nil,
            preferredLanguage: language,
            measurementUnit: unit,
            aiDailyQuota: -1,
            reminderTime: "08:30",
            quietHoursStart: "22:00",
            quietHoursEnd: "08:00",
            timezone: TimeZone.current.identifier,
            createdAt: nowMs - 86_400_000 * 30,
            updatedAt: nowMs
        )
    }

    public static func makeDefaultRooms(
        nowMs: Int64,
        language: AppLanguage = .en
    ) -> [RoomRecord] {
        let livingName = language == .pl ? "Salon" : "Living Room"
        let livingLight = language == .pl
            ? "Jasne rozproszone światło przy wschodnim oknie"
            : "Bright indirect light near east window"
        let livingNotes = language == .pl
            ? #"{"light":"Wschodnie okno, łagodne poranne słońce","heating":"Grzejnik przyspiesza przesychanie zimą"}"#
            : #"{"light":"East window, gentle morning sun","heating":"Radiator warms air in winter"}"#

        let bedroomName = language == .pl ? "Sypialnia" : "Bedroom"
        let bedroomLight = language == .pl
            ? "Słoneczny południowy parapet"
            : "Sunny south windowsill"
        let bedroomNotes = language == .pl
            ? #"{"light":"Bezpośrednie popołudniowe słońce na parapecie"}"#
            : #"{"light":"Direct afternoon sun on sill"}"#

        return [
            RoomRecord(
                id: livingRoomId,
                userId: userId,
                name: livingName,
                lightNotes: livingLight,
                placementPhotoId: "photo-room-living",
                agentNotesJson: livingNotes,
                createdAt: nowMs - 86_400_000 * 30,
                updatedAt: nowMs
            ),
            RoomRecord(
                id: bedroomId,
                userId: userId,
                name: bedroomName,
                lightNotes: bedroomLight,
                placementPhotoId: "photo-room-bedroom",
                agentNotesJson: bedroomNotes,
                createdAt: nowMs - 86_400_000 * 25,
                updatedAt: nowMs
            )
        ]
    }

    public static func makeDefaultPlants(
        nowMs: Int64,
        language: AppLanguage = .en,
        unit: MeasurementUnit = .metric
    ) -> [PlantRecord] {
        [
            makeMonsteraPlant(nowMs: nowMs, language: language, unit: unit),
            makeFicusPlant(nowMs: nowMs, language: language, unit: unit),
            makePothosPlant(nowMs: nowMs, language: language),
            makeSucculentPlant(nowMs: nowMs, language: language)
        ]
    }

    public static func makeDefaultCareActions(
        nowMs: Int64,
        language: AppLanguage = .en,
        unit: MeasurementUnit = .metric
    ) -> [CareActionRecord] {
        let dayMs: Int64 = 86_400_000
        let monsteraVol = unit.formatVolume(ml: 490, language: language)
        let succulentVol = unit.formatVolume(ml: 45, language: language)
        return [
            CareActionRecord(
                id: "care-seed-1",
                userId: userId,
                plantId: monsteraId,
                roomId: livingRoomId,
                actionType: .water,
                amountMl: 490,
                summary1Line: language == .pl ? "Podlano \(monsteraVol)" : "Watered \(monsteraVol)",
                source: .chatChip,
                performedAt: nowMs - dayMs * 9,
                updatedAt: nowMs - dayMs * 9
            ),
            CareActionRecord(
                id: "care-seed-2",
                userId: userId,
                plantId: ficusId,
                roomId: livingRoomId,
                actionType: .soilCheck,
                amountMl: nil,
                summary1Line: language == .pl
                    ? "Sprawdzono ziemię · Wciąż wilgotna głębiej"
                    : "Checked soil · Still damp deeper down",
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
                summary1Line: language == .pl ? "Podlano \(succulentVol)" : "Watered \(succulentVol)",
                source: .chatChip,
                performedAt: nowMs - dayMs * 10,
                updatedAt: nowMs - dayMs * 10
            )
        ]
    }

    public static func makeDefaultProactiveJobs(
        nowMs: Int64,
        language: AppLanguage = .en
    ) -> [ProactiveJobRecord] {
        let dayMs: Int64 = 86_400_000
        return [
            ProactiveJobRecord(
                id: "job-seed-monstera",
                userId: userId,
                roomId: livingRoomId,
                plantId: monsteraId,
                jobType: .waterCheck,
                dueAt: nowMs,
                promptGoal: language == .pl
                    ? "Poranne sprawdzenie ziemi dla Monstery"
                    : "Morning soil check for Monstera",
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
                promptGoal: language == .pl
                    ? "Kontrolne spojrzenie na liście Fikusa podczas regeneracji"
                    : "Follow-up leaf check on Fiddle Leaf Fig recovery",
                status: .pending,
                createdAt: nowMs - dayMs * 2,
                updatedAt: nowMs
            )
        ]
    }

    /// Deterministic onboarding candidates matched to an identified species preset.
    public static func onboardingCandidates(
        for preset: SamplePreset,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> [OnboardingCandidate] {
        switch preset {
        case .echeveria:
            return [makeEcheveriaCandidate(language: language, unit: unit)]
        case .monstera:
            return [makeMonsteraCandidate(language: language, unit: unit)]
        case .ficus:
            return [makeFicusCandidate(language: language, unit: unit)]
        case .calathea:
            return [makeCalatheaCandidate(language: language, unit: unit)]
        case .pothos:
            return [makePothosCandidate(language: language, unit: unit)]
        }
    }

    /// Backwards-compatible overload mapping an index deterministically without random drift.
    public static func onboardingCandidates(
        language: AppLanguage,
        unit: MeasurementUnit,
        sequenceIndex: Int
    ) -> [OnboardingCandidate] {
        let all: [SamplePreset] = [.ficus, .echeveria, .monstera, .calathea, .pothos]
        let preset = all[abs(sequenceIndex) % all.count]
        return onboardingCandidates(for: preset, language: language, unit: unit)
    }

    static func formatDistance(meters: Double, unit: MeasurementUnit, language: AppLanguage) -> String {
        switch unit {
        case .metric:
            let whole = abs(meters.rounded() - meters) < 0.05
            if whole {
                return "\(Int(meters.rounded())) m"
            }
            let text = String(format: "%.1f", meters)
            return language == .pl ? "\(text.replacingOccurrences(of: ".", with: ",")) m" : "\(text) m"
        case .imperial:
            let feet = max(1, Int((meters * 3.28084).rounded()))
            return "\(feet) ft"
        }
    }
}

private extension MockBotanicalSeed {
    static func makeMonsteraPlant(
        nowMs: Int64,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> PlantRecord {
        let dayMs: Int64 = 86_400_000
        let dist2m = formatDistance(meters: 2.0, unit: unit, language: language)
        let profile = BotanicalCareProfile(
            canopySize: .large,
            plantHeightCm: 95,
            potDiameterCm: 22,
            potMaterial: .ceramicGlazed,
            hasDrainageHole: true,
            soilMix: language == .pl ? "Przepuszczalne podłoże do aroidów z korą" : "Chunky aroid bark and perlite mix",
            growthStage: .mature,
            lightExposure: .brightIndirect,
            microclimateNotes: language == .pl
                ? "\(dist2m) od wschodniego okna; zimą ziemia przesycha nieco szybciej przy grzejniku"
                : "\(dist2m) from east window; dries slightly faster near winter radiator",
            waterVolumeMl: 490,
            baseCheckIntervalDays: 9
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
            lastWateredAt: nowMs - dayMs * 9,
            nextCheckAt: nowMs,
            createdAt: nowMs - dayMs * 30,
            updatedAt: nowMs
        )
    }

    static func makeFicusPlant(
        nowMs: Int64,
        language: AppLanguage,
        unit: MeasurementUnit
    ) -> PlantRecord {
        let dayMs: Int64 = 86_400_000
        let depth5 = unit.formatDepth(cm: 5.0, language: language)
        let clearGlass = unit == .imperial ? "12 in" : "30 cm"
        let name = language == .pl ? "Fikus lirolistny" : "Fiddle Leaf Fig"

        let steps = language == .pl
            ? [
                "Pozwól górnym \(depth5) ziemi całkowicie przeschnąć przed kolejnym podlaniem",
                "Wylej nadmiar wody z podstawki i osłonki",
                "Przenieś doniczkę w jaśniejsze, rozproszone światło, "
                    + "zachowując co najmniej \(clearGlass) odstępu od zimnej szyby i przeciągów"
            ]
            : [
                "Let the top \(depth5) of soil dry fully before watering again",
                "Empty any standing water from the saucer right away",
                "Move into brighter indirect light, "
                    + "staying at least \(clearGlass) clear of cold winter glass and drafts"
            ]

        let profile = BotanicalCareProfile(
            canopySize: .large,
            plantHeightCm: 112,
            potDiameterCm: 24,
            potMaterial: .cachepot,
            hasDrainageHole: true,
            soilMix: language == .pl ? "Napowietrzone podłoże do roślin zielonych" : "Aerated indoor foliage mix",
            growthStage: .recovering,
            lightExposure: .brightIndirect,
            microclimateNotes: language == .pl
                ? "Wrażliwy na zimne przeciągi i zastój wody w podstawce"
                : "Sensitive to cold drafts and standing water in saucer",
            waterVolumeMl: nil,
            baseCheckIntervalDays: 10,
            activeRecoveryPlan: ActiveRecoveryPlan(
                issue: language == .pl
                    ? "Zbyt wilgotna ziemia i słabsze zimowe światło"
                    : "Too much moisture and lower winter light",
                steps: steps,
                nextReviewAtUTC: "2026-12-19T08:30:00Z",
                photoCheckReason: language == .pl
                    ? "Sprawdź dolne liście pod kątem nowych brązowych plam"
                    : "Check lower leaves for any new brown spots"
            )
        )
        return PlantRecord(
            id: ficusId,
            userId: userId,
            roomId: livingRoomId,
            nickname: name,
            speciesCommon: name,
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

    static func makePothosPlant(nowMs: Int64, language: AppLanguage) -> PlantRecord {
        let dayMs: Int64 = 86_400_000
        let name = language == .pl ? "Epipremnum złociste" : "Golden Pothos"
        let profile = BotanicalCareProfile(
            canopySize: .trailing,
            plantHeightCm: 85,
            potDiameterCm: 15,
            potMaterial: .plastic,
            hasDrainageHole: true,
            soilMix: language == .pl ? "Lekka ziemia do roślin doniczkowych" : "Light indoor potting mix",
            growthStage: .mature,
            lightExposure: .medium,
            microclimateNotes: language == .pl
                ? "Wysoka półka z dala od ostrego popołudniowego słońca"
                : "High shelf out of direct afternoon sun",
            waterVolumeMl: 220,
            baseCheckIntervalDays: 7
        )
        return PlantRecord(
            id: pothosId,
            userId: userId,
            roomId: livingRoomId,
            nickname: name,
            speciesCommon: name,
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

    static func makeSucculentPlant(nowMs: Int64, language: AppLanguage) -> PlantRecord {
        let dayMs: Int64 = 86_400_000
        let name = language == .pl ? "Eszeweria perłowa" : "Pearl Echeveria"
        let profile = BotanicalCareProfile(
            canopySize: .compact,
            plantHeightCm: 7,
            potDiameterCm: 9,
            potMaterial: .terracotta,
            hasDrainageHole: true,
            soilMix: language == .pl ? "Żwirowe podłoże mineralne do sukulentów" : "Gritty cactus and pumice mineral mix",
            growthStage: .mature,
            lightExposure: .brightDirect,
            microclimateNotes: language == .pl
                ? "Oddychająca terakota na ciepłym południowym parapecie"
                : "Breathable unglazed terracotta on warm south sill",
            waterVolumeMl: 45,
            baseCheckIntervalDays: 16
        )
        return PlantRecord(
            id: succulentId,
            userId: userId,
            roomId: bedroomId,
            nickname: name,
            speciesCommon: name,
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

    static func makeEcheveriaCandidate(language: AppLanguage, unit: MeasurementUnit) -> OnboardingCandidate {
        let volume = unit.formatVolume(ml: 50, language: language)
        let summary = language == .pl
            ? "Pozwól podłożu całkowicie wyschnąć · Co 19 dni · Około \(volume)"
            : "Let soil dry completely · Every 19 days · About \(volume)"
        return OnboardingCandidate(
            commonName: language == .pl ? "Eszeweria perłowa" : "Pearl Echeveria",
            scientificName: "Echeveria elegans",
            confidence: 0.93,
            suggestedRoomName: language == .pl ? "Sypialnia" : "Bedroom",
            careSummary: summary,
            careProfile: BotanicalCareProfile(
                canopySize: .compact,
                plantHeightCm: 7,
                potDiameterCm: 9,
                potMaterial: .terracotta,
                hasDrainageHole: true,
                soilMix: language == .pl ? "Podłoże mineralne do sukulentów" : "Gritty succulent mineral mix",
                growthStage: .mature,
                lightExposure: .brightDirect,
                waterVolumeMl: 50,
                baseCheckIntervalDays: 19
            )
        )
    }

    static func makeMonsteraCandidate(language: AppLanguage, unit: MeasurementUnit) -> OnboardingCandidate {
        let volume = unit.formatVolume(ml: 490, language: language)
        let summary = language == .pl
            ? "Sprawdź ziemię co 9 dni · Około \(volume)"
            : "Check soil every 9 days · About \(volume)"
        return OnboardingCandidate(
            commonName: "Monstera",
            scientificName: "Monstera deliciosa",
            confidence: 0.94,
            suggestedRoomName: language == .pl ? "Salon" : "Living Room",
            careSummary: summary,
            careProfile: BotanicalCareProfile(
                canopySize: .large,
                plantHeightCm: 95,
                potDiameterCm: 22,
                potMaterial: .ceramicGlazed,
                hasDrainageHole: true,
                soilMix: language == .pl ? "Podłoże do aroidów z korą" : "Chunky aroid mix",
                growthStage: .mature,
                lightExposure: .brightIndirect,
                microclimateNotes: language == .pl
                    ? "Zimą grzejnik przyspiesza przesychanie podłoża"
                    : "Winter radiator warmth dries soil slightly faster",
                waterVolumeMl: 490,
                baseCheckIntervalDays: 9
            )
        )
    }

    static func makeFicusCandidate(language: AppLanguage, unit: MeasurementUnit) -> OnboardingCandidate {
        let volume = unit.formatVolume(ml: 380, language: language)
        let summary = language == .pl
            ? "Sprawdź ziemię co 9 dni · Około \(volume)"
            : "Check soil every 9 days · About \(volume)"
        return OnboardingCandidate(
            commonName: language == .pl ? "Fikus lirolistny" : "Fiddle Leaf Fig",
            scientificName: "Ficus lyrata",
            confidence: 0.94,
            suggestedRoomName: language == .pl ? "Salon" : "Living Room",
            careSummary: summary,
            careProfile: BotanicalCareProfile(
                canopySize: .large,
                plantHeightCm: 108,
                potDiameterCm: 24,
                potMaterial: .ceramicGlazed,
                hasDrainageHole: true,
                soilMix: language == .pl ? "Przepuszczalne podłoże do roślin zielonych" : "Well-draining indoor foliage mix",
                growthStage: .mature,
                lightExposure: .brightIndirect,
                waterVolumeMl: 380,
                baseCheckIntervalDays: 9
            )
        )
    }

    static func makeCalatheaCandidate(language: AppLanguage, unit: MeasurementUnit) -> OnboardingCandidate {
        let volume = unit.formatVolume(ml: 180, language: language)
        let summary = language == .pl
            ? "Lekko wilgotne podłoże · Co 5 dni · Około \(volume)"
            : "Keep soil lightly moist · Every 5 days · About \(volume)"
        return OnboardingCandidate(
            commonName: language == .pl ? "Kalatea" : "Calathea",
            scientificName: "Goeppertia orbifolia",
            confidence: 0.92,
            suggestedRoomName: language == .pl ? "Salon" : "Living Room",
            careSummary: summary,
            careProfile: BotanicalCareProfile(
                canopySize: .medium,
                plantHeightCm: 42,
                potDiameterCm: 16,
                potMaterial: .plastic,
                hasDrainageHole: true,
                soilMix: language == .pl ? "Lekkie podłoże utrzymujące wilgoć" : "Moisture-retentive airy foliage mix",
                growthStage: .mature,
                lightExposure: .medium,
                microclimateNotes: language == .pl
                    ? "Lubi wyższą wilgotność z dala od suchego grzejnika"
                    : "Prefers steady humidity away from dry radiators",
                waterVolumeMl: 180,
                baseCheckIntervalDays: 5
            )
        )
    }

    static func makePothosCandidate(language: AppLanguage, unit: MeasurementUnit) -> OnboardingCandidate {
        let volume = unit.formatVolume(ml: 220, language: language)
        let summary = language == .pl
            ? "Sprawdź ziemię co 7 dni · Około \(volume)"
            : "Check soil every 7 days · About \(volume)"
        return OnboardingCandidate(
            commonName: language == .pl ? "Epipremnum złociste" : "Golden Pothos",
            scientificName: "Epipremnum aureum",
            confidence: 0.92,
            suggestedRoomName: language == .pl ? "Salon" : "Living Room",
            careSummary: summary,
            careProfile: BotanicalCareProfile(
                canopySize: .trailing,
                plantHeightCm: 85,
                potDiameterCm: 15,
                potMaterial: .plastic,
                hasDrainageHole: true,
                soilMix: language == .pl ? "Lekka ziemia do roślin doniczkowych" : "Light indoor potting mix",
                growthStage: .mature,
                lightExposure: .medium,
                waterVolumeMl: 220,
                baseCheckIntervalDays: 7
            )
        )
    }
}
