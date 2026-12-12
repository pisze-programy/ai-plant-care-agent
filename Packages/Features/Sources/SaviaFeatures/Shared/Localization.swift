import CoreDomain
import Foundation

/// Polish CLDR cardinal plural categories (`one`, `few`, `many`, `other`).
public enum PolishPluralCategory: Equatable, Hashable, Sendable {
    case one
    case few
    case many
    case other

    /// Resolves the exact CLDR plural category for an integer count in Polish.
    public static func category(forInteger count: Int) -> PolishPluralCategory {
        let absCount = abs(count)
        if absCount == 1 {
            return .one
        }
        let mod10 = absCount % 10
        let mod100 = absCount % 100
        if (2 ... 4).contains(mod10) && !(12 ... 14).contains(mod100) {
            return .few
        }
        return .many
    }

    /// Resolves the exact CLDR plural category for a fractional decimal value in Polish (`other`).
    public static func category(forDecimal value: Double) -> PolishPluralCategory {
        if abs(value.rounded() - value) < 0.0001 {
            return category(forInteger: Int(value.rounded()))
        }
        return .other
    }
}

/// Instant runtime EN/PL consumer copy engine backed directly by `Localizable.xcstrings` in `Bundle.module`.
/// Driven by `@Shared(.appStorage("app_language"))` so switching languages updates every screen immediately.
/// Strictly zero developer or backend jargon across all strings.
public struct SaviaStrings: Equatable, Sendable {
    public let language: AppLanguage

    public init(_ language: AppLanguage) {
        self.language = language
    }

    private var localizedBundle: Bundle {
        if let path = Bundle.module.path(forResource: language.rawValue, ofType: "lproj"),
           let subBundle = Bundle(path: path) {
            return subBundle
        }
        return .module
    }

    /// Resolves a localization key or interpolated plural key directly from compiled `Localizable.xcstrings`.
    public func localized(_ key: String.LocalizationValue) -> String {
        String(
            localized: key,
            table: "Localizable",
            bundle: localizedBundle,
            locale: language.locale
        )
    }

    /// Dynamic sentence fallback for runtime grammatical compositions not static in `.xcstrings`.
    public func text(en: String, pl: String) -> String {
        language == .pl ? pl : en
    }

    // MARK: - Polish & English CLDR Plural Formatters (String Catalog Backed)

    public func plantCount(_ count: Int) -> String {
        localized("plant_count \(count)")
    }

    public func dayCount(_ count: Int) -> String {
        localized("day_count \(count)")
    }

    public func fractionalDayCount(_ value: Double) -> String {
        let formatted = formatDecimal(value)
        switch language {
        case .en:
            return abs(value - 1.0) < 0.001 ? "1 day" : "\(formatted) days"
        case .pl:
            switch PolishPluralCategory.category(forDecimal: value) {
            case .one: return "1 dzień"
            case .few, .many: return "\(formatted) dni"
            case .other: return "\(formatted) dnia"
            }
        }
    }

    public func reminderCount(_ count: Int) -> String {
        localized("reminder_count \(count)")
    }

    public func todayWaterHeadline(_ count: Int) -> String {
        localized("today_water_headline \(count)")
    }

    public func todayDueHeadline(_ count: Int) -> String {
        localized("today_due_headline \(count)")
    }

    public func allPlantsHappyLine(_ count: Int) -> String {
        localized("all_plants_happy \(max(1, count))")
    }

    public func daysSinceWateringLine(_ days: Int?) -> String {
        guard let days else {
            return localized("ready_soil_check_label")
        }
        if days <= 0 {
            return localized("watered_today_label")
        }
        return localized("days_since_watering \(days)")
    }

    public func wateredDaysAgo(_ days: Int) -> String {
        if days <= 0 {
            return localized("watered_today_label")
        }
        return localized("watered_days_ago \(days)")
    }

    public func shownAboveSummary(names: [String]) -> String {
        switch names.count {
        case 0:
            return localized("all_in_today_above_label")
        case 1:
            return localized("shown_above_one \(names[0])")
        case 2:
            return localized("shown_above_two \(names[0]) \(names[1])")
        default:
            return localized("shown_above_many \(names[0]) \(names[1])")
        }
    }

    public func timeAwareGreeting(at date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        if (5 ..< 12).contains(hour) {
            return localized("greeting_morning")
        }
        if (12 ..< 18).contains(hour) {
            return localized("greeting_afternoon")
        }
        return localized("greeting_evening")
    }

    public func savedBatchProgress(_ count: Int) -> String {
        localized("saved_batch_progress \(count)")
    }

    public func saveToRoom(_ roomName: String) -> String {
        let localizedRoom = localizedRoomName(roomName)
        switch language {
        case .en:
            return localized("save_to_room \(localizedRoom)")
        case .pl:
            return "Zapisz \(polishInRoomPhrase(localizedRoom))"
        }
    }

