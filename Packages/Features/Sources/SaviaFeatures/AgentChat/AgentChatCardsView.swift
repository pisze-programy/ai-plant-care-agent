import CoreDomain
import DesignSystem
import SwiftUI

/// Renders calm editorial chat supplements inside `AgentChatView`:
/// - One allowed card: photo comparison with flush real leaf macro photos and clear-glass date pills.
/// - Uncarded diagnosis plan with circular 24 pt checklist toggles (zero "Mark done" pills).
/// - Clean care confirmations and explicit destructive confirmation actions.
struct AgentChatActionCardView: View {
    let itemId: String
    let card: ActionCard
    let language: AppLanguage
    let activePlant: PlantRecord?
    let thumbnailsByPhotoId: [String: Data]
    let onToggleStep: (String) -> Void
    let onConfirmDestructive: (Bool) -> Void

    var body: some View {
        let strings = SaviaStrings(language)
        VStack(alignment: .leading, spacing: SaviaSpacing.xl) {
            if let comparison = card.comparison {
                photoComparisonCard(comparison: comparison)
            }

            switch card.kind {
            case .diagnosisPlan:
                uncardedDiagnosisPlan(strings: strings)
            case .confirmationRequired:
                destructiveConfirmationCard(strings: strings)
            case .careConfirmation:
                careConfirmationLine()
            case .photoComparison:
                if card.comparison == nil {
                    careConfirmationLine()
                }
            }
        }
    }

    private func photoComparisonCard(comparison: PhotoComparisonPayload) -> some View {
        let earlierData = thumbnailsByPhotoId[comparison.earlierPhotoId]
        let recentData = thumbnailsByPhotoId[comparison.recentPhotoId]

        return SaviaWhiteCard(cornerRadius: SaviaRadius.comparisonCard, padding: 0, clipsContent: true) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 2) {
                    comparisonPhotoTile(
                        imageData: earlierData,
                        bundledFallback: .leafFicusHealthy,
                        badge: comparison.earlierLabel
                    )
                    comparisonPhotoTile(
                        imageData: recentData,
                        bundledFallback: .leafFicusYellowing,
                        badge: comparison.recentLabel
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    if !comparison.title.isEmpty {
                        Text(normalizedComparisonTitle(comparison.title))
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(SaviaColors.inkPrimary)
                    }
                    Text(comparison.observationNote)
                        .font(SaviaTypography.secondary)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(SaviaSpacing.cardPadding)
            }
        }
    }

    private func comparisonPhotoTile(
        imageData: Data?,
        bundledFallback: SaviaBundledPhoto,
        badge: String
    ) -> some View {
        ZStack(alignment: .bottomLeading) {
            SaviaPhoto(
                imageData: imageData,
                fallback: bundledFallback,
                cornerRadius: 0,
                showsBorder: false
            )
            .aspectRatio(1.22, contentMode: .fill)
            .frame(maxWidth: .infinity)
            .clipped()

            SaviaGlassCapsule(horizontalPadding: 10, verticalPadding: 4, isInteractive: false) {
                Text(badge)
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(SaviaColors.inkPrimary)
            }
            .padding(10)
        }
    }

    private func uncardedDiagnosisPlan(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(card.title)
                .font(SaviaTypography.editorialHeadline)
                .foregroundStyle(SaviaColors.inkPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if let subtitle = card.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(SaviaTypography.chatBody)
                    .foregroundStyle(SaviaColors.inkSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let reassurance = card.roomReassurance, !reassurance.isEmpty {
                Text(reassurance)
                    .font(SaviaTypography.chatBody)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !card.steps.isEmpty {
                VStack(spacing: 0) {
                    ForEach(card.steps) { step in
                        diagnosisChecklistRow(step: step)
                        if step.id != card.steps.last?.id {
                            Rectangle()
                                .fill(SaviaColors.borderDivider)
                                .frame(height: 0.5)
                                .padding(.leading, 36)
                        }
                    }
                }
                .padding(.top, SaviaSpacing.xs)
            }

            if let attribution = card.sourceAttribution, !attribution.isEmpty {
                Text(normalizedAttribution(attribution, strings: strings))
                    .font(SaviaTypography.captionTabular)
                    .foregroundStyle(SaviaColors.inkSecondary)
                    .padding(.top, SaviaSpacing.xs)
            }
        }
        .padding(.trailing, SaviaSpacing.sm)
    }

    private func diagnosisChecklistRow(step: DiagnosisStep) -> some View {
        Button {
            onToggleStep(step.id)
        } label: {
            HStack(alignment: .center, spacing: SaviaSpacing.md) {
                ZStack {
                    if step.isCompleted {
                        Circle()
                            .fill(SaviaColors.sagePrimary)
                            .frame(width: 24, height: 24)
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.white)
                    } else {
                        Circle()
                            .strokeBorder(SaviaColors.inkTertiary, lineWidth: 1.5)
                            .frame(width: 24, height: 24)
                    }
                }

                Text(step.title)
                    .font(SaviaTypography.chatBody)
                    .foregroundStyle(step.isCompleted ? SaviaColors.inkSecondary : SaviaColors.inkPrimary)
                    .strikethrough(step.isCompleted, color: SaviaColors.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 12)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func careConfirmationLine() -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(SaviaColors.sagePrimary)
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title)
                    .font(SaviaTypography.rowTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)
                if let subtitle = card.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(SaviaTypography.secondary)
                        .foregroundStyle(SaviaColors.inkSecondary)
                }
            }
        }
    }

    private func destructiveConfirmationCard(strings: SaviaStrings) -> some View {
        SaviaWhiteCard(cornerRadius: SaviaRadius.card, padding: SaviaSpacing.lg) {
            VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                Text(card.title)
                    .font(SaviaTypography.editorialHeadline)
                    .foregroundStyle(SaviaColors.inkPrimary)
                if let subtitle = card.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(SaviaTypography.chatBody)
                        .foregroundStyle(SaviaColors.inkSecondary)
                }
                HStack(spacing: SaviaSpacing.sm) {
                    SaviaSecondaryButton(strings.chatKeepPlant) {
                        onConfirmDestructive(false)
                    }
                    SaviaPrimaryButton(strings.chatConfirmDelete, tone: .destructive) {
                        onConfirmDestructive(true)
                    }
                }
            }
        }
    }

    private func normalizedComparisonTitle(_ raw: String) -> String {
        raw.replacingOccurrences(of: " → ", with: " – ")
    }

    private func normalizedAttribution(_ raw: String, strings: SaviaStrings) -> String {
        if raw.lowercased().contains("care notes verified with rhs") {
            return strings.chatRHSFootnote
        }
        return raw
    }
}

/// Calm consumer popover triggered by tapping a quiet logged change.
struct QuietChangePopoverView: View {
    let reference: QuietChangeReference
    let language: AppLanguage
    let onAdjustInChat: () -> Void
    let onRemoveEntry: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let strings = SaviaStrings(language)
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            HStack {
                Text(sanitizeQuietChangeSummary(reference.summaryText))
                    .font(SaviaTypography.editorialHeadline)
                    .foregroundStyle(SaviaColors.inkPrimary)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .frame(width: 30, height: 30)
                        .background(SaviaColors.surfaceRecessed, in: Circle())
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: SaviaSpacing.sm) {
                SaviaSecondaryButton(strings.chatAdjustInChat, systemImage: "bubble.left") {
                    onAdjustInChat()
                }
                SaviaPrimaryButton(strings.chatRemoveEntry, systemImage: "trash", tone: .destructive) {
                    onRemoveEntry()
                }
            }
        }
        .padding(SaviaSpacing.xl)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
    }
}
