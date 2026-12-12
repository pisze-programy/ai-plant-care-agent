import ComposableArchitecture
import CoreDomain
import DesignSystem
import SwiftUI

public struct AppView: View {
    @Bindable var store: StoreOf<AppFeature>
    @Namespace private var glassNamespace
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(store: StoreOf<AppFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.language)
        let hideFloatingBar = store.isShowingPushedDetail

        ZStack(alignment: .bottom) {
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !hideFloatingBar {
                splitBottomBar(strings: strings)
                    .padding(.horizontal, SaviaSpacing.screenMargin)
                    .padding(.bottom, SaviaSpacing.xs)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
        .tint(SaviaColors.sagePrimary)
        .environment(\.locale, store.language.locale)
        .task {
            SaviaNavigationAppearance.configureSerifLargeTitles()
            store.send(.task)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                store.send(.sceneBecameActive)
            }
        }
        .onOpenURL { url in
            store.send(.handleDeepLink(url))
        }
        #if os(iOS)
        .fullScreenCover(item: $store.scope(state: \.cameraOnboarding, action: \.cameraOnboarding)) { cameraStore in
            CameraOnboardingView(store: cameraStore)
                .environment(\.locale, store.language.locale)
        }
        #else
        .sheet(item: $store.scope(state: \.cameraOnboarding, action: \.cameraOnboarding)) { cameraStore in
            CameraOnboardingView(store: cameraStore)
                .environment(\.locale, store.language.locale)
        }
        #endif
    }

    @ViewBuilder
    private var tabContent: some View {
        switch store.selectedTab {
        case .plants:
            NavigationStack(path: $store.scope(state: \.plantsPath, action: \.plantsPath)) {
                RoomsFeedView(store: store.scope(state: \.roomsFeed, action: \.roomsFeed))
            } destination: { destinationStore in
                detailDestination(store: destinationStore)
            }

        case .chat:
            NavigationStack(path: $store.scope(state: \.chatPath, action: \.chatPath)) {
                AgentChatView(store: store.scope(state: \.agentChat, action: \.agentChat))
            } destination: { destinationStore in
                detailDestination(store: destinationStore)
            }

        case .settings:
            NavigationStack {
                SettingsView(store: store.scope(state: \.settings, action: \.settings))
            }
        }
    }

    @ViewBuilder
    private func detailDestination(store destinationStore: StoreOf<AppFeature.DetailPath>) -> some View {
        switch destinationStore.case {
        case let .plantDetail(detailStore):
            PlantDetailView(store: detailStore)
        case let .roomDetail(roomStore):
            RoomJournalView(store: roomStore)
        case let .plantChat(chatStore):
            AgentChatView(store: chatStore)
        }
    }

    private func splitBottomBar(strings: SaviaStrings) -> some View {
        SaviaFloatingBar(spacing: SaviaSpacing.md) {
            tabCapsule(strings: strings)
                .saviaGlassMorphID("tabBar", in: glassNamespace)

            Button {
                store.send(.cameraOrbTapped)
            } label: {
                SaviaGlassCircle(
                    diameter: 62,
                    tint: SaviaColors.sagePrimary,
                    isInteractive: true
                ) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Color.white)
                }
            }
            .buttonStyle(.plain)
            .saviaGlassMorphID("cameraOrb", in: glassNamespace)
            .accessibilityLabel(strings.cameraAddAccessibility)
        }
    }

    private func tabCapsule(strings: SaviaStrings) -> some View {
        SaviaGlassCapsule(horizontalPadding: 5, verticalPadding: 5, isInteractive: true) {
            HStack(spacing: 2) {
                tabButton(
                    tab: .plants,
                    title: strings.tabPlants,
                    icon: "leaf",
                    selectedIcon: "leaf.fill"
                )
                tabButton(
                    tab: .chat,
                    title: strings.tabChat,
                    icon: "bubble.left",
                    selectedIcon: "bubble.left.fill"
                )
                tabButton(
                    tab: .settings,
                    title: strings.tabSettings,
                    icon: "gearshape",
                    selectedIcon: "gearshape.fill"
                )
            }
        }
        .frame(height: 62)
    }

    private func tabButton(
        tab: AppFeature.Tab,
        title: String,
        icon: String,
        selectedIcon: String
    ) -> some View {
        let isSelected = store.selectedTab == tab
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                store.send(.tabSelected(tab))
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: isSelected ? selectedIcon : icon)
                    .font(.system(size: 21, weight: .medium))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
            }
            .foregroundStyle(isSelected ? SaviaColors.sagePrimary : SaviaColors.inkSecondary)
            .frame(minWidth: 72, maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 6)
            .background {
                if isSelected {
                    selectedTabLens
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var selectedTabLens: some View {
        if reduceTransparency {
            Capsule()
                .fill(SaviaColors.surfaceRecessed)
        } else {
            Capsule()
                .fill(Color.white.opacity(0.45))
                .glassEffect(.regular, in: .capsule)
                .glassEffectID("tabLens", in: glassNamespace)
        }
    }
}
