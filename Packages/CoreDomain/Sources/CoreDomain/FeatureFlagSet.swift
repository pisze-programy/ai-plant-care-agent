import Foundation

public enum AIProviderMode: String, CaseIterable, Codable, Hashable, Sendable {
    case gemini
    case openai
    case autoFailover = "auto_failover"
}

/// Server-driven remote flags mirrored silently from `GET /v1/flags`.
/// Never rendered or toggled in Release consumer Settings UI.
public struct FeatureFlagSet: Codable, Equatable, Hashable, Sendable {
    public var aiAgentEnabled: Bool
    public var aiPhotoOnboardingEnabled: Bool
    public var aiProactiveCronsEnabled: Bool
    public var aiExpertSubagentEnabled: Bool
    public var aiWebSearchEnabled: Bool
    public var aiPaywallEnabled: Bool
    public var aiProvider: AIProviderMode
    public var aiDailyQuota: Int

    enum CodingKeys: String, CodingKey {
        case aiAgentEnabled = "ai_agent_enabled"
        case aiPhotoOnboardingEnabled = "ai_photo_onboarding_enabled"
        case aiProactiveCronsEnabled = "ai_proactive_crons_enabled"
        case aiExpertSubagentEnabled = "ai_expert_subagent_enabled"
        case aiWebSearchEnabled = "ai_web_search_enabled"
        case aiPaywallEnabled = "ai_paywall_enabled"
        case aiProvider = "ai_provider"
        case aiDailyQuota = "ai_daily_quota"
    }

    public init(
        aiAgentEnabled: Bool = true,
        aiPhotoOnboardingEnabled: Bool = true,
        aiProactiveCronsEnabled: Bool = true,
        aiExpertSubagentEnabled: Bool = true,
        aiWebSearchEnabled: Bool = true,
        aiPaywallEnabled: Bool = false,
        aiProvider: AIProviderMode = .gemini,
        aiDailyQuota: Int = 20
    ) {
        self.aiAgentEnabled = aiAgentEnabled
        self.aiPhotoOnboardingEnabled = aiPhotoOnboardingEnabled
        self.aiProactiveCronsEnabled = aiProactiveCronsEnabled
        self.aiExpertSubagentEnabled = aiExpertSubagentEnabled
        self.aiWebSearchEnabled = aiWebSearchEnabled
        self.aiPaywallEnabled = aiPaywallEnabled
        self.aiProvider = aiProvider
        self.aiDailyQuota = aiDailyQuota
    }

    /// Compiled offline fallback defaults when network is unavailable on launch.
    public static let localDefaults = FeatureFlagSet(
        aiAgentEnabled: true,
        aiPhotoOnboardingEnabled: true,
        aiProactiveCronsEnabled: true,
        aiExpertSubagentEnabled: true,
        aiWebSearchEnabled: true,
        aiPaywallEnabled: false,
        aiProvider: .gemini,
        aiDailyQuota: 20
    )
}
