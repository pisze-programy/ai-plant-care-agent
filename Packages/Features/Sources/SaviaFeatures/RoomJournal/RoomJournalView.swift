import ComposableArchitecture
import CoreDomain
import DesignSystem
import SwiftUI

public struct RoomJournalView: View {
    let store: StoreOf<RoomJournalFeature>

    public init(store: StoreOf<RoomJournalFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.language)
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: SaviaSpacing.lg) {
                    topBar(strings: strings)
                    roomPhotoBanner(strings: strings)
                    plantTilesGrid(strings: strings)
                    memoriesCard(strings: strings)
                    recentCareSection(strings: strings)
                    upcomingSection(strings: strings)
                }
                .padding(.horizontal, SaviaSpacing.xl)
                .padding(.top, SaviaSpacing.sm)
                .padding(.bottom, SaviaSpacing.composerBottomInset + SaviaSpacing.lg)
            }
            .background(SaviaColors.canvasCeramic.ignoresSafeArea())

            bottomCTA(strings: strings)
        }
        .task {
            store.send(.onAppear)
        }
    }

    private func topBar(strings: SaviaStrings) -> some View {
        HStack {
            Button {
                store.send(.backTapped)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .frame(width: 38, height: 38)
                    .background(SaviaColors.surfaceCard, in: Circle())
                    .overlay(Circle().strokeBorder(SaviaColors.borderDivider, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Spacer()

            VStack(spacing: 2) {
                Text(strings.localizedRoomName(store.room.name))
                    .font(SaviaTypography.displaySheetTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)
                Text(strings.plantCount(store.plants.count))
                    .font(SaviaTypography.uiCaption)
                    .foregroundStyle(SaviaColors.inkSecondary)
                    .saviaTabularNumerals()
            }

            Spacer()
            Color.clear.frame(width: 38, height: 38)
        }
    }

    private func roomPhotoBanner(strings: SaviaStrings) -> some View {
        let lightCaption: String = {
            if let notes = store.room.lightNotes, !notes.isEmpty {
                return notes
            }
            return LightExposure.brightIndirect.consumerCaption(in: store.language)
        }()

        return ZStack(alignment: .topLeading) {
            BotanicalPortraitView(roomName: store.room.name)
                .frame(height: 156)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: SaviaRadius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SaviaRadius.lg, style: .continuous)
                        .strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
                )

            SaviaGlassClearPill {
                HStack(spacing: 5) {
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(SaviaColors.ochrePrimary)
                    Text(lightCaption)
                        .font(SaviaTypography.uiPill)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .lineLimit(1)
                }
            }
            .padding(SaviaSpacing.md)
        }
    }

    private func plantTilesGrid(strings: SaviaStrings) -> some View {
        let columns = [GridItem(.adaptive(minimum: 98), spacing: SaviaSpacing.sm)]
        return LazyVGrid(columns: columns, spacing: SaviaSpacing.sm) {
            ForEach(store.plants) { plant in
                Button {
                    store.send(.plantTileTapped(plant))
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        BotanicalPortraitView(
                            plant: plant,
                            imageData: plant.primaryPhotoId.flatMap { store.thumbnailsByPhotoId[$0] }
                        )
                        .frame(height: 82)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: SaviaRadius.sm, style: .continuous))

                        Text(plant.nickname)
                            .font(SaviaTypography.uiCaption)
                            .fontWeight(.semibold)
                            .foregroundStyle(SaviaColors.inkPrimary)
                            .lineLimit(1)

                        if plant.healthStatus == .actionNeeded, let ml = plant.careProfile?.waterVolumeMl {
                            let formatted = store.unit.formatVolume(ml: ml, language: store.language)
                            Text(strings.waterAboutVolume(formatted))
                                .font(SaviaTypography.uiPill)
                                .foregroundStyle(SaviaColors.waterPrimary)
                                .saviaTabularNumerals()
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(SaviaColors.waterTint, in: Capsule())
                        } else {
                            SaviaStatusBadge(status: plant.healthStatus, language: store.language)
                        }
                    }
                    .padding(SaviaSpacing.sm)
                    .background(
                        SaviaColors.surfaceCard,
                        in: RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous)
                            .strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func memoriesCard(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
            HStack(spacing: 6) {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(SaviaColors.sagePrimary)
                Text(strings.journalWhatSaviaRemembers)
                    .font(SaviaTypography.uiSectionHead)
                    .foregroundStyle(SaviaColors.sagePrimary)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(store.roomMemories, id: \.self) { note in
                    Text(note)
                        .font(SaviaTypography.uiBody)
                        .foregroundStyle(SaviaColors.inkPrimary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SaviaSpacing.lg)
        .background(SaviaColors.sageTint, in: RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous)
                .strokeBorder(SaviaColors.sagePrimary.opacity(0.18), lineWidth: 1)
        )
    }

    private func recentCareSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
            Text(strings.journalRecentCare)
                .font(SaviaTypography.uiSectionHead)
                .foregroundStyle(SaviaColors.inkPrimary)

            SaviaWhiteCard(cornerRadius: SaviaRadius.md, padding: SaviaSpacing.md) {
                if store.recentCare.isEmpty {
                    Text(strings.journalNoRecentCare)
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: SaviaSpacing.sm) {
                        ForEach(store.recentCare) { action in
                            recentCareRow(action: action, strings: strings)
                            if action.id != store.recentCare.last?.id {
                                Divider().overlay(SaviaColors.borderDivider)
                            }
                        }
                    }
                }
            }
        }
    }

    private func recentCareRow(action: CareActionRecord, strings: SaviaStrings) -> some View {
        let isExpanded = store.expandedCareActionIds.contains(action.id)
        let date = Date(timeIntervalSince1970: Double(action.performedAt) / 1000.0)
        let plantTitle = store.state.plantName(for: action.plantId)
        let headline: String = {
            if let ml = action.amountMl, action.actionType == .water {
                let formatted = store.unit.formatVolume(ml: ml, language: store.language)
                let label = strings.wateredVolume(formatted)
                return plantTitle.isEmpty ? label : "\(plantTitle) · \(label)"
            }
            return plantTitle.isEmpty ? action.summary1Line : "\(plantTitle) · \(action.summary1Line)"
        }()

        return Button {
            store.send(.toggleCareActionExpanded(action.id))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(headline)
                        .font(SaviaTypography.uiBody)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .saviaTabularNumerals()
                    Spacer()
                    Text(strings.formatShortDate(date))
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.inkTertiary)
                        .saviaTabularNumerals()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SaviaColors.inkTertiary)
                }
                if isExpanded {
                    Text("\(strings.formatShortDate(date)) · \(strings.formatTime(date))")
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .saviaTabularNumerals()
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func upcomingSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
            Text(strings.journalUpcoming)
                .font(SaviaTypography.uiSectionHead)
                .foregroundStyle(SaviaColors.inkPrimary)

            SaviaWhiteCard(cornerRadius: SaviaRadius.md, padding: SaviaSpacing.md) {
                if store.upcomingChecks.isEmpty {
                    Text(strings.journalNoUpcoming)
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: SaviaSpacing.sm) {
                        ForEach(store.upcomingChecks) { job in
                            let dueDate = Date(timeIntervalSince1970: Double(job.dueAt) / 1000.0)
                            let isPhoto = job.jobType == .photoFollowup
                            HStack(spacing: SaviaSpacing.sm) {
                                Circle()
                                    .fill(isPhoto ? SaviaColors.ochrePrimary : SaviaColors.waterPrimary)
                                    .frame(width: 7, height: 7)
                                Text(job.promptGoal)
                                    .font(SaviaTypography.uiBody)
                                    .foregroundStyle(SaviaColors.inkPrimary)
                                Spacer()
                                Text(strings.formatShortDate(dueDate))
                                    .font(SaviaTypography.uiPill)
                                    .foregroundStyle(isPhoto ? SaviaColors.ochrePrimary : SaviaColors.waterPrimary)
                                    .saviaTabularNumerals()
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        isPhoto ? SaviaColors.ochreTint : SaviaColors.waterTint,
                                        in: Capsule()
                                    )
                            }
                            .padding(.vertical, 3)
                            if job.id != store.upcomingChecks.last?.id {
                                Divider().overlay(SaviaColors.borderDivider)
                            }
                        }
                    }
                }
            }
        }
    }

    private func bottomCTA(strings: SaviaStrings) -> some View {
        VStack(spacing: 0) {
            SaviaPrimaryButton(
                strings.journalAskSaviaCTA,
                systemImage: "bubble.left.and.bubble.right.fill",
                tone: .sage
            ) {
                store.send(.askSaviaTapped)
            }
            .padding(.horizontal, SaviaSpacing.xl)
            .padding(.bottom, SaviaSpacing.lg)
            .padding(.top, SaviaSpacing.sm)
        }
        .background(
            LinearGradient(
                colors: [SaviaColors.canvasCeramic.opacity(0), SaviaColors.canvasCeramic],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }
}
