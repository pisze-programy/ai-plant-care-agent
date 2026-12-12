import Charts
import ComposableArchitecture
import CoreDomain
import DesignSystem
import SwiftUI

public struct PlantDetailView: View {
    @Bindable var store: StoreOf<PlantDetailFeature>
    @State private var waterFeedbackTrigger: Int = 0

    public init(store: StoreOf<PlantDetailFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.language)
        GeometryReader { outerProxy in
            let heroHeight = max(350, min(395, outerProxy.size.height * 0.44))

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    stretchyHero(height: heroHeight)

                    VStack(alignment: .leading, spacing: SaviaSpacing.xl) {
                        if let errorNotice = store.errorNotice {
                            HStack(spacing: SaviaSpacing.sm) {
                                Image(systemName: "exclamationmark.circle")
                                    .foregroundStyle(SaviaColors.terracottaText)
                                Text(errorNotice)
                                    .font(SaviaTypography.secondary)
                                    .foregroundStyle(SaviaColors.inkPrimary)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                SaviaColors.surfaceRecessed,
                                in: RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous)
                            )
                        }

                        titleAndStatusBlock(strings: strings)
                        factsRow(strings: strings)
                        rhythmSection(strings: strings)
                        primaryActionButton(strings: strings)
                        remembersSection(strings: strings)
                        careJournalSection(strings: strings)
                    }
                    .padding(.horizontal, SaviaSpacing.screenMargin)
                    .offset(y: -20)
                    .padding(.bottom, SaviaSpacing.sm)
                }
            }
            .ignoresSafeArea(edges: .top)
            .saviaSoftScrollEdge(for: .bottom)
            .background(SaviaColors.canvasCeramic.ignoresSafeArea())
            .safeAreaBar(edge: .bottom) {
                bottomAskBar(strings: strings)
            }
        }
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        #endif
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        store.send(.askAboutPlantTapped)
                    } label: {
                        Label(strings.plantMenuAskSavia, systemImage: "bubble.left")
                    }
                    Divider()
                    Button(role: .destructive) {
                        store.send(.removePlantMenuTapped)
                    } label: {
                        Label(strings.plantMenuRemovePlant, systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(SaviaColors.inkPrimary)
                }
            }
        }
        .sensoryFeedback(.success, trigger: waterFeedbackTrigger)
        .confirmationDialog(
            strings.plantRemoveConfirmTitle,
            isPresented: Binding(
                get: { store.isShowingRemovePlantConfirmation },
                set: { if !$0 { store.send(.cancelRemovePlantTapped) } }
            ),
            titleVisibility: .visible
        ) {
            Button(strings.plantRemoveConfirmAction, role: .destructive) {
                store.send(.confirmRemovePlantTapped)
            }
            Button(strings.cancelButton, role: .cancel) {
                store.send(.cancelRemovePlantTapped)
            }
        } message: {
            Text(strings.plantRemoveConfirmBody)
        }
        .sheet(
            item: Binding(
                get: { store.selectedCareAction },
                set: { if $0 == nil { store.send(.dismissCareActionSheet) } }
            )
        ) { action in
            careEntrySheet(action: action, strings: strings)
                .presentationDetents([.height(240)])
                .presentationDragIndicator(.visible)
        }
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
                    plant: store.plant,
                    imageData: store.primaryPhotoData,
                    cornerRadius: 0,
                    showsBorder: false
                )
                .frame(width: geo.size.width, height: height + extra)
                .clipped()

                LinearGradient(
                    stops: [
                        .init(color: SaviaColors.canvasCeramic.opacity(0), location: 0.54),
                        .init(color: SaviaColors.canvasCeramic.opacity(0.68), location: 0.74),
                        .init(color: SaviaColors.canvasCeramic, location: 0.88),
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

    private func titleAndStatusBlock(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text(store.plant.nickname)
                    .font(SaviaTypography.heroTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                speciesAndRoomLine(strings: strings)
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)
                Text(statusSentence(strings: strings))
                    .font(SaviaTypography.chatBody)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .saviaTabularNumerals()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func speciesAndRoomLine(strings: SaviaStrings) -> some View {
        let localizedRoom = strings.localizedRoomName(store.roomName)
        return Group {
            if let scientific = store.plant.speciesScientific, !scientific.isEmpty {
                Text("\(Text(scientific).italic()) · \(localizedRoom)")
            } else {
                Text(localizedRoom)
            }
        }
        .font(SaviaTypography.secondary)
        .foregroundStyle(SaviaColors.inkSecondary)
    }

    private func factsRow(strings: SaviaStrings) -> some View {
        let sinceText: String = {
            guard let days = store.daysSinceWatering else { return "—" }
            return days == 0 ? strings.factTodayValue : strings.dayCount(days)
        }()
        let range = store.usualRhythmRange
        let rhythmText = strings.rhythmRangeLabel(min: range.min, max: range.max)
        let volumeText: String = {
            if store.isResting {
                return strings.factPausedValue
            }
            if let ml = store.plant.careProfile?.waterVolumeMl {
                return "~\(store.unit.formatVolume(ml: ml, language: store.language))"
            }
            return "—"
        }()

        return HStack(spacing: 0) {
            factColumn(value: sinceText, label: strings.factSinceWatering)
            verticalHairline
            factColumn(value: rhythmText, label: strings.factUsualRhythm)
            verticalHairline
            factColumn(value: volumeText, label: strings.factPerWatering)
        }
        .padding(.vertical, SaviaSpacing.xs)
    }

    private func factColumn(value: String, label: String) -> some View {
        VStack(alignment: .center, spacing: 3) {
            Text(value)
                .font(SaviaTypography.factValue)
                .foregroundStyle(SaviaColors.inkPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Text(label)
                .font(SaviaTypography.captionTabular)
                .foregroundStyle(SaviaColors.inkTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .frame(maxWidth: .infinity)
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(SaviaColors.borderDivider)
            .frame(width: 0.5, height: 34)
    }

    private func rhythmSection(strings: SaviaStrings) -> some View {
        let maxDays = max(12, (store.wateringIntervals.map(\.days).max() ?? 10) + 3)

        return VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
            Text(strings.plantRhythmSectionTitle)
                .font(SaviaTypography.sectionHeader)
                .foregroundStyle(SaviaColors.inkPrimary)

            Chart(store.wateringIntervals) { point in
                BarMark(
                    x: .value("Cycle", point.label),
                    y: .value("Days", point.days)
                )
                .foregroundStyle(
                    point.isLatest
                        ? SaviaColors.waterPrimary
                        : SaviaColors.waterPrimary.opacity(0.35)
                )
                .cornerRadius(6)
                .annotation(position: .top, spacing: 4) {
                    Text(strings.rhythmBarDayLabel(point.days))
                        .font(.system(size: 11, weight: point.isLatest ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(point.isLatest ? SaviaColors.waterPrimary : SaviaColors.inkSecondary)
                }
            }
            .chartYScale(domain: 0 ... maxDays)
            .chartYAxis(.hidden)
            .chartXAxis(.hidden)
            .frame(height: 92)

            Text(strings.rhythmLearnedFootnote(count: store.wateringIntervals.count))
                .font(SaviaTypography.captionTabular)
                .foregroundStyle(SaviaColors.inkSecondary)
        }
    }

    @ViewBuilder
    private func primaryActionButton(strings: SaviaStrings) -> some View {
        if store.isResting {
            SaviaSecondaryButton(strings.plantCheckSoilWithSaviaCTA) {
                store.send(.checkSoilWithSaviaTapped)
            }
        } else if let ml = store.plant.careProfile?.waterVolumeMl {
            let vol = store.unit.formatVolume(ml: ml, language: store.language)
            let alreadyWatered = store.justWatered || !store.canWaterToday
            SaviaPrimaryButton(
                strings.wateredAboutVolume(vol),
                systemImage: alreadyWatered ? "checkmark" : "drop.fill",
                tone: alreadyWatered ? .sage : .water
            ) {
                waterFeedbackTrigger += 1
                store.send(.waterPlantTapped)
            }
            .disabled(store.isWatering || alreadyWatered)
        }
    }

    private func remembersSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(strings.journalWhatSaviaRemembers)
                .font(SaviaTypography.sectionHeader)
                .foregroundStyle(SaviaColors.inkPrimary)

            VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
                ForEach(store.rememberedNotes, id: \.self) { note in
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

    private func careJournalSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(strings.plantCareJournalTitle)
                .font(SaviaTypography.sectionHeader)
                .foregroundStyle(SaviaColors.inkPrimary)

            if store.visibleCareActions.isEmpty {
                Text(strings.journalNoRecentCare)
                    .font(SaviaTypography.secondary)
                    .foregroundStyle(SaviaColors.inkSecondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.visibleCareActions.enumerated()), id: \.element.id) { idx, action in
                        let isLast = idx == store.visibleCareActions.count - 1
                        timelineRow(action: action, isLast: isLast, strings: strings)
                    }
                }

                if !store.isShowingAllCareActions && store.careActions.count > 5 {
                    Button {
                        store.send(.showAllCareActionsTapped)
                    } label: {
                        Text(strings.plantShowAllEntries)
                            .font(SaviaTypography.uiButton)
                            .foregroundStyle(SaviaColors.sageText)
                            .padding(.top, SaviaSpacing.xs)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func timelineRow(
        action: CareActionRecord,
        isLast: Bool,
        strings: SaviaStrings
    ) -> some View {
        let date = Date(timeIntervalSince1970: Double(action.performedAt) / 1000.0)
        let title = timelineTitle(for: action, strings: strings)
        let detail = timelineDetail(for: action)

        return Button {
            store.send(.careActionTapped(action))
        } label: {
            HStack(alignment: .top, spacing: SaviaSpacing.md) {
                VStack(spacing: 0) {
                    leadingTimelineGlyph(for: action)
                    if !isLast {
                        Rectangle()
                            .fill(SaviaColors.borderDivider)
                            .frame(width: 1)
                            .frame(minHeight: 28)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title)
                            .font(SaviaTypography.chatBody)
                            .foregroundStyle(SaviaColors.inkPrimary)
                            .saviaTabularNumerals()
                        Spacer(minLength: 8)
                        Text(strings.formatShortDate(date))
                            .font(SaviaTypography.secondary)
                            .foregroundStyle(SaviaColors.inkTertiary)
                            .saviaTabularNumerals()
                    }
                    if let detail {
                        Text(detail)
                            .font(SaviaTypography.secondary)
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, isLast ? 0 : SaviaSpacing.lg)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func leadingTimelineGlyph(for action: CareActionRecord) -> some View {
        if let photoId = action.photoId, let photoData = store.thumbnailsByPhotoId[photoId] {
            SaviaPhoto(imageData: photoData, cornerRadius: 10, showsBorder: true)
                .frame(width: 44, height: 44)
        } else if action.actionType == .water {
            ZStack {
                Circle()
                    .fill(SaviaColors.waterTint)
                    .frame(width: 28, height: 28)
                Image(systemName: "drop.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SaviaColors.waterPrimary)
            }
        } else {
            ZStack {
                Circle()
                    .fill(SaviaColors.surfaceRecessed)
                    .frame(width: 28, height: 28)
                Image(systemName: "leaf")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(SaviaColors.inkSecondary)
            }
        }
    }

    private func bottomAskBar(strings: SaviaStrings) -> some View {
        Button {
            store.send(.askAboutPlantTapped)
        } label: {
            SaviaGlassCapsule(horizontalPadding: 18, verticalPadding: 14, isInteractive: true) {
                HStack(spacing: SaviaSpacing.md) {
                    Text(strings.askAboutPlant(store.plant.nickname))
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

    private func careEntrySheet(action: CareActionRecord, strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(timelineTitle(for: action, strings: strings))
                .font(SaviaTypography.editorialHeadline)
                .foregroundStyle(SaviaColors.inkPrimary)

            VStack(spacing: SaviaSpacing.sm) {
                SaviaSecondaryButton(strings.chatAdjustInChat, systemImage: "bubble.left") {
                    store.send(.changeCareActionInChatTapped(action))
                }
                SaviaPrimaryButton(strings.chatRemoveEntry, systemImage: "trash", tone: .destructive) {
                    store.send(.removeCareActionTapped(action))
                }
            }
        }
        .padding(SaviaSpacing.xl)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
    }
}

extension PlantDetailView {
    var statusDotColor: Color {
        if store.isResting { return SaviaColors.ochrePrimary }
        if store.plant.healthStatus == .actionNeeded { return SaviaColors.waterPrimary }
        return SaviaColors.sagePrimary
    }

    func statusSentence(strings: SaviaStrings) -> String {
        if store.isResting {
            let depth = store.unit.formatDepth(cm: 5.0, language: store.language)
            return strings.restingStatusSentence(depthText: depth)
        }
        if store.plant.healthStatus == .actionNeeded, let ml = store.plant.careProfile?.waterVolumeMl {
            let vol = store.unit.formatVolume(ml: ml, language: store.language)
            return strings.readyToWaterStatusSentence(volumeText: vol)
        }
        let nextDays = max(1, store.plant.careProfile?.baseCheckIntervalDays ?? 7)
        return strings.healthyStatusSentence(nextCheckDays: nextDays)
    }

    func timelineTitle(for action: CareActionRecord, strings: SaviaStrings) -> String {
        if action.actionType == .water, let ml = action.amountMl {
            let formatted = store.unit.formatVolume(ml: ml, language: store.language)
            return strings.wateredVolume(formatted)
        }
        return action.summary1Line
    }

    func timelineDetail(for action: CareActionRecord) -> String? {
        guard let data = action.detailsJson.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              !dict.isEmpty else {
            return nil
        }
        let parts = [dict["note"] as? String, dict["notes"] as? String, dict["soil_moisture"] as? String]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
