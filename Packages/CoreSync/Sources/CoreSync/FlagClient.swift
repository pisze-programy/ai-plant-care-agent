import CoreDomain
import Dependencies
import DependenciesMacros
import Foundation

/// Actor caching remote flags in memory with compiled offline fallback defaults.
private actor FlagCache {
    var current: FeatureFlagSet = .localDefaults

    func update(_ flags: FeatureFlagSet) {
        current = flags
    }
}

/// Fetches server-side KV flags silently for invisible client gating.
@DependencyClient
public struct FlagClient: Sendable {
    public var fetch: @Sendable () async -> FeatureFlagSet = { .localDefaults }
    public var cached: @Sendable () async -> FeatureFlagSet = { .localDefaults }
}

extension FlagClient {
    public static func live(apiClient: APIClient) -> FlagClient {
        let cache = FlagCache()
        return FlagClient(
            fetch: {
                do {
                    let remote = try await apiClient.fetchFlags()
                    await cache.update(remote)
                    return remote
                } catch {
                    return await cache.current
                }
            },
            cached: {
                await cache.current
            }
        )
    }
}

extension FlagClient: DependencyKey {
    public static var liveValue: FlagClient {
        @Dependency(\.apiClient) var apiClient
        return .live(apiClient: apiClient)
    }

    public static var previewValue: FlagClient {
        FlagClient(
            fetch: { .localDefaults },
            cached: { .localDefaults }
        )
    }
}

extension DependencyValues {
    public var flagClient: FlagClient {
        get { self[FlagClient.self] }
        set { self[FlagClient.self] = newValue }
    }
}
