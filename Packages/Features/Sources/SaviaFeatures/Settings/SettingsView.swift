import AuthenticationServices
import ComposableArchitecture
import CoreDomain
import CoreSync
import DesignSystem
import SwiftUI

public struct SettingsView: View {
    @Bindable var store: StoreOf<SettingsFeature>
    @State var reminderDraftDate: Date = Self.dateFromHHMM("08:30")
    @State var quietStartDraftDate: Date = Self.dateFromHHMM("22:00")
    @State var quietEndDraftDate: Date = Self.dateFromHHMM("08:00")

    public init(store: StoreOf<SettingsFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.language)
        List {
            if let statusMessage = store.statusMessage {
                Section {
                    Text(statusMessage)
                        .font(SaviaTypography.secondary)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .listRowBackground(SaviaColors.surfaceCard)
                }
            }

            accountSection(strings: strings)
            preferencesSection(strings: strings)

            if store.flags.aiPaywallEnabled {
                membershipSection(strings: strings)
            }

            yourDataSection(strings: strings)
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .scrollContentBackground(.hidden)
        .saviaSoftScrollEdge(for: .bottom)
        .safeAreaPadding(.bottom, SaviaSpacing.splitBarBottomInset)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
        .navigationTitle(strings.settingsTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .task {
            store.send(.onAppear)
        }
        .sheet(item: $store.scope(state: \.languagePicker, action: \.languagePicker)) { pickerStore in
            LanguagePickerView(store: pickerStore)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $store.isShowingRemindersSheet) {
            reminderTimeSheet(strings: strings)
                .presentationDetents([.height(320)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $store.isShowingQuietHoursSheet) {
            quietHoursSheet(strings: strings)
                .presentationDetents([.height(340)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $store.isShowingUnitsSheet) {
            unitsSheet(strings: strings)
                .presentationDetents([.height(260)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $store.isShowingExportSheet) {
            exportJournalSheet(strings: strings)
                .presentationDetents([.height(320)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $store.isShowingDeleteConfirmation) {
            deleteAccountSheet(strings: strings)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            strings.settingsSignOutConfirmTitle,
            isPresented: $store.isShowingSignOutConfirmation,
            titleVisibility: .visible
        ) {
            Button(strings.settingsSignOut, role: .destructive) {
                store.send(.signOutTapped)
            }
            Button(strings.cancelButton, role: .cancel) {
                store.send(.dismissSheets)
            }
        } message: {
            Text(strings.settingsSignOutConfirmBody)
        }
        .sheet(isPresented: $store.isShowingUpgradeSheet) {
            upgradeSheet(strings: strings)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $store.activeLegalDocument) { doc in
            legalDocumentSheet(doc: doc, strings: strings)
                .presentationDetents([.height(280)])
                .presentationDragIndicator(.visible)
        }
        #if DEBUG
        .sheet(isPresented: $store.isShowingDebugDiagnostics) {
            SettingsDebugSheetView(flags: store.flags) {
                store.send(.dismissSheets)
            }
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        #endif
    }

    private func accountSection(strings: SaviaStrings) -> some View {
        let displayTitle = store.accountDisplayName ?? strings.settingsAppleAccountFallback
        let initials = monogramInitials(from: displayTitle)

        return Section {
            if store.isSignedIn {
                Button {
                    store.send(.signOutRowTapped)
                } label: {
                    HStack(spacing: SaviaSpacing.md) {
                        Text(initials)
                            .font(SaviaTypography.rowTitle)
                            .foregroundStyle(SaviaColors.inkPrimary)
                            .frame(width: 44, height: 44)
                            .background(SaviaColors.userBubble, in: Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayTitle)
                                .font(SaviaTypography.rowTitle)
                                .foregroundStyle(SaviaColors.inkPrimary)
                            Text(strings.settingsSignedInSubtitle)
                                .font(SaviaTypography.captionTabular)
                                .foregroundStyle(SaviaColors.inkSecondary)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(SaviaColors.inkTertiary)
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .listRowBackground(SaviaColors.surfaceCard)
            } else {
                SignInWithAppleButton(.signIn) { request in
                    request.requestedScopes = [.fullName]
                } onCompletion: { result in
                    handleAppleSignInResult(result)
                }
                .signInWithAppleButtonStyle(.black)
                .frame(height: 50)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
            }
        } header: {
            Text(strings.settingsSectionAccount)
        } footer: {
            if !store.isSignedIn {
                Text(strings.settingsSignInSubtitle)
                    .foregroundStyle(SaviaColors.inkTertiary)
            }
        }
    }

    private func preferencesSection(strings: SaviaStrings) -> some View {
        let reminderSummary = strings.formatHHMM(store.reminderTimeHHMM)
        let quietSummary = "\(strings.formatHHMM(store.quietHoursStartHHMM))–\(strings.formatHHMM(store.quietHoursEndHHMM))"

        return Section(strings.settingsSectionPreferences) {
            preferenceRow(
                icon: "globe",
                squircleColor: SaviaColors.waterPrimary,
                title: strings.settingsLanguage,
                value: store.language.nativeName
            ) {
                store.send(.languageRowTapped)
            }

            preferenceRow(
                icon: "bell.fill",
                squircleColor: SaviaColors.sagePrimary,
                title: strings.settingsReminders,
                value: reminderSummary
            ) {
                reminderDraftDate = Self.dateFromHHMM(store.reminderTimeHHMM)
                store.send(.remindersRowTapped)
            }

            preferenceRow(
                icon: "moon.fill",
                squircleColor: SaviaColors.inkSecondary,
                title: strings.settingsQuietHours,
                value: quietSummary
            ) {
                quietStartDraftDate = Self.dateFromHHMM(store.quietHoursStartHHMM)
                quietEndDraftDate = Self.dateFromHHMM(store.quietHoursEndHHMM)
                store.send(.quietHoursRowTapped)
            }

            preferenceRow(
                icon: "ruler",
                squircleColor: SaviaColors.ochrePrimary,
                title: strings.settingsUnits,
                value: store.unit.displayName(in: store.language)
            ) {
                store.send(.unitsRowTapped)
            }
        }
    }

    private func membershipSection(strings: SaviaStrings) -> some View {
        Section(strings.settingsSectionMembership) {
            preferenceRow(
                icon: "leaf.fill",
                squircleColor: SaviaColors.sagePrimary,
                title: store.entitlement.isProActive
                    ? strings.settingsManageSubscription
                    : strings.settingsUpgradeTitle,
                value: nil
            ) {
                store.send(.upgradeRowTapped)
            }

            Button {
                store.send(.restorePurchasesTapped)
            } label: {
                Text(strings.settingsRestorePurchases)
                    .font(SaviaTypography.chatBody)
                    .foregroundStyle(SaviaColors.sageText)
            }
            .listRowBackground(SaviaColors.surfaceCard)
        }
    }

    private func yourDataSection(strings: SaviaStrings) -> some View {
        Section {
            Button {
                store.send(.exportJournalRowTapped)
            } label: {
                HStack {
                    Text(strings.settingsExportJournal)
                        .font(SaviaTypography.chatBody)
                        .foregroundStyle(SaviaColors.inkPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SaviaColors.inkTertiary)
                }
            }
            .buttonStyle(.plain)
            .listRowBackground(SaviaColors.surfaceCard)

            Button(role: .destructive) {
                store.send(.deleteAccountRowTapped)
            } label: {
                Text(store.isSignedIn ? strings.settingsDeleteAccount : strings.settingsDeleteAllData)
                    .font(SaviaTypography.chatBody)
                    .foregroundStyle(SaviaColors.terracottaText)
            }
            .listRowBackground(SaviaColors.surfaceCard)
        } header: {
            Text(strings.settingsSectionYourData)
        } footer: {
            HStack(spacing: SaviaSpacing.sm) {
                Text(strings.settingsAboutVersion)
                    .onLongPressGesture {
                        #if DEBUG
                        store.send(.openDebugDiagnosticsTapped)
                        #endif
                    }
                Text("·")
                Button(strings.settingsPrivacy) {
                    store.send(.privacyTapped)
                }
                .buttonStyle(.plain)
                Text("·")
                Button(strings.settingsTerms) {
                    store.send(.termsTapped)
                }
                .buttonStyle(.plain)
            }
            .font(SaviaTypography.captionTabular)
            .foregroundStyle(SaviaColors.inkSecondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, SaviaSpacing.lg)
            .padding(.bottom, SaviaSpacing.xxl)
        }
    }

    private func preferenceRow(
        icon: String,
        squircleColor: Color,
        title: String,
        value: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: SaviaSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(squircleColor)
                        .frame(width: 29, height: 29)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                }

                Text(title)
                    .font(SaviaTypography.chatBody)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if let value {
                    Text(value)
                        .font(SaviaTypography.chatBody)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .saviaTabularNumerals()
                        .lineLimit(1)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SaviaColors.inkTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(SaviaColors.surfaceCard)
    }

    private func handleAppleSignInResult(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let payload = AppleSignInCredentialPayload(credential: credential) else {
                store.send(.appleSignInFailed(.unauthorized))
                return
            }
            let formattedName: String? = credential.fullName.flatMap { components in
                let formatted = PersonNameComponentsFormatter().string(from: components)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return formatted.isEmpty ? nil : formatted
            }
            store.send(.appleCredentialReceived(payload, displayName: formattedName))
        case .failure:
            if !store.isLiveAPIMode {
                store.send(.signInWithAppleTapped)
            } else {
                store.send(.appleSignInFailed(.unauthorized))
            }
        }
    }

    private func monogramInitials(from name: String) -> String {
        let parts = name
            .split(whereSeparator: { $0.isWhitespace })
            .prefix(2)
            .compactMap { $0.first.map { String($0).uppercased() } }
        return parts.isEmpty ? "S" : parts.joined()
    }

    static func dateFromHHMM(_ hhmm: String) -> Date {
        let parts = hhmm.split(separator: ":")
        var comps = DateComponents()
        comps.hour = parts.count == 2 ? (Int(parts[0]) ?? 8) : 8
        comps.minute = parts.count == 2 ? (Int(parts[1]) ?? 30) : 30
        return Calendar.current.date(from: comps) ?? Date()
    }

    static func hhmmFromDate(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 8, comps.minute ?? 30)
    }
}
