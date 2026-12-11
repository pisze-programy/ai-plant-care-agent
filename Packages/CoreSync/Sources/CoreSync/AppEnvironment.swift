import Foundation

/// Runtime API mode configured via `SAVIA_API_MODE` in xcconfig / Info.plist.
public enum SaviaAPIMode: String, Codable, Equatable, Hashable, Sendable {
    case mock
    case live
}

/// Environment loader matching `docs/08-integration-swap-guide.md` Section 7.
/// Reads `SAVIA_API_MODE` and `SAVIA_API_BASE_URL` from Info.plist / xcconfig.
/// Release builds ALWAYS enforce `.live` and HTTPS endpoints.
public struct AppEnvironment: Equatable, Hashable, Sendable {
    public static let defaultProductionURLString = "https://api.savia.app"

    public let apiMode: SaviaAPIMode
    public let apiBaseURL: URL

    public init(apiMode: SaviaAPIMode, apiBaseURL: URL) {
        self.apiMode = apiMode
        self.apiBaseURL = apiBaseURL
    }

    /// Loads environment from the provided Info.plist dictionary (defaulting to `Bundle.main`).
    public static func load(
        from infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
        isDebugBuild: Bool = Self.compiledForDebug
    ) -> AppEnvironment {
        let fallbackURL = makeDefaultProductionURL()

        let rawMode = (infoDictionary?["SAVIA_API_MODE"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let rawBaseURL = (infoDictionary?["SAVIA_API_BASE_URL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let parsedURL = rawBaseURL.flatMap(URL.init(string:))

        if !isDebugBuild {
            // Release builds strictly enforce live mode over HTTPS.
            let safeHTTPSURL: URL
            if let parsedURL,
               parsedURL.scheme?.lowercased() == "https",
               let host = parsedURL.host,
               !host.isEmpty {
                safeHTTPSURL = parsedURL
            } else {
                safeHTTPSURL = fallbackURL
            }
            return AppEnvironment(apiMode: .live, apiBaseURL: safeHTTPSURL)
        }

        let resolvedMode = rawMode.flatMap(SaviaAPIMode.init(rawValue:)) ?? .mock
        let resolvedURL: URL
        if let parsedURL,
           let scheme = parsedURL.scheme?.lowercased(),
           scheme == "https" || scheme == "http",
           let host = parsedURL.host,
           !host.isEmpty {
            resolvedURL = parsedURL
        } else {
            resolvedURL = fallbackURL
        }

        return AppEnvironment(apiMode: resolvedMode, apiBaseURL: resolvedURL)
    }

    public static var compiledForDebug: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    private static func makeDefaultProductionURL() -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.savia.app"
        return components.url ?? URL(filePath: "/")
    }
}
