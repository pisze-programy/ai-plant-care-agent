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
        GeometryReader { outerProxy in
            let heroHeight = max(340, min(420, outerProxy.size.height * 0.46))

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    stretchyHero(height: heroHeight)

                    VStack(alignment: .leading, spacing: SaviaSpacing.sectionGap) {
                        headerTitleBlock(strings: strings)
                            .padding(.horizontal, SaviaSpacing.screenMargin)

                        plantPortraitStrip(strings: strings)

                        remembersSection(strings: strings)
                            .padding(.horizontal, SaviaSpacing.screenMargin)

                        recentCareSection(strings: strings)
                            .padding(.horizontal, SaviaSpacing.screenMargin)

                        upcomingSection(strings: strings)
                            .padding(.horizontal, SaviaSpacing.screenMargin)
                    }
                    .offset(y: -52)
                    .padding(.bottom, SaviaSpacing.sm)
                }
            }
            .ignoresSafeArea(edges: .top)
            .saviaSoftScrollEdge(for: .bottom)
            .background(SaviaColors.canvasCeramic.ignoresSafeArea())
            .safeAreaBar(edge: .bottom) {
                bottomComposerBar(strings: strings)
            }
        }
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        #endif
        .task {
            store.send(.onAppear)
        }
    }

    private func stretchyHero(height: CGFloat) -> some View {
        GeometryReader { geo in
            let minY = geo.frame(in: .global).minY
            let extra = max(0, minY)
            ZStack(alignment: .bottom) {
                SaviaPhoto(
                    roomName: store.room.name,
                    cornerRadius: 0,
                    showsBorder: false
                )
                .frame(width: geo.size.width, height: height + extra)
                .clipped()

                LinearGradient(
                    stops: [
                        .init(color: SaviaColors.canvasCeramic.opacity(0), location: 0.56),
                        .init(color: SaviaColors.canvasCeramic.opacity(0.68), location: 0.82),
                        .init(color: SaviaColors.canvasCeramic, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: height + extra)
            .offset(y: -extra)
        }
        .frame(height: height)
    }

    private func headerTitleBlock(strings: SaviaStrings) -> some View {
        let lightCaption: String = {
            if let notes = store.room.lightNotes, !notes.isEmpty {
                return notes
            }
            return LightExposure.brightIndirect.consumerCaption(in: store.language)
        }()

        return VStack(alignment: .leading, spacing: 6) {
            Text(strings.localizedRoomName(store.room.name))
                .font(SaviaTypography.heroTitle)
                .foregroundStyle(SaviaColors.inkPrimary)

            HStack(spacing: 6) {
                Text("\(strings.plantCount(store.plants.count)) ·")
                    .saviaTabularNumerals()
                Image(systemName: "sun.max")
                    .font(.system(size: 13, weight: .medium))
                Text(lightCaption)
                    .lineLimit(2)
            }
            .font(SaviaTypography.secondary)
            .foregroundStyle(SaviaColors.inkSecondary)
        }
    }

    private func plantPortraitStrip(strings: SaviaStrings) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: SaviaSpacing.md) {
                ForEach(store.plants) { plant in
                    Button {
                        store.send(.plantTileTapped(plant))
                    } label: {
                        VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
                            SaviaPhoto(
                                plant: plant,
                                imageData: plant.primaryPhotoId.flatMap { store.thumbnailsByPhotoId[$0] },
                                cornerRadius: SaviaRadius.lg,
                                showsBorder: true
                            )
                            .frame(width: 132, height: 176)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(plant.nickname)
                                    .font(.system(.subheadline, weight: .semibold))
                                    .foregroundStyle(SaviaColors.inkPrimary)
                                    .lineLimit(1)

                                if let exception = exceptionLabel(for: plant, strings: strings) {
                                    Text(exception.text)
                                        .font(SaviaTypography.captionTabular)
                                        .foregroundStyle(exception.color)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 132, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, SaviaSpacing.screenMargin)
        }
    }

    private func remembersSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(strings.journalWhatSaviaRemembers)
                .font(SaviaTypography.sectionHeader)
                .foregroundStyle(SaviaColors.inkPrimary)

            VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
                ForEach(store.roomMemories, id: \.self) { note in
                    HStack(alignment: .top, spacing: 10) {
                        Circle()
                            .fill(SaviaColors.inkTertiary)
                            .frame(width: 5, height: 5)
                            .padding(.top, 9)
                        Text(note)
                            .font(SaviaTypography.chatBody)
                            .foregroundStyle(SaviaColors.inkPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func recentCareSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(strings.journalRecentCare)
                .font(SaviaTypography.sectionHeader)
                .foregroundStyle(SaviaColors.inkPrimary)

            if store.recentCare.isEmpty {
                Text(strings.journalNoRecentCare)
                    .font(SaviaTypography.secondary)
                    .foregroundStyle(SaviaColors.inkSecondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(store.recentCare) { action in
                        recentCareRow(action: action, strings: strings)
                        if action.id != store.recentCare.last?.id {
                            Rectangle()
                                .fill(SaviaColors.borderDivider)
                                .frame(height: 0.5)
                                .padding(.leading, 40)
                        }
                    }
                }
            }
        }
    }

    private func recentCareRow(action: CareActionRecord, strings: SaviaStrings) -> some View {
        let date = Date(timeIntervalSince1970: Double(action.performedAt) / 1000.0)
        let matchedPlant = store.state.plant(for: action.plantId)
        let plantTitle = matchedPlant?.nickname ?? ""
        let detailText: String = {
            if let ml = action.amountMl, action.actionType == .water {
                let formatted = store.unit.formatVolume(ml: ml, language: store.language)
                return strings.wateredVolume(formatted)
            }
            return action.summary1Line
        }()

        return HStack(alignment: .center, spacing: SaviaSpacing.md) {
            if let matchedPlant {
                SaviaPhoto(
                    plant: matchedPlant,
                    imageData: matchedPlant.primaryPhotoId.flatMap { store.thumbnailsByPhotoId[$0] },
                    cornerRadius: 8,
                    showsBorder: true,
                    tightCrop: true
                )
                .frame(width: 28, height: 28)
            } else {
                SaviaPhoto(bundled: nil, cornerRadius: 8, showsBorder: true)
                    .frame(width: 28, height: 28)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(plantTitle.isEmpty ? detailText : plantTitle)
                    .font(SaviaTypography.rowTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .lineLimit(1)
                if !plantTitle.isEmpty {
                    Text(detailText)
                        .font(SaviaTypography.secondary)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .saviaTabularNumerals()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            Text(strings.formatShortDate(date))
                .font(SaviaTypography.secondary)
                .foregroundStyle(SaviaColors.inkTertiary)
                .saviaTabularNumerals()
        }
        .padding(.vertical, SaviaSpacing.md)
    }

    private func upcomingSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(strings.journalUpcoming)
                .font(SaviaTypography.sectionHeader)
                .foregroundStyle(SaviaColors.inkPrimary)

            if store.upcomingChecks.isEmpty {
                Text(strings.journalNoUpcoming)
                    .font(SaviaTypography.secondary)
                    .foregroundStyle(SaviaColors.inkSecondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(store.upcomingChecks) { job in
                        let dueDate = Date(timeIntervalSince1970: Double(job.dueAt) / 1000.0)
                        let isPhoto = job.jobType == .photoFollowup

                        HStack(alignment: .firstTextBaseline, spacing: SaviaSpacing.md) {
                            Circle()
                                .fill(isPhoto ? SaviaColors.ochrePrimary : SaviaColors.waterPrimary)
                                .frame(width: 7, height: 7)

                            Text(job.promptGoal)
                                .font(SaviaTypography.chatBody)
                                .foregroundStyle(SaviaColors.inkPrimary)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 8)

                            Text(strings.formatShortDate(dueDate))
                                .font(SaviaTypography.secondary)
                                .foregroundStyle(SaviaColors.inkTertiary)
                                .saviaTabularNumerals()
                        }
                        .padding(.vertical, SaviaSpacing.md)

                        if job.id != store.upcomingChecks.last?.id {
                            Rectangle()
                                .fill(SaviaColors.borderDivider)
                                .frame(height: 0.5)
                                .padding(.leading, 19)
                        }
                    }
                }
            }
        }
    }

    private func bottomComposerBar(strings: SaviaStrings) -> some View {
        Button {
            store.send(.askSaviaTapped)
        } label: {
            SaviaGlassCapsule(horizontalPadding: 18, verticalPadding: 14, isInteractive: true) {
                HStack(spacing: SaviaSpacing.md) {
                    Text(strings.journalAskSaviaCTA)
                        .font(SaviaTypography.chatBody)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "camera")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(SaviaColors.inkSecondary)
                }
            }
            .frame(height: 52)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, SaviaSpacing.screenMargin)
        .padding(.bottom, SaviaSpacing.sm)
    }

    private func exceptionLabel(for plant: PlantRecord, strings: SaviaStrings) -> (text: String, color: Color)? {
        if !plant.canQuickWater {
            return (strings.recoveringShortLabel, SaviaColors.ochreText)
        }
        if plant.healthStatus == .actionNeeded, let ml = plant.careProfile?.waterVolumeMl {
            let formatted = store.unit.formatVolume(ml: ml, language: store.language)
            return ("~\(formatted)", SaviaColors.waterPrimary)
        }
        if plant.healthStatus == .watch || plant.healthStatus == .urgent {
            return (strings.needsALookLine, SaviaColors.ochreText)
        }
        return nil
    }
}
