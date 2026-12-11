import ComposableArchitecture
import CoreDomain
import DesignSystem
import SwiftUI

public struct RoomsFeedView: View {
    let store: StoreOf<RoomsFeedFeature>

    public init(store: StoreOf<RoomsFeedFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.language)
        ScrollView {
            VStack(alignment: .leading, spacing: SaviaSpacing.lg) {
                headerBar(strings: strings)

                if store.pendingOfflineCount > 0 {
                    offlineBanner(strings: strings)
                }

                if store.isEmpty {
                    emptyStateCard(strings: strings)
                } else {
                    todaySection(strings: strings)
                    roomsListSection(strings: strings)
                }
            }
            .padding(.horizontal, SaviaSpacing.xl)
            .padding(.top, SaviaSpacing.md)
            .padding(.bottom, SaviaSpacing.splitBarBottomInset + SaviaSpacing.lg)
        }
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
        .refreshable {
            store.send(.refresh)
        }
        .task {
            store.send(.onAppear)
        }
    }

    private func headerBar(strings: SaviaStrings) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(strings.formatDateKicker(store.currentDate))
                    .font(SaviaTypography.uiPill)
                    .tracking(0.6)
                    .foregroundStyle(SaviaColors.inkTertiary)
                Text(strings.homeTitle)
                    .font(SaviaTypography.displayPageTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)
            }
            Spacer()
            Button {
                store.send(.delegate(.openChat))
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "leaf.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SaviaColors.sagePrimary)
                    Text("Savia")
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.sagePrimary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(SaviaColors.sageTint, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(strings.openChatAccessibility)
        }
    }

    private func offlineBanner(strings: SaviaStrings) -> some View {
        HStack(spacing: SaviaSpacing.sm) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(SaviaColors.ochrePrimary)
            Text(strings.offlineBannerCaption)
                .font(SaviaTypography.uiCaption)
                .foregroundStyle(SaviaColors.inkSecondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(SaviaColors.ochreTint, in: RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous))
    }

    private func emptyStateCard(strings: SaviaStrings) -> some View {
        SaviaWhiteCard(cornerRadius: SaviaRadius.xl, padding: SaviaSpacing.xl) {
            VStack(spacing: SaviaSpacing.lg) {
                BotanicalPortraitView(subject: .monstera)
                    .frame(width: 120, height: 120)
                    .clipShape(RoundedRectangle(cornerRadius: SaviaRadius.lg, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: SaviaRadius.lg, style: .continuous)
                            .strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
                    )

                VStack(spacing: SaviaSpacing.sm) {
                    Text(strings.emptyStateTitle)
                        .font(SaviaTypography.displaySheetTitle)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .multilineTextAlignment(.center)
                    Text(strings.emptyStateBody)
                        .font(SaviaTypography.uiBody)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: SaviaSpacing.sm) {
                    SaviaPrimaryButton(strings.emptyStateCameraCTA, systemImage: "camera.fill", tone: .sage) {
                        store.send(.delegate(.openCamera))
                    }
                    SaviaSecondaryButton(strings.emptyStateExploreSampleCTA, systemImage: "leaf") {
                        store.send(.loadDemoCollectionTapped)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func todaySection(strings: SaviaStrings) -> some View {
        let due = store.duePlants
        if due.isEmpty {
            SaviaWhiteCard(cornerRadius: SaviaRadius.xl, padding: SaviaSpacing.lg) {
                HStack(spacing: SaviaSpacing.md) {
                    ZStack {
                        RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous)
                            .fill(SaviaColors.sageTint)
                            .frame(width: 48, height: 48)
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(SaviaColors.sagePrimary)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(strings.smartSilenceTitle)
                            .font(SaviaTypography.displayCardTitle)
                            .foregroundStyle(SaviaColors.inkPrimary)
                        Text(strings.smartSilenceSubtitle)
                            .font(SaviaTypography.uiCaption)
                            .foregroundStyle(SaviaColors.inkSecondary)
                    }
                    Spacer(minLength: 0)
                }
            }
        } else {
            SaviaWhiteCard(cornerRadius: SaviaRadius.xl, padding: SaviaSpacing.md) {
                VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                    HStack(spacing: SaviaSpacing.md) {
                        if let leadPlant = due.first {
                            plantThumbnail(for: leadPlant, size: 48)
                        } else {
                            BotanicalPortraitView(subject: .monstera)
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: SaviaRadius.sm, style: .continuous))
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(strings.todayDueHeadline(due.count))
                                .font(SaviaTypography.displayCardTitle)
                                .foregroundStyle(SaviaColors.inkPrimary)
                                .saviaTabularNumerals()
                            Text(strings.todaySubtitleAllElseHappy)
                                .font(SaviaTypography.uiCaption)
                                .foregroundStyle(SaviaColors.inkSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(SaviaSpacing.md)
                    .background(
                        SaviaColors.surfaceWarmTint,
                        in: RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous)
                    )

                    VStack(spacing: SaviaSpacing.sm) {
                        ForEach(due) { plant in
                            todayPlantRow(plant: plant, strings: strings)
                            if plant.id != due.last?.id {
                                Divider().overlay(SaviaColors.borderDivider)
                            }
                        }
                    }
                    .padding(.horizontal, SaviaSpacing.xs)
                }
            }
        }
    }

    private func todayPlantRow(plant: PlantRecord, strings: SaviaStrings) -> some View {
        let roomTitle = store.state.roomName(for: plant.roomId)
        let safeToWater = plant.canQuickWater
        let isUrgent = plant.healthStatus == .urgent
        let volumeHint: String = {
            if !safeToWater {
                if plant.careProfile?.waterVolumeMl == nil || plant.careProfile?.activeRecoveryPlan != nil {
                    let pausedShort = strings.text(en: "Watering paused", pl: "Podlewanie wstrzymane")
                    return "\(roomTitle) · \(pausedShort)"
                }
                return "\(roomTitle) · \(strings.checkSoilLabel)"
            }
            if let ml = plant.careProfile?.waterVolumeMl {
                let formatted = store.unit.formatVolume(ml: ml, language: store.language)
                return "\(roomTitle) · \(strings.waterAboutVolume(formatted))"
            }
            return roomTitle
        }()

        return HStack(spacing: SaviaSpacing.md) {
            Button {
                store.send(.delegate(.openPlantChat(plant)))
            } label: {
                HStack(spacing: SaviaSpacing.md) {
                    plantThumbnail(for: plant, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strings.localizedPlantName(plant.nickname))
                            .font(SaviaTypography.uiButton)
                            .foregroundStyle(SaviaColors.inkPrimary)
                        Text(volumeHint)
                            .font(SaviaTypography.uiCaption)
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .saviaTabularNumerals()
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !safeToWater {
                Button {
                    store.send(.delegate(.openPlantChat(plant)))
                } label: {
                    HStack(spacing: 3) {
                        Text(strings.checkCTA)
                            .font(SaviaTypography.uiPill)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(isUrgent ? SaviaColors.terracottaPrimary : SaviaColors.ochrePrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(isUrgent ? SaviaColors.terracottaTint : SaviaColors.ochreTint, in: Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    store.send(.waterPlantTapped(plant))
                } label: {
                    ZStack {
                        Circle()
                            .fill(SaviaColors.waterTint)
                            .frame(width: 38, height: 38)
                        if store.wateringPlantIds.contains(plant.id) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(SaviaColors.waterPrimary)
                        } else {
                            Image(systemName: "drop.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(SaviaColors.waterPrimary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(strings.waterNowAccessibility)
            }
        }
        .padding(.vertical, 4)
    }

    private func roomsListSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.lg) {
            ForEach(store.rooms) { room in
                let roomPlants = store.state.plants(inRoomId: room.id)
                if !roomPlants.isEmpty {
                    VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
                        HStack {
                            HStack(spacing: 6) {
                                Text(strings.localizedRoomName(room.name))
                                    .font(SaviaTypography.uiSectionHead)
                                    .foregroundStyle(SaviaColors.inkPrimary)
                                Text("· \(roomPlants.count)")
                                    .font(SaviaTypography.uiCaption)
                                    .foregroundStyle(SaviaColors.inkTertiary)
                                    .saviaTabularNumerals()
                            }
                            Spacer()
                            Button {
                                store.send(.delegate(.openRoomJournal(room)))
                            } label: {
                                HStack(spacing: 3) {
                                    Text(strings.journalLink)
                                        .font(SaviaTypography.uiCaption)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundStyle(SaviaColors.inkSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 2)

                        SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.md) {
                            VStack(spacing: SaviaSpacing.sm) {
                                ForEach(roomPlants) { plant in
                                    roomPlantRow(plant: plant, strings: strings)
                                    if plant.id != roomPlants.last?.id {
                                        Divider().overlay(SaviaColors.borderDivider)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func roomPlantRow(plant: PlantRecord, strings: SaviaStrings) -> some View {
        Button {
            store.send(.delegate(.openPlantChat(plant)))
        } label: {
            HStack(spacing: SaviaSpacing.md) {
                plantThumbnail(for: plant, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(strings.localizedPlantName(plant.nickname))
                        .font(SaviaTypography.displayCardTitle)
                        .foregroundStyle(SaviaColors.inkPrimary)
                    Text(plantSubtitle(plant: plant, strings: strings))
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .saviaTabularNumerals()
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                plantStatusPill(plant: plant, strings: strings)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func plantStatusPill(plant: PlantRecord, strings: SaviaStrings) -> some View {
        if plant.canQuickWater,
           plant.healthStatus == .actionNeeded,
           let ml = plant.careProfile?.waterVolumeMl {
            let formatted = store.unit.formatVolume(ml: ml, language: store.language)
            Text(strings.waterAboutVolume(formatted))
                .font(SaviaTypography.uiPill)
                .foregroundStyle(SaviaColors.waterPrimary)
                .saviaTabularNumerals()
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(SaviaColors.waterTint, in: Capsule())
        } else if plant.careProfile?.waterVolumeMl == nil || plant.careProfile?.activeRecoveryPlan != nil {
            HStack(spacing: SaviaSpacing.xs) {
                Circle()
                    .fill(SaviaColors.ochrePrimary)
                    .frame(width: 6, height: 6)
                Text(strings.checkSoilLabel)
                    .font(SaviaTypography.uiPill)
                    .foregroundStyle(SaviaColors.ochrePrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(SaviaColors.ochreTint, in: Capsule())
        } else {
            SaviaStatusBadge(status: plant.healthStatus, language: store.language)
        }
    }

    private func plantSubtitle(plant: PlantRecord, strings: SaviaStrings) -> String {
        if let recovery = plant.careProfile?.activeRecoveryPlan, !recovery.issue.isEmpty {
            return strings.text(en: "Watering paused", pl: "Podlewanie wstrzymane")
        }
        guard let lastWateredMs = plant.lastWateredAt else {
            return strings.addedTodayLabel
        }
        let nowMs = Int64(store.currentDate.timeIntervalSince1970 * 1000)
        let days = max(0, Int((nowMs - lastWateredMs) / 86_400_000))
        return strings.wateredDaysAgo(days)
    }

    private func plantThumbnail(for plant: PlantRecord, size: CGFloat) -> some View {
        let thumbData = plant.primaryPhotoId.flatMap { store.thumbnailsByPhotoId[$0] }
        return BotanicalPortraitView(plant: plant, imageData: thumbData)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: SaviaRadius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SaviaRadius.sm, style: .continuous)
                    .strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
            )
    }
}
