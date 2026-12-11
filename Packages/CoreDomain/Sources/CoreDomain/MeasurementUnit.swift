import Foundation

/// User-selected measurement system synced in `users.measurement_unit`.
public enum MeasurementUnit: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case metric
    case imperial

    public var id: String { rawValue }

    /// Exact US fluid ounces per milliliter (`1 US fl oz = 29.5735295625 ml`).
    private static let mlPerFluidOunce: Double = 29.5735295625

    /// Exact centimeters per inch (`1 in = 2.54 cm`).
    private static let cmPerInch: Double = 2.54

    /// Pure conversion from milliliters to US fluid ounces.
    public static func mlToFluidOunces(_ ml: Int) -> Double {
        Double(ml) / mlPerFluidOunce
    }

    /// Pure conversion from centimeters to inches.
    public static func cmToInches(_ cm: Double) -> Double {
        cm / cmPerInch
    }

    /// Formats a water volume given in milliliters into metric (`500 ml`) or imperial (`17 fl oz`).
    /// Small volumes (< 10 fl oz) preserve one decimal when fractional (e.g. `45 ml` -> `1.5 fl oz`).
    public func formatVolume(ml: Int, language: AppLanguage = .en) -> String {
        let clamped = max(0, ml)
        switch self {
        case .metric:
            return "\(clamped) ml"
        case .imperial:
            let ounces = Self.mlToFluidOunces(clamped)
            if ounces >= 10 {
                let rounded = Int(ounces.rounded())
                return "\(rounded) fl oz"
            }
            let oneDecimal = (ounces * 10).rounded() / 10
            let formatted = Self.formatCleanNumber(oneDecimal, language: language)
            return "\(formatted) fl oz"
        }
    }

    /// Formats a soil check depth in centimeters (`3 cm` vs `1.2 in`).
    public func formatDepth(cm: Double, language: AppLanguage = .en) -> String {
        let clamped = max(0, cm)
        switch self {
        case .metric:
            let rounded = (clamped * 10).rounded() / 10
            return "\(Self.formatCleanNumber(rounded, language: language)) cm"
        case .imperial:
            let inches = Self.cmToInches(clamped)
            let rounded = (inches * 10).rounded() / 10
            return "\(Self.formatCleanNumber(rounded, language: language)) in"
        }
    }

    /// Formats a plant height in centimeters (`120 cm` vs `47 in`).
    public func formatHeight(cm: Int, language: AppLanguage = .en) -> String {
        let clamped = max(0, cm)
        switch self {
        case .metric:
            return "\(clamped) cm"
        case .imperial:
            let inches = Self.cmToInches(Double(clamped))
            if inches >= 12 {
                return "\(Int(inches.rounded())) in"
            }
            let rounded = (inches * 10).rounded() / 10
            return "\(Self.formatCleanNumber(rounded, language: language)) in"
        }
    }

    /// Formats a pot diameter in centimeters (`28 cm` vs `11 in`).
    public func formatPotDiameter(cm: Int, language: AppLanguage = .en) -> String {
        formatHeight(cm: cm, language: language)
    }

    /// Consumer display label for Settings rows.
    public func displayName(in language: AppLanguage) -> String {
        switch (self, language) {
        case (.metric, .en): return "Metric (ml, cm)"
        case (.metric, .pl): return "Metryczne (ml, cm)"
        case (.imperial, .en): return "Imperial (oz, in)"
        case (.imperial, .pl): return "Imperialne (oz, in)"
        }
    }

    /// Detects sensible default unit from a `Locale`.
    public static func defaultForLocale(_ locale: Locale) -> MeasurementUnit {
        if locale.measurementSystem == .us {
            return .imperial
        }
        return .metric
    }

    private static func formatCleanNumber(_ value: Double, language: AppLanguage) -> String {
        let isWhole = abs(value.rounded() - value) < 0.001
        if isWhole {
            return "\(Int(value.rounded()))"
        }
        let formatted = String(format: "%.1f", value)
        switch language {
        case .en:
            return formatted
        case .pl:
            return formatted.replacingOccurrences(of: ".", with: ",")
        }
    }
}
