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
        ScrollView {
            VStack(alignment: .leading, spacing: SaviaSpacing.xl) {
                Text(strings.settingsTitle)
                    .font(SaviaTypography.displayPageTitle)
                    .foregroundStyle(SaviaColors.inkPrimary)

                if let statusMessage = store.statusMessage {
                    Text(statusMessage)
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .padding(SaviaSpacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            SaviaColors.sageTint,
                            in: RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous)
                        )
                }

                accountSection(strings: strings)
                preferencesSection(strings: strings)

                if store.flags.aiPaywallEnabled {
                    membershipSection(strings: strings)
                }

                yourDataSection(strings: strings)
                aboutFooter(strings: strings)
            }
            .padding(.horizontal, SaviaSpacing.xl)
            .padding(.top, SaviaSpacing.md)
            .padding(.bottom, SaviaSpacing.splitBarBottomInset + SaviaSpacing.lg)
        }
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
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
                .presentationDetents([.height(310)])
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
        return VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
            sectionHeader(strings.settingsSectionAccount)
            SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.md) {
                if !store.isSignedIn && store.isLiveAPIMode {
                    VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                        Text(strings.settingsSignInSubtitle)
                            .font(SaviaTypography.uiCaption)
                            .foregroundStyle(SaviaColors.inkSecondary)

                        SignInWithAppleButton(.signIn) { request in
                            request.requestedScopes = [.fullName]
                        } onCompletion: { result in
                            handleAppleSignInResult(result)
                        }
                        .signInWithAppleButtonStyle(.black)
                        .frame(height: 46)
                        .clipShape(Capsule())
                    }
                } else {
                    Button {
                        if store.isSignedIn {
                            store.send(.signOutRowTapped)
                        } else {
                            store.send(.signInWithAppleTapped)
                        }
                    } label: {
                        HStack(spacing: SaviaSpacing.md) {
                            ZStack {
                                Circle()
                                    .fill(SaviaColors.inkPrimary)
                                    .frame(width: 40, height: 40)
                                Image(systemName: "apple.logo")
                                    .font(.system(size: 18))
                                    .foregroundStyle(Color.white)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.isSignedIn ? displayTitle : strings.settingsSignInTitle)
                                    .font(SaviaTypography.uiButton)
                                    .foregroundStyle(SaviaColors.inkPrimary)
                                Text(store.isSignedIn ? strings.settingsSignedInSubtitle : strings.settingsSignInSubtitle)
                                    .font(SaviaTypography.uiCaption)
                                    .foregroundStyle(SaviaColors.inkSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(SaviaColors.inkTertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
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
            store.send(.appleSignInFailed(.unauthorized))
        }
    }

    private func preferencesSection(strings: SaviaStrings) -> some View {
        let reminderSummary = "\(strings.settingsRemindersDailyPrefix) · \(strings.formatHHMM(store.reminderTimeHHMM))"
        let quietSummary = "\(strings.formatHHMM(store.quietHoursStartHHMM)) – \(strings.formatHHMM(store.quietHoursEndHHMM))"

        return VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
            sectionHeader(strings.settingsSectionPreferences)
            SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.sm) {
                VStack(spacing: 0) {
                    settingsRow(
                        icon: "globe",
                        iconColor: SaviaColors.waterPrimary,
                        iconBg: SaviaColors.waterTint,
                        title: strings.settingsLanguage,
                        trailingValue: store.language.nativeName
                    ) {
                        store.send(.languageRowTapped)
                    }

                    rowDivider

                    settingsRow(
                        icon: "bell.fill",
                        iconColor: SaviaColors.sagePrimary,
                        iconBg: SaviaColors.sageTint,
                        title: strings.settingsReminders,
                        trailingValue: reminderSummary
                    ) {
                        reminderDraftDate = Self.dateFromHHMM(store.reminderTimeHHMM)
                        store.send(.remindersRowTapped)
                    }

                    rowDivider

                    settingsRow(
                        icon: "moon.fill",
                        iconColor: SaviaColors.inkSecondary,
                        iconBg: SaviaColors.surfaceRecessed,
                        title: strings.settingsQuietHours,
                        trailingValue: quietSummary
                    ) {
                        quietStartDraftDate = Self.dateFromHHMM(store.quietHoursStartHHMM)
                        quietEndDraftDate = Self.dateFromHHMM(store.quietHoursEndHHMM)
                        store.send(.quietHoursRowTapped)
                    }

                    rowDivider

                    settingsRow(
                        icon: "ruler",
                        iconColor: SaviaColors.ochrePrimary,
                        iconBg: SaviaColors.ochreTint,
                        title: strings.settingsUnits,
                        trailingValue: store.unit.displayName(in: store.language)
                    ) {
                        store.send(.unitsRowTapped)
                    }
                }
            }
        }
    }

    private func membershipSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
            sectionHeader(strings.settingsSectionMembership)
            SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.sm) {
                VStack(spacing: 0) {
                    settingsRow(
                        icon: "leaf.circle.fill",
                        iconColor: SaviaColors.sagePrimary,
                        iconBg: SaviaColors.sageTint,
                        title: store.entitlement.isProActive
                            ? strings.settingsManageSubscription
                            : strings.settingsUpgradeTitle,
                        trailingValue: nil
                    ) {
                        store.send(.upgradeRowTapped)
                    }
                    rowDivider
                    settingsRow(
                        icon: "arrow.clockwise",
                        iconColor: SaviaColors.waterPrimary,
                        iconBg: SaviaColors.waterTint,
                        title: strings.settingsRestorePurchases,
                        trailingValue: nil
                    ) {
                        store.send(.restorePurchasesTapped)
                    }
                }
            }
        }
    }

    private func yourDataSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
            sectionHeader(strings.settingsSectionYourData)
            SaviaWhiteCard(cornerRadius: SaviaRadius.lg, padding: SaviaSpacing.sm) {
                VStack(spacing: 0) {
                    settingsRow(
                        icon: "square.and.arrow.down",
                        iconColor: SaviaColors.inkSecondary,
                        iconBg: SaviaColors.surfaceRecessed,
                        title: strings.settingsExportJournal,
                        trailingValue: nil
                    ) {
                        store.send(.exportJournalRowTapped)
                    }

                    rowDivider

                    settingsRow(
                        icon: "trash",
                        iconColor: SaviaColors.terracottaPrimary,
                        iconBg: SaviaColors.terracottaTint,
                        title: strings.settingsDeleteAccount,
                        titleColor: SaviaColors.terracottaPrimary,
                        trailingValue: nil
                    ) {
                        store.send(.deleteAccountRowTapped)
                    }
                }
            }
        }
    }

    private func aboutFooter(strings: SaviaStrings) -> some View {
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
        .font(SaviaTypography.uiCaption)
        .foregroundStyle(SaviaColors.inkTertiary)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, SaviaSpacing.sm)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(SaviaTypography.uiPill)
            .tracking(0.6)
            .foregroundStyle(SaviaColors.inkTertiary)
            .padding(.leading, 4)
    }

    private var rowDivider: some View {
        Divider()
            .overlay(SaviaColors.borderDivider)
            .padding(.leading, 56)
    }

    private func settingsRow(
        icon: String,
        iconColor: Color,
        iconBg: Color,
        title: String,
        titleColor: Color = SaviaColors.inkPrimary,
        trailingValue: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: SaviaSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(iconBg)
                        .frame(width: 32, height: 32)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(iconColor)
                }
                Text(title)
                    .font(SaviaTypography.uiButton)
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                Spacer(minLength: 6)
                if let trailingValue {
                    Text(trailingValue)
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.inkSecondary)
                        .saviaTabularNumerals()
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SaviaColors.inkTertiary)
            }
            .padding(.horizontal, SaviaSpacing.sm)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
