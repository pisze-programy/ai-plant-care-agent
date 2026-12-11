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

/// Instant runtime EN/PL consumer copy engine synchronized with `Localizable.xcstrings`.
/// Driven by `@Shared(.appStorage("app_language"))` so switching languages updates every screen immediately.
/// Strictly zero developer or backend jargon across all strings.
public struct SaviaStrings: Equatable, Sendable {
    public let language: AppLanguage

    public init(_ language: AppLanguage) {
        self.language = language
    }

    public func text(en: String, pl: String) -> String {
        language == .pl ? pl : en
    }

    // MARK: - Polish & English CLDR Plural Formatters

    public func plantCount(_ count: Int) -> String {
        switch language {
        case .en:
            return count == 1 ? "1 plant" : "\(count) plants"
        case .pl:
            switch PolishPluralCategory.category(forInteger: count) {
            case .one: return "1 roślina"
            case .few: return "\(count) rośliny"
            case .many: return "\(count) roślin"
            case .other: return "\(count) rośliny"
            }
        }
    }

    public func dayCount(_ count: Int) -> String {
        switch language {
        case .en:
            return count == 1 ? "1 day" : "\(count) days"
        case .pl:
            switch PolishPluralCategory.category(forInteger: count) {
            case .one: return "1 dzień"
            case .few: return "\(count) dni"
            case .many: return "\(count) dni"
            case .other: return "\(count) dnia"
            }
        }
    }

    public func fractionalDayCount(_ value: Double) -> String {
        let formatted = formatDecimal(value)
        switch language {
        case .en:
            return abs(value - 1.0) < 0.001 ? "1 day" : "\(formatted) days"
        case .pl:
            switch PolishPluralCategory.category(forDecimal: value) {
            case .one: return "1 dzień"
            case .few: return "\(formatted) dni"
            case .many: return "\(formatted) dni"
            case .other: return "\(formatted) dnia"
            }
        }
    }

    public func reminderCount(_ count: Int) -> String {
        switch language {
        case .en:
            return count == 1 ? "1 reminder" : "\(count) reminders"
        case .pl:
            switch PolishPluralCategory.category(forInteger: count) {
            case .one: return "1 przypomnienie"
            case .few: return "\(count) przypomnienia"
            case .many: return "\(count) przypomnień"
            case .other: return "\(count) przypomnienia"
            }
        }
    }

    public func todayDueHeadline(_ count: Int) -> String {
        switch language {
        case .en:
            if count == 1 {
                return "1 plant could use a look today"
            }
            return "\(count) plants could use a look today"
        case .pl:
            switch PolishPluralCategory.category(forInteger: count) {
            case .one: return "1 roślina czeka dziś na spojrzenie"
            case .few: return "\(count) rośliny czekają dziś na spojrzenie"
            case .many, .other: return "\(count) roślin czeka dziś na spojrzenie"
            }
        }
    }

    public func wateredDaysAgo(_ days: Int) -> String {
        if days <= 0 {
            return text(en: "Watered today", pl: "Podlano dziś")
        }
        switch language {
        case .en:
            return days == 1 ? "Watered 1 day ago" : "Watered \(days) days ago"
        case .pl:
            return "Podlano \(dayCount(days)) temu"
        }
    }

    public func timeAwareGreeting(at date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch language {
        case .en:
            if (5 ..< 12).contains(hour) { return "Good morning!" }
            if (12 ..< 18).contains(hour) { return "Good afternoon!" }
            return "Good evening!"
        case .pl:
            if (5 ..< 18).contains(hour) { return "Dzień dobry!" }
            return "Cześć!"
        }
    }

    public func savedBatchProgress(_ count: Int) -> String {
        switch language {
        case .en:
            let noun = count == 1 ? "1 plant" : "\(count) plants"
            return "Saved \(noun) · Ready for the next"
        case .pl:
            return "Zapisano: \(plantCount(count)) · Gotowe na kolejną"
        }
    }

    public func saveToRoom(_ roomName: String) -> String {
        let localized = localizedRoomName(roomName)
        switch language {
        case .en:
            return "Save to \(localized)"
        case .pl:
            return "Zapisz \(polishInRoomPhrase(localized))"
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

    public func localizedPlantName(_ rawName: String) -> String {
        let lower = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch language {
        case .en:
            if lower == "fikus lirolistny" { return "Fiddle Leaf Fig" }
            if lower == "epipremnum złociste" { return "Golden Pothos" }
            if lower == "eszeweria perłowa" { return "Pearl Echeveria" }
            if lower == "kalatea" { return "Calathea" }
            return rawName
        case .pl:
            if lower == "fiddle leaf fig" { return "Fikus lirolistny" }
            if lower == "golden pothos" { return "Epipremnum złociste" }
            if lower == "pearl echeveria" { return "Eszeweria perłowa" }
            if lower == "calathea" { return "Kalatea" }
            return rawName
        }
    }

    public func polishPlantGenitive(_ rawName: String) -> String {
        let localized = localizedPlantName(rawName)
        let lower = localized.lowercased()
        if lower == "monstera" { return "Monstery" }
        if lower == "fikus lirolistny" || lower == "fikus" { return "Fikusa lirolistnego" }
        if lower == "epipremnum złociste" { return "Epipremnum złocistego" }
        if lower == "eszeweria perłowa" { return "Eszewerii perłowej" }
        if lower == "kalatea" { return "Kalatei" }
        return localized
    }

    public func waterAboutVolume(_ formattedVolume: String) -> String {
        text(en: "Water ~\(formattedVolume)", pl: "Podlej ~\(formattedVolume)")
    }

    public func wateredVolume(_ formattedVolume: String) -> String {
        text(en: "Watered \(formattedVolume)", pl: "Podlano \(formattedVolume)")
    }

    public func carePlanSummary(intervalDays: Int, volumeMl: Int?, unit: MeasurementUnit) -> String {
        let interval = dayCount(intervalDays)
        if let volumeMl {
            let formatted = unit.formatVolume(ml: volumeMl, language: language)
            return text(
                en: "Check soil every \(interval) · About \(formatted) when top feels dry.",
                pl: "Sprawdź ziemię co \(interval) · Około \(formatted), gdy wierzch przeschnie."
            )
        }
        return text(
            en: "Pause watering while recovering · Recheck soil in \(interval).",
            pl: "Wstrzymaj podlewanie na czas regeneracji · Sprawdź ziemię za \(interval)."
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

    public func formatDateKicker(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.dateFormat = language == .pl ? "EEEE, d MMMM" : "EEEE, MMMM d"
        return formatter.string(from: date).uppercased(with: language.locale)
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
