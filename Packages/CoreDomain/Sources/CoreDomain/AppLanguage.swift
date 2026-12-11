import Foundation

/// Scalable consumer app language catalog.
/// Defaults to English (`en`), ships Polish (`pl`), and scales cleanly to 30+ languages
/// inside the native searchable Language Picker Sheet without UI redesign.
public enum AppLanguage: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case en
    case pl

    public var id: String { rawValue }

    /// Standard BCP-47 locale identifier used for SwiftUI `.locale` and `Accept-Language`.
    public var localeIdentifier: String {
        switch self {
        case .en: return "en"
        case .pl: return "pl"
        }
    }

    /// Swift `Locale` matching this language.
    public var locale: Locale {
        Locale(identifier: localeIdentifier)
    }

    /// Name written in the language itself (e.g. "English", "Polski").
    public var nativeName: String {
        switch self {
        case .en: return "English"
        case .pl: return "Polski"
        }
    }

    /// Display name localized into the viewer's active language.
    public func localizedName(in viewerLanguage: AppLanguage) -> String {
        switch (self, viewerLanguage) {
        case (.en, .en): return "English"
        case (.en, .pl): return "Angielski"
        case (.pl, .en): return "Polish"
        case (.pl, .pl): return "Polski"
        }
    }

    /// Additional search keywords (ISO codes, native & English names) so the picker sheet
    /// filters accurately across dozens of future languages.
    public var searchTokens: [String] {
        switch self {
        case .en: return ["en", "eng", "english", "angielski"]
        case .pl: return ["pl", "pol", "polish", "polski"]
        }
    }

    /// Full ordered catalog for the Language Picker Sheet.
    public static var supportedCatalog: [AppLanguage] {
        allCases
    }

    /// Filters languages case-insensitively and diacritic-insensitively across native name,
    /// localized name, ISO code, and search aliases.
    public static func search(
        _ query: String,
        viewerLanguage: AppLanguage = .en
    ) -> [AppLanguage] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return supportedCatalog
        }
        let foldedQuery = trimmed.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: viewerLanguage.locale
        )
        return supportedCatalog.filter { language in
            let candidates = [
                language.rawValue,
                language.nativeName,
                language.localizedName(in: viewerLanguage)
            ] + language.searchTokens

            return candidates.contains { candidate in
                let foldedCandidate = candidate.folding(
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: viewerLanguage.locale
                )
                return foldedCandidate.contains(foldedQuery)
            }
        }
    }

    /// Resolves a preferred language code (e.g. `"pl-PL"`, `"en-US"`) to a supported language,
    /// defaulting safely to `.en`.
    public static func resolve(fromIdentifier identifier: String) -> AppLanguage {
        let normalized = identifier.lowercased()
        if normalized.hasPrefix("pl") {
            return .pl
        }
        return .en
    }
}
