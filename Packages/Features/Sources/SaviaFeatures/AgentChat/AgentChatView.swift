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

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    contextHeader(strings: strings)
                        .frame(maxWidth: .infinity)
                        .padding(.top, SaviaSpacing.lg)
                        .padding(.bottom, SaviaSpacing.xxl)

                    if store.hasPendingOfflineSync {
                        offlineStatusLine(strings: strings)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, SaviaSpacing.md)
                    }

                    if store.items.isEmpty {
                        emptyChatPrompts(strings: strings)
                    } else {
                        timelineItemsView(strings: strings)
                    }

                    if store.inFlightRunID != nil {
                        thinkingIndicator(strings: strings)
                            .padding(.top, SaviaSpacing.md)
                    }

                    if let retry = store.pendingRetry {
                        errorRetryBanner(retry: retry, strings: strings)
                            .padding(.top, SaviaSpacing.md)
                    }
                }
                .padding(.horizontal, SaviaSpacing.screenMargin)
                .padding(.bottom, SaviaSpacing.lg)
            }
            .defaultScrollAnchor(.bottom)
            .saviaSoftScrollEdge(for: .top)
            .saviaSoftScrollEdge(for: .bottom)
            .background(SaviaColors.canvasCeramic.ignoresSafeArea())
            .safeAreaBar(edge: .bottom) {
                composerBar(strings: strings)
            }
            .onChange(of: store.items.count) { _, _ in
                if let lastId = store.items.last?.id {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
        }
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(SaviaColors.canvasCeramic, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        #endif
        .toolbar {
            if store.isShowingBackButton {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.send(.backTapped)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(SaviaColors.inkPrimary)
                    }
                }
            }

            ToolbarItem(placement: .principal) {
                scopeMenuHeader(strings: strings)
            }

            if store.currentPlant != nil || store.currentRoom != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        store.send(.openJournalTapped)
                    } label: {
                        Image(systemName: "book")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(SaviaColors.inkPrimary)
                    }
                    .accessibilityLabel(strings.journalLink)
                }
            }
        }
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

    private func scopeMenuHeader(strings: SaviaStrings) -> some View {
        let title = scopeTitle(strings: strings)
        return Menu {
            Button {
                store.send(.selectScope(.wholeHome))
            } label: {
                Label(strings.chatWholeHomeScope, systemImage: "house")
            }

            if !store.availableRooms.isEmpty {
                Section(strings.chatMenuRoomsHeader) {
                    ForEach(store.availableRooms) { room in
                        Button {
                            store.send(.selectScope(.wholeRoom(room)))
                        } label: {
                            Text(strings.localizedRoomName(room.name))
                        }
                    }
                }
            }

            if !store.availablePlants.isEmpty {
                Section(strings.chatMenuPlantsHeader) {
                    ForEach(store.availablePlants) { plant in
                        Button {
                            store.send(.selectScope(.singlePlant(plant)))
                        } label: {
                            Text(plant.nickname)
                        }
                    }
                }
            }
        } label: {
            SaviaGlassCapsule(horizontalPadding: 12, verticalPadding: 6, isInteractive: true) {
                HStack(spacing: 8) {
                    scopeAvatar(size: 26)
                    Text(title)
                        .font(SaviaTypography.rowTitle)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SaviaColors.inkSecondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func contextHeader(strings: SaviaStrings) -> some View {
        let title = scopeTitle(strings: strings)
        let subtitle: String = {
            switch store.conversationScope {
            case .singlePlant:
                return strings.chatContextMemoryLine(waterings: 8, photos: 3)
            case let .wholeRoom(room):
                let count = store.availablePlants.filter { $0.roomId == room.id }.count
                return "\(strings.plantCount(count)) · \(strings.chatAllPlantsSubtitle)"
            case .wholeHome, nil:
                return strings.plantCount(store.availablePlants.count)
            }
        }()

        return VStack(spacing: SaviaSpacing.sm) {
            scopeAvatar(size: 72)

            Text(title)
                .font(SaviaTypography.editorialHeadline)
                .foregroundStyle(SaviaColors.inkPrimary)

            Text(subtitle)
                .font(SaviaTypography.captionTabular)
                .foregroundStyle(SaviaColors.inkTertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, SaviaSpacing.xl)
        }
    }

    @ViewBuilder
    private func scopeAvatar(size: CGFloat) -> some View {
        Group {
            if let plant = store.currentPlant {
                let thumb = plant.primaryPhotoId.flatMap { store.thumbnailsByPhotoId[$0] }
                SaviaPhoto(plant: plant, imageData: thumb, cornerRadius: size / 2, showsBorder: true, tightCrop: true)
            } else if let room = store.currentRoom {
                SaviaPhoto(roomName: room.name, cornerRadius: size / 2, showsBorder: true)
            } else {
                SaviaPhoto(bundled: .plantMonstera, cornerRadius: size / 2, showsBorder: true, tightCrop: true)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private func scopeTitle(strings: SaviaStrings) -> String {
        switch store.conversationScope {
        case let .singlePlant(plant):
            return plant.nickname
        case let .wholeRoom(room):
            return strings.localizedRoomName(room.name)
        case .wholeHome:
            return strings.chatWholeHomeScope
        case nil:
            return strings.chatDefaultTitle
        }
    }

    private func timelineItemsView(strings: SaviaStrings) -> some View {
        let items = Array(store.items)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                let topSpacing: CGFloat = {
                    guard idx > 0 else { return 0 }
                    return sameSender(items[idx - 1].kind, item.kind) ? 8 : 20
                }()
                timelineRow(item: item, strings: strings)
                    .padding(.top, topSpacing)
                    .id(item.id)
            }
        }
    }

    private func sameSender(_ lhs: ChatTimelineItem.Kind, _ rhs: ChatTimelineItem.Kind) -> Bool {
        switch (lhs, rhs) {
        case (.assistantMessage, .assistantMessage): return true
        case (.userMessage, .userMessage),
             (.userPhoto, .userMessage),
             (.userMessage, .userPhoto),
             (.userPhoto, .userPhoto): return true
        default: return false
        }
    }

    private func offlineStatusLine(strings: SaviaStrings) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 12))
                .foregroundStyle(SaviaColors.ochreText)
            Text(strings.offlineBannerCaption)
                .font(SaviaTypography.captionTabular)
                .foregroundStyle(SaviaColors.inkSecondary)
        }
    }

    private func emptyChatPrompts(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(strings.chatEmptyPromptTitle)
                .font(SaviaTypography.editorialHeadline)
                .foregroundStyle(SaviaColors.inkPrimary)
            Text(strings.chatEmptyPromptSubtitle)
                .font(SaviaTypography.chatBody)
                .foregroundStyle(SaviaColors.inkSecondary)
                .lineSpacing(3)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SaviaSpacing.sm) {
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
                .font(.system(.subheadline, weight: .medium))
                .foregroundStyle(SaviaColors.inkPrimary)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(SaviaColors.surfaceCard, in: Capsule())
                .overlay(Capsule().strokeBorder(SaviaColors.borderDivider, lineWidth: 0.5))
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
                Spacer(minLength: 72)
                Text(text)
                    .font(SaviaTypography.chatBody)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        SaviaColors.userBubble,
                        in: RoundedRectangle(cornerRadius: SaviaRadius.chatBubble, style: .continuous)
                    )
            }

        case let .userPhoto(photoId, imageData, caption):
            userPhotoBubble(photoId: photoId, imageData: imageData, caption: caption)

        case let .loggedWhisper(summaryText, quietChange, isOfflineQueued):
            Button {
                if let quietChange, !quietChange.isUndone {
                    store.send(.quietChangeTapped(quietChange))
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isOfflineQueued ? "icloud.and.arrow.up" : "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isOfflineQueued ? SaviaColors.ochrePrimary : SaviaColors.sagePrimary)
                    Text("\(summaryText) · \(strings.chatTodayLabel), \(strings.formatTime(item.timestamp))")
                        .font(SaviaTypography.captionTabular)
                        .foregroundStyle(SaviaColors.inkSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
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
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(text)
                .font(SaviaTypography.chatBody)
                .foregroundStyle(SaviaColors.inkPrimary)
                .lineSpacing(3)
                .saviaTabularNumerals()
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, 24)

            if !quickChips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(quickChips.prefix(2)) { chip in
                            quickChipButton(chip: chip)
                        }
                    }
                    .padding(.horizontal, SaviaSpacing.screenMargin)
                    .padding(.vertical, 1)
                }
                .padding(.horizontal, -SaviaSpacing.screenMargin)
            }

            ForEach(quietChanges) { change in
                quietChangeLine(change: change, strings: strings)
            }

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
}

