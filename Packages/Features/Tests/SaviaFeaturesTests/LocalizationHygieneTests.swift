import CoreDomain
import Foundation
import SaviaFeatures
import Testing

@Suite("Localization & Zero-Jargon Hygiene Tests")
struct LocalizationHygieneTests {
    /// Exact banned developer jargon regex matching `scripts/check-ui-jargon.sh` and `AGENTS.md`.
    private static let bannedJargonPattern: String = [
        #"(?<![a-z0-9_])(?:"#,
        #"gemini|hydrogen|flash-lite|gpt-(?:[a-z0-9._-]+)?|thinking:\s*\w+|crons?|zod|"#,
        #"alt-text|zero.replay|tool.receipts?|dossier|siblings?|clinical.memory|subagent|"#,
        #"web_search(?:[a-z0-9_]*)?|inspect_image|act_\d+|img_\d+|plt_\d+|"#,
        #"feature.flags?|storekit|exif|\d+\s*kb|auto-parsed|auto-applied|read-only"#,
        #")(?![a-z0-9_])"#
    ].joined()

    @Test("All EN & PL localized strings in SaviaFeatures contain zero engineering jargon")
    func zeroEngineeringJargonAcrossAllLocalizedStrings() throws {
        let regex = try NSRegularExpression(pattern: Self.bannedJargonPattern, options: [.caseInsensitive])

        var allStrings = SaviaStrings.allConsumerStrings
        for lang in AppLanguage.allCases {
            for status in PlantHealthStatus.allCases {
                allStrings.append(status.consumerLabel(in: lang))
            }
            for light in LightExposure.allCases {
                allStrings.append(light.consumerCaption(in: lang))
            }
            for unit in MeasurementUnit.allCases {
                allStrings.append(unit.displayName(in: lang))
            }
            for error in Self.allSaviaErrors {
                allStrings.append(error.consumerMessage(in: lang))
            }
        }

        var leaks: [String] = []
        for candidate in allStrings {
            let range = NSRange(candidate.startIndex..., in: candidate)
            if let match = regex.firstMatch(in: candidate, options: [], range: range),
               let swiftRange = Range(match.range, in: candidate) {
                leaks.append("Matched '\(candidate[swiftRange])' in \"\(candidate)\"")
            }
        }

        #expect(leaks.isEmpty, "Detected banned jargon leaks: \(leaks.joined(separator: "; "))")
    }

    @Test("Polish CLDR four-form plurals (one, few, many, other) format naturally")
    func polishCLDRFourFormPlurals() {
        let pl = SaviaStrings(.pl)
        let en = SaviaStrings(.en)

        // Plants: one / few / many
        #expect(pl.plantCount(1) == "1 roślina")
        #expect(pl.plantCount(2) == "2 rośliny")
        #expect(pl.plantCount(4) == "4 rośliny")
        #expect(pl.plantCount(5) == "5 roślin")
        #expect(pl.plantCount(12) == "12 roślin")
        #expect(pl.plantCount(22) == "22 rośliny")
        #expect(pl.plantCount(0) == "0 roślin")

        // Days: one / few / many / other (fractional)
        #expect(pl.dayCount(1) == "1 dzień")
        #expect(pl.dayCount(2) == "2 dni")
        #expect(pl.dayCount(5) == "5 dni")
        #expect(pl.fractionalDayCount(1.5) == "1,5 dnia")

        // Reminders: one / few / many
        #expect(pl.reminderCount(1) == "1 przypomnienie")
        #expect(pl.reminderCount(3) == "3 przypomnienia")
        #expect(pl.reminderCount(5) == "5 przypomnień")

        // Today headline plurals
        #expect(pl.todayDueHeadline(1) == "1 roślina czeka dziś na spojrzenie")
        #expect(pl.todayDueHeadline(2) == "2 rośliny czekają dziś na spojrzenie")
        #expect(pl.todayDueHeadline(5) == "5 roślin czeka dziś na spojrzenie")
        #expect(en.todayDueHeadline(1) == "1 plant could use a look today")
        #expect(en.todayDueHeadline(2) == "2 plants could use a look today")
    }

    private static let allSaviaErrors: [SaviaError] = [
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
}
