import ComposableArchitecture
import CoreDomain
import DesignSystem
import Sharing
import SwiftUI

@Reducer
public struct LanguagePickerFeature: Sendable {
    @ObservableState
    public struct State: Equatable {
        @Shared(.appStorage(AppGroupConstants.appLanguageKey)) public var selectedLanguage: AppLanguage = .en
        public var searchQuery: String = ""

        public init(searchQuery: String = "") {
            self.searchQuery = searchQuery
        }

        public var filteredLanguages: [AppLanguage] {
            AppLanguage.search(searchQuery, viewerLanguage: selectedLanguage)
        }
    }

    public enum Action: BindableAction, Equatable, Sendable {
        case binding(BindingAction<State>)
        case selectLanguage(AppLanguage)
        case closeTapped
        case delegate(Delegate)

        @CasePathable
        public enum Delegate: Equatable, Sendable {
            case languageChanged(AppLanguage)
            case dismiss
        }
    }

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none

            case let .selectLanguage(language):
                state.$selectedLanguage.withLock { $0 = language }
                return .send(.delegate(.languageChanged(language)))

            case .closeTapped:
                return .send(.delegate(.dismiss))

            case .delegate:
                return .none
            }
        }
    }
}

/// Native iOS 26 searchable Language Picker Sheet using `NavigationStack`, `List`, and `.searchable`.
/// Scales cleanly from 2 languages to 30+ languages without segmented toggle buttons.
public struct LanguagePickerView: View {
    @Bindable var store: StoreOf<LanguagePickerFeature>
    @State private var selectionTrigger: Int = 0

    public init(store: StoreOf<LanguagePickerFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.selectedLanguage)

        NavigationStack {
            List {
                Section {
                    if store.filteredLanguages.isEmpty {
                        Text(strings.languageEmptySearchTitle)
                            .font(SaviaTypography.secondary)
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .listRowBackground(SaviaColors.surfaceCard)
                    } else {
                        ForEach(store.filteredLanguages) { lang in
                            languageRow(lang: lang)
                        }
                    }
                } footer: {
                    Text(strings.languageInstantNote)
                        .foregroundStyle(SaviaColors.inkSecondary)
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .contentMargins(.top, 4, for: .scrollContent)
            #endif
            .scrollContentBackground(.hidden)
            .background(SaviaColors.canvasCeramic.ignoresSafeArea())
            .navigationTitle(strings.languageSheetTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $store.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: strings.languageSearchPlaceholder
            )
            #else
            .searchable(text: $store.searchQuery, prompt: strings.languageSearchPlaceholder)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) {
                        store.send(.closeTapped)
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selectionTrigger)
    }

    private func languageRow(lang: AppLanguage) -> some View {
        let localized = lang.localizedName(in: store.selectedLanguage)
        let showsSubtitle = localized.caseInsensitiveCompare(lang.nativeName) != .orderedSame

        return Button {
            selectionTrigger += 1
            store.send(.selectLanguage(lang))
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.nativeName)
                        .font(SaviaTypography.chatBody)
                        .foregroundStyle(SaviaColors.inkPrimary)
                    if showsSubtitle {
                        Text(localized)
                            .font(SaviaTypography.secondary)
                            .foregroundStyle(SaviaColors.inkSecondary)
                    }
                }

                Spacer()

                if lang == store.selectedLanguage {
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(SaviaColors.sageText)
                }
            }
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(SaviaColors.surfaceCard)
    }
}