extension AgentChatView {
    func userPhotoBubble(photoId: String, imageData: Data?, caption: String?) -> some View {
        let resolvedData = imageData ?? store.thumbnailsByPhotoId[photoId]
        let bundledFallback: SaviaBundledPhoto? = {
            if photoId == SaviaBundledPhoto.chatMonsteraNewleaf.rawValue {
                return .chatMonsteraNewleaf
            }
            if let plant = store.currentPlant {
                return SaviaBundledPhoto.forPlant(plant)
            }
            return .chatMonsteraNewleaf
        }()

        return VStack(alignment: .trailing, spacing: SaviaSpacing.sm) {
            HStack {
                Spacer(minLength: 48)
                SaviaPhoto(
                    imageData: resolvedData,
                    fallback: bundledFallback,
                    cornerRadius: SaviaRadius.lg,
                    showsBorder: true
                )
                .frame(width: 240, height: 300)
            }

            if let caption, !caption.isEmpty {
                HStack {
                    Spacer(minLength: 72)
                    Text(caption)
                        .font(SaviaTypography.chatBody)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            SaviaColors.userBubble,
                            in: RoundedRectangle(cornerRadius: SaviaRadius.chatBubble, style: .continuous)
                        )
                }
            }
        }
    }

    func quickChipButton(chip: ActionChip) -> some View {
        let isWater = chip.kind == .logWater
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
                    .font(.system(.subheadline, weight: .medium))
                    .saviaTabularNumerals()
                    .lineLimit(1)
            }
            .foregroundStyle(isWater ? Color.white : SaviaColors.inkPrimary)
            .padding(.horizontal, 11)
            .frame(height: 36)
            .background(
                isWater ? SaviaColors.waterPrimary : SaviaColors.surfaceCard,
                in: Capsule()
            )
            .overlay {
                if !isWater {
                    Capsule()
                        .strokeBorder(SaviaColors.borderDivider, lineWidth: 0.5)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(store.inFlightRunID != nil)
    }

    func quietChangeLine(change: QuietChangeReference, strings: SaviaStrings) -> some View {
        Button {
            if !change.isUndone {
                store.send(.quietChangeTapped(change))
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(change.isUndone ? SaviaColors.inkTertiary : SaviaColors.sagePrimary)
                Text(change.isUndone ? strings.chatRemovedNotice : sanitizeQuietChangeSummary(change.summaryText))
                    .font(SaviaTypography.captionTabular)
                    .foregroundStyle(SaviaColors.inkSecondary)
                    .strikethrough(change.isUndone)
                if !change.isUndone {
                    Text("· \(strings.chatChangeLink)")
                        .font(SaviaTypography.captionTabular)
                        .foregroundStyle(SaviaColors.sageText)
                }
            }
        }
        .buttonStyle(.plain)
    }

    func thinkingIndicator(strings: SaviaStrings) -> some View {
        HStack(spacing: SaviaSpacing.sm) {
            ProgressView()
                .controlSize(.small)
                .tint(SaviaColors.sagePrimary)
            Text(strings.chatThinkingNote)
                .font(SaviaTypography.captionTabular)
                .foregroundStyle(SaviaColors.inkSecondary)
            Spacer()
        }
    }

    func errorRetryBanner(retry: PendingChatRetry, strings: SaviaStrings) -> some View {
        HStack(spacing: SaviaSpacing.sm) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(SaviaColors.terracottaText)
            Text(retry.errorMessage)
                .font(SaviaTypography.secondary)
                .foregroundStyle(SaviaColors.inkPrimary)
            Spacer()
            if !retry.message.isEmpty || !retry.attachedPhotoIds.isEmpty {
                Button {
                    store.send(.retryTapped)
                } label: {
                    Text(strings.chatRetryButton)
                        .font(SaviaTypography.uiButton)
                        .foregroundStyle(SaviaColors.terracottaText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, SaviaSpacing.sm)
    }

    func composerBar(strings: SaviaStrings) -> some View {
        let trimmed = store.composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasText = !trimmed.isEmpty
        let canSend = hasText && store.inFlightRunID == nil

        return SaviaGlassCapsule(horizontalPadding: 14, verticalPadding: 0, isInteractive: true) {
            HStack(spacing: SaviaSpacing.md) {
                Button {
                    store.send(.composerPlusTapped)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(strings.chatQuickCareAccessibility)

                TextField(
                    "",
                    text: $store.composerText,
                    prompt: Text(strings.chatComposerPlaceholder).foregroundStyle(SaviaColors.inkSecondary)
                )
                    .font(SaviaTypography.chatBody)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .submitLabel(.send)
                    .onSubmit {
                        if canSend {
                            store.send(.sendMessageTapped)
                        }
                    }

                if hasText {
                    Button {
                        store.send(.sendMessageTapped)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 32, height: 32)
                            .background(SaviaColors.sagePrimary, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .accessibilityLabel(strings.chatSendAccessibility)
                } else {
                    PhotosPicker(selection: $composerPhotoItem, matching: .images) {
                        Image(systemName: "camera")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .frame(width: 32, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(strings.chatAttachPhotoAccessibility)
                }
            }
        }
        .frame(height: 52)
        .padding(.horizontal, SaviaSpacing.screenMargin)
        .padding(.bottom, store.isShowingBackButton ? SaviaSpacing.sm : 74)
    }
}
