#if DEBUG
import CoreDomain
import CoreSync
import DesignSystem
import SwiftUI

/// Owner-only diagnostic sheet compiled strictly inside `#if DEBUG` builds.
/// Completely stripped from Release binaries so consumer Settings stays clean.
struct SettingsDebugSheetView: View {
    let flags: FeatureFlagSet
    let onDismiss: () -> Void

    var body: some View {
        let env = AppEnvironment.load()
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text("Developer Diagnostics (DEBUG)")
                .font(SaviaTypography.displaySheetTitle)
                .foregroundStyle(SaviaColors.inkPrimary)

            SaviaWhiteCard(cornerRadius: SaviaRadius.md, padding: SaviaSpacing.md) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("API Mode: \(env.apiMode.rawValue)")
                    Text("API Base URL: \(env.apiBaseURL.absoluteString)")
                    Text("AI Agent Enabled: \(flags.aiAgentEnabled ? "true" : "false")")
                    Text("Photo Onboarding Enabled: \(flags.aiPhotoOnboardingEnabled ? "true" : "false")")
                    Text("Paywall Enabled: \(flags.aiPaywallEnabled ? "true" : "false")")
                    Text("Daily Quota: \(flags.aiDailyQuota)")
                }
                .font(SaviaTypography.uiCaption)
                .foregroundStyle(SaviaColors.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)

            SaviaSecondaryButton("Close", action: onDismiss)
        }
        .padding(SaviaSpacing.xl)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
    }
}
#endif