    public func polishInRoomPhrase(_ roomName: String) -> String {
        let normalized = roomName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "salon", "living room": return "w Salonie"
        case "sypialnia", "bedroom": return "w Sypialni"
        case "kuchnia", "kitchen": return "w Kuchni"
        case "gabinet", "study", "office": return "w Gabinecie"
        case "łazienka", "bathroom": return "w Łazience"
        default: return "w pomieszczeniu \(roomName)"
        }
    }

    public func polishPlantGenitive(_ rawName: String) -> String {
        let lower = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "monstera" { return "Monstery" }
        if lower == "fikus lirolistny" || lower == "fikus" { return "Fikusa lirolistnego" }
        if lower == "epipremnum złociste" { return "Epipremnum złocistego" }
        if lower == "eszeweria perłowa" { return "Eszewerii perłowej" }
        if lower == "kalatea" { return "Kalatei" }
        return rawName
    }

    public func waterAboutVolume(_ formattedVolume: String) -> String {
        localized("water_about_volume \(formattedVolume)")
    }

    public func wateredVolume(_ formattedVolume: String) -> String {
        localized("watered_volume \(formattedVolume)")
    }

    public func wateredAboutVolume(_ formattedVolume: String) -> String {
        localized("watered_about_volume \(formattedVolume)")
    }

    public func askAboutPlant(_ plantName: String) -> String {
        localized("ask_about_plant \(plantName)")
    }

    public func plantDetailSoilCheckPrompt(_ plantName: String) -> String {
        let genitive = polishPlantGenitive(plantName)
        return text(
            en: "Let us check the soil moisture on my \(plantName).",
            pl: "Sprawdźmy wilgotność ziemi u \(genitive)."
        )
    }

    public func restingStatusSentence(depthText: String) -> String {
        localized("resting_status_sentence \(depthText)")
    }

    public func readyToWaterStatusSentence(volumeText: String) -> String {
        localized("ready_to_water_status_sentence \(volumeText)")
    }

    public func healthyStatusSentence(nextCheckDays: Int) -> String {
        localized("healthy_status_sentence \(dayCount(nextCheckDays))")
    }

    public func rhythmRangeLabel(min: Int, max: Int) -> String {
        if min == max {
            return dayCount(min)
        }
        return text(en: "\(min)–\(max) days", pl: "\(min)–\(max) dni")
    }

    public func rhythmBarDayLabel(_ days: Int) -> String {
        text(en: "\(days)d", pl: "\(days) d")
    }

    public func rhythmLearnedFootnote(count: Int) -> String {
        localized("rhythm_learned_footnote \(count)")
    }

    public func chatContextMemoryLine(waterings: Int, photos: Int) -> String {
        switch language {
        case .en:
            let wWord = waterings == 1 ? "1 watering" : "\(waterings) waterings"
            let pWord = photos == 1 ? "1 photo" : "\(photos) photos"
            return "Savia remembers \(wWord) and \(pWord) of this plant."
        case .pl:
            let wWord = waterings == 1 ? "1 podlewanie" : "\(waterings) podlewań"
            let pWord = photos == 1 ? "1 zdjęcie" : "\(photos) zdjęcia"
            return "Savia pamięta \(wWord) i \(pWord) tej rośliny."
        }
    }

    public func potAndSoilMemory(
        potMaterial: PotMaterial,
        potDiameterCm: Int?,
        soilMix: String,
        unit: MeasurementUnit
    ) -> String {
        let materialLabel: String = {
            switch (potMaterial, language) {
            case (.terracotta, .en): return "terracotta pot"
            case (.terracotta, .pl): return "doniczka z terakoty"
            case (.ceramicGlazed, .en): return "ceramic pot"
            case (.ceramicGlazed, .pl): return "doniczka ceramiczna"
            case (.plastic, .en): return "nursery pot"
            case (.plastic, .pl): return "doniczka produkcyjna"
            case (.selfWatering, .en): return "self-watering pot"
            case (.selfWatering, .pl): return "doniczka samonawadniająca"
            case (.cachepot, .en): return "ceramic cover pot"
            case (.cachepot, .pl): return "doniczka w osłonce"
            case (.other, .en): return "indoor pot"
            case (.other, .pl): return "doniczka"
            }
        }()
        let trimmedSoil = soilMix.trimmingCharacters(in: .whitespacesAndNewlines)
        if let diameter = potDiameterCm {
            let sizeText = unit.formatDepth(cm: Double(diameter), language: language)
            if !trimmedSoil.isEmpty {
                return "\(sizeText) \(materialLabel) · \(trimmedSoil)"
            }
            return "\(sizeText) \(materialLabel)"
        }
        if !trimmedSoil.isEmpty {
            return "\(materialLabel.capitalized) · \(trimmedSoil)"
        }
        return materialLabel.capitalized
    }

    public func lightMemoryLine(_ lightCaption: String) -> String {
        localized("light_memory_line \(lightCaption)")
    }

    public func carePlanSummary(intervalDays: Int, volumeMl: Int?, unit: MeasurementUnit) -> String {
        let interval = dayCount(intervalDays)
        if let volumeMl {
            let formatted = unit.formatVolume(ml: volumeMl, language: language)
            return text(
                en: "Check soil every \(interval) · about \(formatted)",
                pl: "Sprawdź ziemię co \(interval) · ok. \(formatted)"
            )
        }
        return text(
            en: "Pause watering while recovering · recheck in \(interval)",
            pl: "Wstrzymaj podlewanie na czas regeneracji · sprawdź za \(interval)"
        )
    }

    public func localizedRoomName(_ rawName: String) -> String {
        let lower = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch language {
        case .en:
            if lower == "salon" { return "Living Room" }
            if lower == "sypialnia" { return "Bedroom" }
            if lower == "kuchnia" { return "Kitchen" }
            return rawName
        case .pl:
            if lower == "living room" { return "Salon" }
            if lower == "bedroom" { return "Sypialnia" }
            if lower == "kitchen" { return "Kuchnia" }
            return rawName
        }
    }

    public func formatShortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.dateFormat = language == .pl ? "d MMM" : "MMM d"
        return formatter.string(from: date)
    }

    public func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    public func formatHHMM(_ hhmm: String) -> String {
        let parts = hhmm.split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1]) else {
            return hhmm
        }
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        guard let date = Calendar.current.date(from: components) else {
            return hhmm
        }
        return formatTime(date)
    }

    private func formatDecimal(_ value: Double) -> String {
        let formatted = String(format: "%.1f", value)
        return language == .pl ? formatted.replacingOccurrences(of: ".", with: ",") : formatted
    }
}
