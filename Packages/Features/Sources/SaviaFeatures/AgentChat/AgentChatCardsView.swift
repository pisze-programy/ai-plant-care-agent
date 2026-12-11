import CoreDomain
import DesignSystem
import SwiftUI

/// Renders calm consumer cards inside `AgentChatView`:
/// side-by-side photo comparison, 3-step tap-off recovery checklist, care confirmations, and destructive confirmation.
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
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            if let comparison = card.comparison {
                photoComparisonCard(comparison: comparison)
            }

            switch card.kind {
            case .diagnosisPlan:
                diagnosisPlanCard(strings: strings)
            case .confirmationRequired:
                destructiveConfirmationCard(strings: strings)
            case .careConfirmation:
                careConfirmationCard()
            case .photoComparison:
                if card.comparison == nil {
                    careConfirmationCard()
                }
            }
        }
    }

    private func photoComparisonCard(comparison: PhotoComparisonPayload) -> some View {
        let earlierData = thumbnailsByPhotoId[comparison.earlierPhotoId]
        let recentData = thumbnailsByPhotoId[comparison.recentPhotoId]
        let isFicus = activePlant.map {
            "\($0.nickname) \($0.speciesCommon ?? "")".lowercased().contains("ficus")
                || "\($0.nickname) \($0.speciesCommon ?? "")".lowercased().contains("fikus")
                || "\($0.nickname) \($0.speciesCommon ?? "")".lowercased().contains("fiddle")
        } ?? true

        return SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.md) {
            VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                Text(comparison.title)
                    .font(SaviaTypography.uiSectionHead)
                    .foregroundStyle(SaviaColors.inkPrimary)

                HStack(spacing: SaviaSpacing.sm) {
                    comparisonPhotoTile(
                        imageData: earlierData,
                        fallbackSubject: isFicus ? .ficusHealthyLeaf : .genericPlant,
                        badge: comparison.earlierLabel
                    )
                    comparisonPhotoTile(
                        imageData: recentData,
                        fallbackSubject: isFicus ? .ficusYellowedLeaf : .genericPlant,
                        badge: comparison.recentLabel
                    )
                }

                Text(comparison.observationNote)
                    .font(SaviaTypography.uiCaption)
                    .foregroundStyle(SaviaColors.inkSecondary)
            }
        }
    }

    private func comparisonPhotoTile(
        imageData: Data?,
        fallbackSubject: BotanicalPortraitView.Subject,
        badge: String
    ) -> some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let imageData {
                    BotanicalPortraitView(subject: fallbackSubject, imageData: imageData)
                } else if let plant = activePlant, fallbackSubject == .genericPlant {
                    BotanicalPortraitView(plant: plant)
                } else {
                    BotanicalPortraitView(subject: fallbackSubject)
                }
            }
            .frame(height: 108)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: SaviaRadius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SaviaRadius.sm, style: .continuous)
                    .strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
            )

            Text(badge)
                .font(SaviaTypography.uiPill)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(SaviaColors.inkPrimary.opacity(0.68), in: Capsule())
                .padding(SaviaSpacing.sm)
        }
    }

    private func diagnosisPlanCard(strings: SaviaStrings) -> some View {
        SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.lg) {
            VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                Text(card.title)
                    .font(SaviaTypography.displayCardTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)

                if let subtitle = card.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(SaviaTypography.uiBody)
                        .foregroundStyle(SaviaColors.inkSecondary)
                }

                if let reassurance = card.roomReassurance, !reassurance.isEmpty {
                    Text(reassurance)
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.sagePrimary)
                        .padding(SaviaSpacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            SaviaColors.sageTint,
                            in: RoundedRectangle(cornerRadius: SaviaRadius.sm, style: .continuous)
                        )
                }

                if !card.steps.isEmpty {
                    VStack(spacing: SaviaSpacing.sm) {
                        ForEach(Array(card.steps.enumerated()), id: \.element.id) { index, step in
                            diagnosisStepRow(index: index + 1, step: step, strings: strings)
                            if step.id != card.steps.last?.id {
                                Divider().overlay(SaviaColors.borderDivider)
                            }
                        }
                    }
                }

                if let attribution = card.sourceAttribution, !attribution.isEmpty {
                    Divider().overlay(SaviaColors.borderDivider)
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 11))
                            .foregroundStyle(SaviaColors.inkTertiary)
                        Text(attribution)
                            .font(SaviaTypography.uiCaption)
                            .foregroundStyle(SaviaColors.inkTertiary)
                    }
                }
            }
        }
    }

    private func careConfirmationCard() -> some View {
        SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.md) {
            HStack(alignment: .top, spacing: SaviaSpacing.sm) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(SaviaColors.sagePrimary)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.title)
                        .font(SaviaTypography.uiButton)
                        .foregroundStyle(SaviaColors.inkPrimary)
                    if let subtitle = card.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(SaviaTypography.uiCaption)
                            .foregroundStyle(SaviaColors.inkSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func diagnosisStepRow(index: Int, step: DiagnosisStep, strings: SaviaStrings) -> some View {
        HStack(alignment: .center, spacing: SaviaSpacing.sm) {
            Text("\(index). \(step.title)")
                .font(SaviaTypography.uiBody)
                .foregroundStyle(step.isCompleted ? SaviaColors.inkSecondary : SaviaColors.inkPrimary)
                .strikethrough(step.isCompleted, color: SaviaColors.inkTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                onToggleStep(step.id)
            } label: {
                HStack(spacing: 4) {
                    if step.isCompleted {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                    }
                    Text(step.isCompleted ? strings.chatStepDone : strings.chatStepMarkDone)
                        .font(SaviaTypography.uiPill)
                        .lineLimit(1)
                }
                .foregroundStyle(step.isCompleted ? Color.white : SaviaColors.inkPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    step.isCompleted ? SaviaColors.sagePrimary : SaviaColors.surfaceRecessed,
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 2)
    }

    private func destructiveConfirmationCard(strings: SaviaStrings) -> some View {
        SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.lg) {
            VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                Text(card.title)
                    .font(SaviaTypography.displayCardTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)
                if let subtitle = card.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(SaviaTypography.uiBody)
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
}

/// Calm consumer popover triggered by tapping `Change` or long-pressing a logged whisper pill.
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
                    .font(SaviaTypography.displayCardTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .frame(width: 28, height: 28)
                        .background(SaviaColors.surfaceRecessed, in: Circle())
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: SaviaSpacing.sm) {
                SaviaSecondaryButton(strings.chatAdjustInChat, systemImage: "bubble.left") {
                    onAdjustInChat()
                }
                Button(action: onRemoveEntry) {
                    HStack(spacing: SaviaSpacing.sm) {
                        Image(systemName: "trash")
                            .font(SaviaTypography.uiButton)
                        Text(strings.chatRemoveEntry)
                            .font(SaviaTypography.uiButton)
                    }
                    .foregroundStyle(SaviaColors.terracottaPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(SaviaColors.terracottaTint, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(SaviaSpacing.xl)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
    }
}
