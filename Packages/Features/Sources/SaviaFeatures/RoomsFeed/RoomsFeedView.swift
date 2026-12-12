import ComposableArchitecture
import CoreDomain
import DesignSystem
import SwiftUI

public struct RoomsFeedView: View {
    let store: StoreOf<RoomsFeedFeature>
    @State private var wateringSuccessTrigger: Int = 0
    @State private var checkedPlantIds: Set<String> = []

    public init(store: StoreOf<RoomsFeedFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.language)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if store.pendingOfflineCount > 0 {
                    offlineBanner(strings: strings)
                        .padding(.bottom, SaviaSpacing.lg)
                }

                if let calmNotice = store.calmNotice {
                    calmNoticeBanner(message: calmNotice)
                        .padding(.bottom, SaviaSpacing.lg)
                }

                if store.isEmpty {
                    emptyStateCard(strings: strings)
                } else {
                    todaySection(strings: strings)
                        .padding(.bottom, store.duePlants.isEmpty ? SaviaSpacing.xxl : SaviaSpacing.xl)

                    roomsListSection(strings: strings)
                }
            }
            .padding(.horizontal, SaviaSpacing.screenMargin)
            .padding(.top, SaviaSpacing.sm)
            .padding(.bottom, SaviaSpacing.splitBarBottomInset + SaviaSpacing.lg)
        }
        .saviaSoftScrollEdge(for: .bottom)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
        .navigationTitle(strings.homeTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .sensoryFeedback(.success, trigger: wateringSuccessTrigger)
        .refreshable {
            store.send(.refresh)
        }
        .task {
            store.send(.onAppear)
        }
    }

    private func offlineBanner(strings: SaviaStrings) -> some View {
        HStack(spacing: SaviaSpacing.sm) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(SaviaColors.ochreText)
            Text(strings.offlineBannerCaption)
                .font(SaviaTypography.captionTabular)
                .foregroundStyle(SaviaColors.inkSecondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(SaviaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous))
    }

    private func calmNoticeBanner(message: String) -> some View {
        HStack(spacing: SaviaSpacing.sm) {
            Image(systemName: "info.circle")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(SaviaColors.inkSecondary)
            Text(message)
                .font(SaviaTypography.captionTabular)
                .foregroundStyle(SaviaColors.inkSecondary)
            Spacer()
            Button {
                store.send(.dismissNotice)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SaviaColors.inkSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(SaviaColors.surfaceRecessed, in: RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous))
    }

    private func emptyStateCard(strings: SaviaStrings) -> some View {
        SaviaWhiteCard(cornerRadius: SaviaRadius.heroCard, padding: 0, clipsContent: true) {
            VStack(alignment: .leading, spacing: 0) {
                SaviaPhoto(bundled: .emptyWindowsill, cornerRadius: 0, showsBorder: false)
                    .aspectRatio(4.0 / 3.0, contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .clipped()

                VStack(alignment: .leading, spacing: SaviaSpacing.lg) {
                    VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
                        Text(strings.emptyStateTitle)
                            .font(SaviaTypography.todayHeadline)
                            .foregroundStyle(SaviaColors.inkPrimary)
                        Text(strings.emptyStateBody)
                            .font(SaviaTypography.secondary)
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    SaviaPrimaryButton(strings.emptyStateCameraCTA, systemImage: "camera.fill", tone: .sage) {
                        store.send(.delegate(.openCamera))
                    }

                    Button {
                        store.send(.loadDemoCollectionTapped)
                    } label: {
                        Text(strings.emptyStateExploreSampleCTA)
                            .font(SaviaTypography.uiButton)
                            .foregroundStyle(SaviaColors.sageText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, SaviaSpacing.xs)
                    }
                    .buttonStyle(.plain)
                }
                .padding(SaviaSpacing.heroCardPadding)
            }
        }
    }

    @ViewBuilder
    private func todaySection(strings: SaviaStrings) -> some View {
        let waterDue = store.waterDuePlants
        let watchingDue = store.watchingDuePlants

        if waterDue.isEmpty && watchingDue.isEmpty {
            HStack(spacing: SaviaSpacing.sm) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(SaviaColors.sagePrimary)
                Text(strings.allPlantsHappyLine(store.plants.count))
                    .font(SaviaTypography.secondary)
                    .foregroundStyle(SaviaColors.inkSecondary)
                    .saviaTabularNumerals()
            }
        } else {
            VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                if !waterDue.isEmpty {
                    SaviaWhiteCard(cornerRadius: SaviaRadius.heroCard, padding: 18) {
                        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                            VStack(alignment: .leading, spacing: SaviaSpacing.xs) {
                                Text(strings.todayWaterHeadline(waterDue.count))
                                    .font(SaviaTypography.todayHeadline)
                                    .foregroundStyle(SaviaColors.inkPrimary)
                                    .saviaTabularNumerals()
                                    .fixedSize(horizontal: false, vertical: true)
                                if watchingDue.isEmpty {
                                    Text(strings.todaySubtitleAllElseHappy)
                                        .font(SaviaTypography.secondary)
                                        .foregroundStyle(SaviaColors.inkSecondary)
                                }
                            }

                            VStack(spacing: 0) {
                                ForEach(waterDue) { plant in
                                    waterDueRow(plant: plant, strings: strings)
                                        .transition(.opacity.combined(with: .move(edge: .trailing)))

                                    if plant.id != waterDue.last?.id {
                                        Rectangle()
                                            .fill(SaviaColors.borderDivider)
                                            .frame(height: 0.5)
                                            .padding(.leading, 68)
                                    }
                                }
                            }
                        }
                    }
                    .animation(.easeInOut(duration: 0.25), value: waterDue.map(\.id))
                }

                if !watchingDue.isEmpty {
                    SaviaWhiteCard(cornerRadius: SaviaRadius.heroCard, padding: 16) {
                        VStack(alignment: .leading, spacing: SaviaSpacing.xs) {
                            Text(strings.keepingAnEyeOnTitle)
                                .font(SaviaTypography.sectionHeader)
                                .foregroundStyle(SaviaColors.inkPrimary)

                            VStack(spacing: 0) {
                                ForEach(watchingDue) { plant in
                                    watchingPlantRow(plant: plant, strings: strings)
                                    if plant.id != watchingDue.last?.id {
                                        Rectangle()
                                            .fill(SaviaColors.borderDivider)
                                            .frame(height: 0.5)
                                            .padding(.leading, 68)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func waterDueRow(plant: PlantRecord, strings: SaviaStrings) -> some View {
        let isWateringOrChecked = store.wateringPlantIds.contains(plant.id) || checkedPlantIds.contains(plant.id)
        let days = elapsedDays(since: plant.lastWateredAt)
        let volumeAccessibility: String = {
            guard let ml = plant.careProfile?.waterVolumeMl else { return strings.waterNowAccessibility }
            let vol = store.unit.formatVolume(ml: ml, language: store.language)
            return "\(strings.waterNowAccessibility), \(strings.waterAboutVolume(vol))"
        }()

        return HStack(spacing: SaviaSpacing.md) {
            Button {
                store.send(.delegate(.openPlantDetail(plant)))
            } label: {
                HStack(spacing: SaviaSpacing.md) {
                    plantThumbnail(for: plant, size: 56, cornerRadius: SaviaRadius.thumb)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(plant.nickname)
                            .font(SaviaTypography.rowTitle)
                            .foregroundStyle(SaviaColors.inkPrimary)
                            .lineLimit(1)
                        Text(strings.daysSinceWateringLine(days))
                            .font(SaviaTypography.secondary)
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .saviaTabularNumerals()
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                checkedPlantIds.insert(plant.id)
                wateringSuccessTrigger += 1
                store.send(.waterPlantTapped(plant))
            } label: {
                ZStack {
                    Circle()
                        .fill(isWateringOrChecked ? SaviaColors.sageTint : SaviaColors.waterTint)
                        .frame(width: SaviaSpacing.minTouchTarget, height: SaviaSpacing.minTouchTarget)
                    Image(systemName: isWateringOrChecked ? "checkmark" : "drop.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isWateringOrChecked ? SaviaColors.sagePrimary : SaviaColors.waterPrimary)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(volumeAccessibility)
        }
        .padding(.vertical, 4)
    }

    private func watchingPlantRow(plant: PlantRecord, strings: SaviaStrings) -> some View {
        Button {
            store.send(.delegate(.openPlantDetail(plant)))
        } label: {
            HStack(spacing: SaviaSpacing.md) {
                plantThumbnail(for: plant, size: 56, cornerRadius: SaviaRadius.thumb)

                VStack(alignment: .leading, spacing: 3) {
                    Text(plant.nickname)
                        .font(SaviaTypography.rowTitle)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .lineLimit(1)
                    Text(watchingStatusText(for: plant, strings: strings))
                        .font(SaviaTypography.secondary)
                        .foregroundStyle(SaviaColors.ochreText)
                        .saviaTabularNumerals()
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SaviaColors.inkTertiary)
                    .frame(width: 24, height: SaviaSpacing.minTouchTarget, alignment: .trailing)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func roomsListSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.xxl) {
            ForEach(store.rooms) { room in
                let allRoomPlants = store.state.plants(inRoomId: room.id)
                if !allRoomPlants.isEmpty {
                    roomCard(room: room, totalCount: allRoomPlants.count, strings: strings)
                }
            }
        }
    }

    private func roomCard(room: RoomRecord, totalCount: Int, strings: SaviaStrings) -> some View {
        let nonDuePlants = store.state.nonDuePlants(inRoomId: room.id)
        let shownAboveNames = store.state.duePlants(inRoomId: room.id).map(\.nickname)
        let shownAboveNote: String? = shownAboveNames.isEmpty
            ? nil
            : strings.shownAboveSummary(names: shownAboveNames)

        return SaviaWhiteCard(cornerRadius: SaviaRadius.heroCard, padding: 0, clipsContent: true) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    store.send(.delegate(.openRoomJournal(room)))
                } label: {
                    ZStack(alignment: .bottomLeading) {
                        SaviaPhoto(roomName: room.name, cornerRadius: 0, showsBorder: false)
                            .aspectRatio(16.0 / 9.0, contentMode: .fill)
                            .frame(maxWidth: .infinity)
                            .clipped()

                        SaviaGlassCapsule(horizontalPadding: 12, verticalPadding: 6, isInteractive: false) {
                            HStack(spacing: 4) {
                                Text(strings.localizedRoomName(room.name))
                                    .font(.system(.subheadline, weight: .semibold))
                                    .foregroundStyle(SaviaColors.inkPrimary)
                                Text("· \(totalCount)")
                                    .font(.system(.subheadline, weight: .medium))
                                    .foregroundStyle(SaviaColors.inkPrimary.opacity(0.75))
                                    .saviaTabularNumerals()
                            }
                        }
                        .padding(SaviaSpacing.md)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if nonDuePlants.isEmpty {
                    Text(shownAboveNote ?? strings.allInTodayAboveLabel)
                        .font(SaviaTypography.secondary)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .padding(.horizontal, SaviaSpacing.cardPadding)
                        .padding(.vertical, SaviaSpacing.lg)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(nonDuePlants) { plant in
                            roomPlantRow(plant: plant, strings: strings)
                            if plant.id != nonDuePlants.last?.id {
                                Rectangle()
                                    .fill(SaviaColors.borderDivider)
                                    .frame(height: 0.5)
                                    .padding(.leading, 84)
                            }
                        }

                        if let shownAboveNote {
                            Rectangle()
                                .fill(SaviaColors.borderDivider)
                                .frame(height: 0.5)
                                .padding(.leading, SaviaSpacing.cardPadding)

                            Text(shownAboveNote)
                                .font(SaviaTypography.captionTabular)
                                .foregroundStyle(SaviaColors.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, SaviaSpacing.cardPadding)
                                .padding(.vertical, 12)
                        }
                    }
                    .padding(.top, SaviaSpacing.xs)
                }
            }
        }
    }

    private func roomPlantRow(plant: PlantRecord, strings: SaviaStrings) -> some View {
        Button {
            store.send(.delegate(.openPlantDetail(plant)))
        } label: {
            HStack(spacing: SaviaSpacing.lg) {
                plantThumbnail(for: plant, size: 52, cornerRadius: SaviaRadius.sm)

                VStack(alignment: .leading, spacing: 3) {
                    Text(plant.nickname)
                        .font(SaviaTypography.rowTitle)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .lineLimit(1)
                    Text(healthySubtitle(plant: plant, strings: strings))
                        .font(SaviaTypography.secondary)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .saviaTabularNumerals()
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, SaviaSpacing.cardPadding)
            .padding(.vertical, SaviaSpacing.sm)
            .frame(minHeight: SaviaSpacing.plantRowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func watchingStatusText(for plant: PlantRecord, strings: SaviaStrings) -> String {
        if plant.careProfile?.activeRecoveryPlan != nil || plant.careProfile?.waterVolumeMl == nil {
            return strings.recoveringDueLine
        }
        return strings.needsALookLine
    }

    private func healthySubtitle(plant: PlantRecord, strings: SaviaStrings) -> String {
        guard let days = elapsedDays(since: plant.lastWateredAt) else {
            return strings.addedTodayLabel
        }
        return strings.wateredDaysAgo(days)
    }

    private func elapsedDays(since epochMs: Int64?) -> Int? {
        guard let epochMs else { return nil }
        let nowMs = Int64(store.currentDate.timeIntervalSince1970 * 1000)
        return max(0, Int((nowMs - epochMs) / 86_400_000))
    }

    private func plantThumbnail(for plant: PlantRecord, size: CGFloat, cornerRadius: CGFloat) -> some View {
        let thumbData = plant.primaryPhotoId.flatMap { store.thumbnailsByPhotoId[$0] }
        return SaviaPhoto(
            plant: plant,
            imageData: thumbData,
            cornerRadius: cornerRadius,
            showsBorder: true,
            tightCrop: true
        )
        .frame(width: size, height: size)
    }
}
