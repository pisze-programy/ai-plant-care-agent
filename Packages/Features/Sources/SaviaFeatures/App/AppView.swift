import ComposableArchitecture
import CoreDomain
import DesignSystem
import SwiftUI

public struct AppView: View {
    @Bindable var store: StoreOf<AppFeature>
    @Namespace private var glassNamespace
    @Environment(\.scenePhase) private var scenePhase

    public init(store: StoreOf<AppFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.language)
        let hideFloatingBar = store.selectedTab == .chat && store.agentChat.isShowingBackButton

        ZStack(alignment: .bottom) {
            Group {
                switch store.selectedTab {
                case .plants:
                    RoomsFeedView(store: store.scope(state: \.roomsFeed, action: \.roomsFeed))
                case .chat:
                    AgentChatView(store: store.scope(state: \.agentChat, action: \.agentChat))
                case .settings:
                    SettingsView(store: store.scope(state: \.settings, action: \.settings))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !hideFloatingBar {
                splitBottomBar(strings: strings)
                    .padding(.horizontal, SaviaSpacing.xl)
                    .padding(.bottom, SaviaSpacing.sm)
            }
        }
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
        .environment(\.locale, store.language.locale)
        .task {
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
        .fullScreenCover(item: $store.scope(state: \.roomJournal, action: \.roomJournal)) { journalStore in
            RoomJournalView(store: journalStore)
                .environment(\.locale, store.language.locale)
        }
        #else
        .sheet(item: $store.scope(state: \.cameraOnboarding, action: \.cameraOnboarding)) { cameraStore in
            CameraOnboardingView(store: cameraStore)
                .environment(\.locale, store.language.locale)
        }
        .sheet(item: $store.scope(state: \.roomJournal, action: \.roomJournal)) { journalStore in
            RoomJournalView(store: journalStore)
                .environment(\.locale, store.language.locale)
        }
        #endif
    }

    private func splitBottomBar(strings: SaviaStrings) -> some View {
        SaviaFloatingBar(spacing: SaviaSpacing.md) {
            SaviaGlassCapsule(horizontalPadding: 6, verticalPadding: 6) {
                HStack(spacing: 4) {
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
            .saviaGlassMorphID("tabBar", in: glassNamespace)

            Button {
                store.send(.cameraOrbTapped)
            } label: {
                ZStack {
                    Circle()
                        .fill(SaviaColors.sagePrimary)
                        .frame(width: 56, height: 56)
                        .saviaFloatingShadow()
                    Image(systemName: "camera.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.white, SaviaColors.sagePrimary)
                        .offset(x: 13, y: -12)
                }
            }
            .buttonStyle(.plain)
            .saviaGlassMorphID("cameraOrb", in: glassNamespace)
            .accessibilityLabel(strings.cameraAddAccessibility)
        }
    }

    private func tabButton(
        tab: AppFeature.Tab,
        title: String,
        icon: String,
        selectedIcon: String
    ) -> some View {
        let isSelected = store.selectedTab == tab
        return Button {
            store.send(.tabSelected(tab))
        } label: {
            VStack(spacing: 3) {
                Image(systemName: isSelected ? selectedIcon : icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(SaviaTypography.uiPill)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .foregroundStyle(isSelected ? SaviaColors.waterPrimary : SaviaColors.inkSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(
                isSelected ? SaviaColors.waterTint : Color.clear,
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }
}
