import ComposableArchitecture
import CoreDomain
import DesignSystem
import PhotosUI
import SwiftUI

public struct AgentChatView: View {
    @Bindable var store: StoreOf<AgentChatFeature>
    @State var composerPhotoItem: PhotosPickerItem?

    public init(store: StoreOf<AgentChatFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.language)
        VStack(spacing: 0) {
            topHeaderBar(strings: strings)
            scopePickerStrip(strings: strings)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: SaviaSpacing.md) {
                        dateDivider(strings: strings)

                        if store.hasPendingOfflineSync {
                            offlineStatusPill(strings: strings)
                        }

                        if store.items.isEmpty {
                            emptyChatPrompts(strings: strings)
                        } else {
                            ForEach(store.items) { item in
                                timelineRow(item: item, strings: strings)
                                    .id(item.id)
                            }
                        }

                        if store.inFlightRunID != nil {
                            thinkingIndicator(strings: strings)
                        }

                        if let retry = store.pendingRetry {
                            errorRetryBanner(retry: retry, strings: strings)
                        }
                    }
                    .padding(.horizontal, SaviaSpacing.lg)
                    .padding(.top, SaviaSpacing.sm)
                    .padding(.bottom, SaviaSpacing.lg)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    floatingComposerInset(strings: strings)
                }
                .onChange(of: store.items.count) { _, _ in
                    if let lastId = store.items.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
        .task {
            store.send(.onAppear)
        }
        .onDisappear {
            store.send(.onDisappear)
        }
        .onChange(of: composerPhotoItem) { _, newValue in
            guard let item = newValue else { return }
            composerPhotoItem = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    store.send(.photoAttachmentSubmitted(data, caption: nil))
                }
            }
        }
        .sheet(item: $store.scope(state: \.quickCareSheet, action: \.quickCareSheet)) { sheetStore in
            QuickCareSheetView(store: sheetStore)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(
            isPresented: Binding(
                get: { store.activePopoverChange != nil },
                set: { if !$0 { store.send(.dismissQuietChangePopover) } }
            )
        ) {
            if let change = store.activePopoverChange {
                QuietChangePopoverView(
                    reference: change,
                    language: store.language,
                    onAdjustInChat: { store.send(.adjustInChatTapped(change)) },
                    onRemoveEntry: { store.send(.removeEntryTapped(change)) },
                    onDismiss: { store.send(.dismissQuietChangePopover) }
                )
                .presentationDetents([.height(230)])
                .presentationDragIndicator(.visible)
            }
        }
    }

    private func topHeaderBar(strings: SaviaStrings) -> some View {
        let title: String
        let subtitle: String
        switch store.conversationScope {
        case let .singlePlant(plant):
            title = strings.localizedPlantName(plant.nickname)
            subtitle = store.currentRoom.map { strings.localizedRoomName($0.name) } ?? strings.homeTitle
        case let .wholeRoom(room):
            title = strings.localizedRoomName(room.name)
            subtitle = strings.chatAllPlantsSubtitle
        case nil:
            title = strings.chatDefaultTitle
            subtitle = strings.homeTitle
        }

        return SaviaGlassCapsule(horizontalPadding: SaviaSpacing.md, verticalPadding: SaviaSpacing.sm) {
            HStack(spacing: SaviaSpacing.sm) {
                if store.isShowingBackButton {
                    Button {
                        store.send(.backTapped)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(SaviaColors.inkPrimary)
                            .frame(width: 30, height: 30)
                            .background(SaviaColors.surfaceRecessed, in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                Group {
                    if let plant = store.currentPlant {
                        BotanicalPortraitView(plant: plant)
                    } else if let room = store.currentRoom {
                        BotanicalPortraitView(roomName: room.name)
                    } else {
                        BotanicalPortraitView(subject: .monstera)
                    }
                }
                .frame(width: 34, height: 34)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(SaviaColors.borderDivider, lineWidth: 1))

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(SaviaTypography.uiButton)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .lineLimit(1)
                }

                Spacer()

                if store.currentRoom != nil {
                    Button {
                        store.send(.openJournalTapped)
                    } label: {
                        Image(systemName: "book.closed")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .frame(width: 32, height: 32)
                            .background(SaviaColors.surfaceRecessed, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(strings.journalLink)
                }
            }
        }
        .padding(.horizontal, SaviaSpacing.lg)
        .padding(.top, SaviaSpacing.sm)
    }

    @ViewBuilder
    private func scopePickerStrip(strings: SaviaStrings) -> some View {
        if !store.availablePlants.isEmpty || !store.availableRooms.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SaviaSpacing.sm) {
                    ForEach(store.availablePlants) { plant in
                        let isSelected: Bool = {
                            if case let .singlePlant(current) = store.conversationScope {
                                return current.id == plant.id
                            }
                            return false
                        }()
                        SaviaRoomChip(title: strings.localizedPlantName(plant.nickname), isSelected: isSelected) {
                            store.send(.selectScope(.singlePlant(plant)))
                        }
                    }

                    ForEach(store.availableRooms) { room in
                        let isSelected: Bool = {
                            if case let .wholeRoom(current) = store.conversationScope {
                                return current.id == room.id
                            }
                            return false
                        }()
                        let label = "\(strings.chatRoomScopePrefix): \(strings.localizedRoomName(room.name))"
                        SaviaRoomChip(title: label, isSelected: isSelected) {
                            store.send(.selectScope(.wholeRoom(room)))
                        }
                    }
                }
                .padding(.horizontal, SaviaSpacing.lg)
                .padding(.vertical, SaviaSpacing.sm)
            }
        }
    }

    private func dateDivider(strings: SaviaStrings) -> some View {
        Text("\(strings.chatTodayLabel) · \(strings.formatTime(store.currentDate))")
            .font(SaviaTypography.uiCaption)
            .foregroundStyle(SaviaColors.inkTertiary)
            .saviaTabularNumerals()
            .padding(.top, 2)
    }

    private func offlineStatusPill(strings: SaviaStrings) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 11))
                .foregroundStyle(SaviaColors.ochrePrimary)
            Text(strings.offlineBannerCaption)
                .font(SaviaTypography.uiCaption)
                .foregroundStyle(SaviaColors.inkSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(SaviaColors.ochreTint, in: Capsule())
    }

    private func emptyChatPrompts(strings: SaviaStrings) -> some View {
        SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.lg) {
            VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                Text(strings.chatEmptyPromptTitle)
                    .font(SaviaTypography.displayCardTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)
                Text(strings.chatEmptyPromptSubtitle)
                    .font(SaviaTypography.uiBody)
                    .foregroundStyle(SaviaColors.inkSecondary)
                SaviaFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    promptChip(strings.chatQuickPromptRoomWater)
                    promptChip(strings.chatQuickPromptFicusHelp)
                }
            }
        }
    }

    private func promptChip(_ text: String) -> some View {
        Button {
            store.send(.sendQuickPrompt(text))
        } label: {
            Text(text)
                .font(SaviaTypography.uiCaption)
                .foregroundStyle(SaviaColors.waterPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(SaviaColors.waterTint, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func timelineRow(item: ChatTimelineItem, strings: SaviaStrings) -> some View {
        switch item.kind {
        case let .assistantMessage(text, quickChips, actionCards, quietChanges):
            assistantMessageView(
                itemId: item.id,
                text: text,
                quickChips: quickChips,
                actionCards: actionCards,
                quietChanges: quietChanges,
                strings: strings
            )

        case let .userMessage(text):
            HStack {
                Spacer(minLength: 48)
                Text(text)
                    .font(SaviaTypography.uiBody)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .padding(.horizontal, SaviaSpacing.lg)
                    .padding(.vertical, SaviaSpacing.md)
                    .background(
                        SaviaColors.surfaceRecessed,
                        in: RoundedRectangle(cornerRadius: SaviaRadius.lg, style: .continuous)
                    )
            }

        case let .userPhoto(photoId, imageData, caption):
            userPhotoBubble(photoId: photoId, imageData: imageData, caption: caption)

        case let .loggedWhisper(summaryText, quietChange, isOfflineQueued):
            HStack(spacing: 6) {
                Image(systemName: isOfflineQueued ? "icloud.and.arrow.up" : "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isOfflineQueued ? SaviaColors.ochrePrimary : SaviaColors.sagePrimary)
                Text("\(summaryText) · \(strings.chatTodayLabel), \(strings.formatTime(item.timestamp))")
                    .font(SaviaTypography.uiCaption)
                    .foregroundStyle(SaviaColors.inkSecondary)
                    .saviaTabularNumerals()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(isOfflineQueued ? SaviaColors.ochreTint : SaviaColors.sageTint, in: Capsule())
            .onLongPressGesture {
                if let quietChange, !quietChange.isUndone {
                    store.send(.quietChangeTapped(quietChange))
                }
            }
        }
    }

    private func assistantMessageView(
        itemId: String,
        text: String,
        quickChips: [ActionChip],
        actionCards: [ActionCard],
        quietChanges: [QuietChangeReference],
        strings: SaviaStrings
    ) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
            SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.lg) {
                VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                    Text(text)
                        .font(SaviaTypography.uiBody)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .saviaTabularNumerals()
                        .fixedSize(horizontal: false, vertical: true)

                    if !quickChips.isEmpty {
                        SaviaFlowLayout(horizontalSpacing: SaviaSpacing.sm, verticalSpacing: SaviaSpacing.sm) {
                            ForEach(quickChips) { chip in
                                quickChipButton(chip: chip)
                            }
                        }
                    }

                    ForEach(quietChanges) { change in
                        Divider().overlay(SaviaColors.borderDivider)
                        quietChangeRow(change: change, strings: strings)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 340, alignment: .leading)

            ForEach(actionCards) { card in
                AgentChatActionCardView(
                    itemId: itemId,
                    card: card,
                    language: store.language,
                    activePlant: store.currentPlant,
                    thumbnailsByPhotoId: store.thumbnailsByPhotoId,
                    onToggleStep: { stepId in
                        store.send(.toggleDiagnosisStep(itemId: itemId, cardId: card.id, stepId: stepId))
                    },
                    onConfirmDestructive: { confirmed in
                        store.send(.confirmationCardTapped(itemId: itemId, cardId: card.id, confirmed: confirmed))
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func userPhotoBubble(photoId: String, imageData: Data?, caption: String?) -> some View {
        let resolvedData = imageData ?? store.thumbnailsByPhotoId[photoId]
        return HStack {
            Spacer(minLength: 56)
            VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
                Group {
                    if let plant = store.currentPlant {
                        BotanicalPortraitView(plant: plant, imageData: resolvedData)
                    } else {
                        BotanicalPortraitView(subject: .genericPlant, imageData: resolvedData)
                    }
                }
                .frame(width: 210, height: 158)
                .clipShape(RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous))
                if let caption, !caption.isEmpty {
                    Text(caption)
                        .font(SaviaTypography.uiBody)
                        .foregroundStyle(SaviaColors.inkPrimary)
                }
            }
            .padding(SaviaSpacing.sm)
            .background(
                SaviaColors.surfaceRecessed,
                in: RoundedRectangle(cornerRadius: SaviaRadius.lg, style: .continuous)
            )
        }
    }

    private func quickChipButton(chip: ActionChip) -> some View {
        let isWater = chip.kind == .logWater
        let isDamp = chip.kind == .soilStillDamp || chip.kind == .soilDry
        let icon: String? = {
            switch chip.kind {
            case .logWater: return "drop.fill"
            case .sendPhoto: return "camera"
            default: return nil
            }
        }()

        return Button {
            store.send(.quickChipTapped(chip))
        } label: {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(chip.title)
                    .font(SaviaTypography.uiButton)
                    .saviaTabularNumerals()
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .foregroundStyle(
                isWater ? Color.white : (isDamp ? SaviaColors.waterPrimary : SaviaColors.inkPrimary)
            )
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                isWater ? SaviaColors.waterPrimary : (isDamp ? SaviaColors.waterTint : SaviaColors.surfaceRecessed),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .disabled(store.inFlightRunID != nil)
    }

    private func quietChangeRow(change: QuietChangeReference, strings: SaviaStrings) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar")
                .font(.system(size: 11))
                .foregroundStyle(SaviaColors.inkTertiary)
            Text(change.isUndone ? strings.chatRemovedNotice : sanitizeQuietChangeSummary(change.summaryText))
                .font(SaviaTypography.uiCaption)
                .foregroundStyle(SaviaColors.inkTertiary)
                .strikethrough(change.isUndone)
                .saviaTabularNumerals()
            Spacer()
            if !change.isUndone {
                Button {
                    store.send(.quietChangeTapped(change))
                } label: {
                    Text(strings.chatChangeLink)
                        .font(SaviaTypography.uiCaption)
                        .fontWeight(.semibold)
                        .foregroundStyle(SaviaColors.waterPrimary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func thinkingIndicator(strings: SaviaStrings) -> some View {
        HStack(spacing: SaviaSpacing.sm) {
            ProgressView()
                .controlSize(.small)
                .tint(SaviaColors.sagePrimary)
            Text(strings.chatThinkingNote)
                .font(SaviaTypography.uiCaption)
                .foregroundStyle(SaviaColors.inkSecondary)
            Spacer()
        }
        .padding(.horizontal, SaviaSpacing.sm)
    }
}

extension AgentChatView {
    func errorRetryBanner(retry: PendingChatRetry, strings: SaviaStrings) -> some View {
        HStack(spacing: SaviaSpacing.sm) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(SaviaColors.terracottaPrimary)
            Text(retry.errorMessage)
                .font(SaviaTypography.uiCaption)
                .foregroundStyle(SaviaColors.inkPrimary)
            Spacer()
            if !retry.message.isEmpty || !retry.attachedPhotoIds.isEmpty {
                Button {
                    store.send(.retryTapped)
                } label: {
                    Text(strings.chatRetryButton)
                        .font(SaviaTypography.uiPill)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(SaviaColors.terracottaPrimary, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(SaviaSpacing.md)
        .background(
            SaviaColors.terracottaTint,
            in: RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous)
        )
    }

    func floatingComposerInset(strings: SaviaStrings) -> some View {
        let canSend = !store.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && store.inFlightRunID == nil

        return VStack(spacing: 0) {
            LinearGradient(
                colors: [SaviaColors.canvasCeramic.opacity(0), SaviaColors.canvasCeramic],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 18)

            SaviaGlassCapsule(horizontalPadding: SaviaSpacing.sm, verticalPadding: 6) {
                HStack(spacing: SaviaSpacing.sm) {
                    Button {
                        store.send(.composerPlusTapped)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .frame(width: 34, height: 34)
                            .background(SaviaColors.surfaceRecessed, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(strings.chatQuickCareAccessibility)

                    PhotosPicker(selection: $composerPhotoItem, matching: .images) {
                        ComposerCameraBadge()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(strings.chatAttachPhotoAccessibility)

                    TextField(strings.chatComposerPlaceholder, text: $store.composerText)
                        .font(SaviaTypography.uiBody)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .submitLabel(.send)
                        .onSubmit {
                            if canSend {
                                store.send(.sendMessageTapped)
                            }
                        }

                    Button {
                        store.send(.sendMessageTapped)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 34, height: 34)
                            .background(
                                canSend ? SaviaColors.sagePrimary : SaviaColors.inkTertiary.opacity(0.45),
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .accessibilityLabel(strings.chatSendAccessibility)
                }
            }
            .padding(.horizontal, SaviaSpacing.lg)
            .padding(.top, 2)
            .padding(.bottom, store.isShowingBackButton ? SaviaSpacing.md : SaviaSpacing.splitBarBottomInset)
            .background(SaviaColors.canvasCeramic.ignoresSafeArea(edges: .bottom))
        }
    }
}

private struct ComposerCameraBadge: View {
    var body: some View {
        Image(systemName: "camera")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(SaviaColors.inkSecondary)
            .frame(width: 34, height: 34)
            .background(SaviaColors.surfaceRecessed, in: Circle())
    }
}
