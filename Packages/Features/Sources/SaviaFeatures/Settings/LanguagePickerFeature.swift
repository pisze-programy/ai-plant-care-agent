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

/// Native iOS 26 searchable Liquid Glass Language Picker Sheet (`07-language-sheet.png`).
/// Scales cleanly from 2 languages to 30+ languages without segmented toggle buttons.
public struct LanguagePickerView: View {
    @Bindable var store: StoreOf<LanguagePickerFeature>

    public init(store: StoreOf<LanguagePickerFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.selectedLanguage)
        VStack(alignment: .leading, spacing: SaviaSpacing.lg) {
            HStack {
                Text(strings.languageSheetTitle)
                    .font(SaviaTypography.displaySheetTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)
                Spacer()
                Button {
                    store.send(.closeTapped)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .frame(width: 32, height: 32)
                        .background(SaviaColors.surfaceRecessed, in: Circle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: SaviaSpacing.sm) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(SaviaColors.inkTertiary)
                TextField(strings.languageSearchPlaceholder, text: $store.searchQuery)
                    .font(SaviaTypography.uiBody)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .autocorrectionDisabled()
                if !store.searchQuery.isEmpty {
                    Button {
                        store.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(SaviaColors.inkTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(SaviaColors.surfaceRecessed, in: Capsule())

            ScrollView {
                SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.sm) {
                    if store.filteredLanguages.isEmpty {
                        Text(strings.languageEmptySearchTitle)
                            .font(SaviaTypography.uiBody)
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, SaviaSpacing.lg)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(store.filteredLanguages) { lang in
                                Button {
                                    store.send(.selectLanguage(lang))
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(lang.nativeName)
                                                .font(SaviaTypography.uiButton)
                                                .foregroundStyle(SaviaColors.inkPrimary)
                                            Text(lang.localizedName(in: store.selectedLanguage))
                                                .font(SaviaTypography.uiCaption)
                                                .foregroundStyle(SaviaColors.inkSecondary)
                                        }
                                        Spacer()
                                        if lang == store.selectedLanguage {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 20))
                                                .foregroundStyle(SaviaColors.sagePrimary)
                                        }
                                    }
                                    .padding(.horizontal, SaviaSpacing.md)
                                    .padding(.vertical, 12)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if lang.id != store.filteredLanguages.last?.id {
                                    Divider()
                                        .overlay(SaviaColors.borderDivider)
                                        .padding(.horizontal, SaviaSpacing.md)
                                }
                            }
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)

            Text(strings.languageInstantNote)
                .font(SaviaTypography.uiCaption)
                .foregroundStyle(SaviaColors.inkSecondary)

            Spacer(minLength: 0)

            Text(strings.languageGrowthNote)
                .font(SaviaTypography.uiCaption)
                .foregroundStyle(SaviaColors.inkTertiary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(SaviaSpacing.xl)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
    }
}
