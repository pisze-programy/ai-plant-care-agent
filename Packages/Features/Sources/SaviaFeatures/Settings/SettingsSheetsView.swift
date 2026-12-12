import AuthenticationServices
import ComposableArchitecture
import CoreDomain
import CoreSync
import DesignSystem
import SwiftUI

extension SettingsView {
    func reminderTimeSheet(strings: SaviaStrings) -> some View {
        VStack(spacing: SaviaSpacing.lg) {
            Text(strings.remindersSheetTitle)
                .font(SaviaTypography.editorialHeadline)
                .foregroundStyle(SaviaColors.inkPrimary)
            DatePicker(
                strings.remindersSheetTitle,
                selection: $reminderDraftDate,
                displayedComponents: .hourAndMinute
            )
            .labelsHidden()
            #if os(iOS)
            .datePickerStyle(.wheel)
            #endif
            SaviaPrimaryButton(strings.doneButton, tone: .sage) {
                store.send(.updateReminderTime(Self.hhmmFromDate(reminderDraftDate)))
            }
        }
        .padding(SaviaSpacing.xl)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
    }

    func quietHoursSheet(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.lg) {
            Text(strings.quietHoursSheetTitle)
                .font(SaviaTypography.editorialHeadline)
                .foregroundStyle(SaviaColors.inkPrimary)
            SaviaWhiteCard(cornerRadius: SaviaRadius.card, padding: SaviaSpacing.md) {
                VStack(spacing: SaviaSpacing.md) {
                    DatePicker(
                        strings.quietHoursStartLabel,
                        selection: $quietStartDraftDate,
                        displayedComponents: .hourAndMinute
                    )
                    Rectangle()
                        .fill(SaviaColors.borderDivider)
                        .frame(height: 0.5)
                    DatePicker(
                        strings.quietHoursEndLabel,
                        selection: $quietEndDraftDate,
                        displayedComponents: .hourAndMinute
                    )
                }
            }
            SaviaPrimaryButton(strings.doneButton, tone: .sage) {
                store.send(
                    .updateQuietHours(
                        start: Self.hhmmFromDate(quietStartDraftDate),
                        end: Self.hhmmFromDate(quietEndDraftDate)
                    )
                )
            }
        }
        .padding(SaviaSpacing.xl)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
    }

    func unitsSheet(strings: SaviaStrings) -> some View {
        NavigationStack {
            List {
                ForEach(MeasurementUnit.allCases) { unitOption in
                    Button {
                        store.send(.selectMeasurementUnit(unitOption))
                    } label: {
                        HStack {
                            Text(unitOption.displayName(in: store.language))
                                .font(SaviaTypography.chatBody)
                                .foregroundStyle(SaviaColors.inkPrimary)
                            Spacer()
                            if unitOption == store.unit {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(SaviaColors.sageText)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(SaviaColors.surfaceCard)
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .scrollContentBackground(.hidden)
            .background(SaviaColors.canvasCeramic.ignoresSafeArea())
            .navigationTitle(strings.unitsSheetTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) {
                        store.send(.dismissSheets)
                    }
                }
            }
        }
    }

    func exportJournalSheet(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(strings.exportSheetTitle)
                .font(SaviaTypography.editorialHeadline)
                .foregroundStyle(SaviaColors.inkPrimary)
            Text(strings.exportSheetSubtitle)
                .font(SaviaTypography.chatBody)
                .foregroundStyle(SaviaColors.inkSecondary)

            SaviaPrimaryButton(strings.exportCSVButton, systemImage: "tablecells", tone: .sage) {
                store.send(.exportFormatTapped(.csv))
            }
            SaviaSecondaryButton(strings.exportJSONButton, systemImage: "doc.text") {
                store.send(.exportFormatTapped(.json))
            }

            if let exportedURL = store.exportedFileURL {
                ShareLink(item: exportedURL) {
                    Text(strings.exportReadyNotice)
                        .font(SaviaTypography.secondary)
                        .foregroundStyle(SaviaColors.sageText)
                }
                .padding(.top, 4)
            }
        }
        .padding(SaviaSpacing.xl)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
    }

    func deleteAccountSheet(strings: SaviaStrings) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                Text(store.isSignedIn ? strings.deleteConfirmTitle : strings.deleteAllDataConfirmTitle)
                    .font(SaviaTypography.editorialHeadline)
                    .foregroundStyle(SaviaColors.terracottaText)
                Text(store.isSignedIn ? strings.deleteConfirmBody : strings.deleteAllDataConfirmBody)
                    .font(SaviaTypography.chatBody)
                    .foregroundStyle(SaviaColors.inkSecondary)

                if let sheetError = store.deleteSheetErrorMessage {
                    HStack(spacing: SaviaSpacing.sm) {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(SaviaColors.terracottaText)
                        Text(sheetError)
                            .font(SaviaTypography.secondary)
                            .foregroundStyle(SaviaColors.inkPrimary)
                    }
                    .padding(.vertical, SaviaSpacing.xs)
                }

                if store.isSignedIn && store.isLiveAPIMode {
                    Text(strings.settingsDeleteFreshConfirmHint)
                        .font(SaviaTypography.secondary)
                        .foregroundStyle(SaviaColors.inkSecondary)

                    SignInWithAppleButton(.continue) { request in
                        request.requestedScopes = []
                    } onCompletion: { result in
                        switch result {
                        case let .success(authorization):
                            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                                  let payload = AppleSignInCredentialPayload(credential: credential) else {
                                store.send(.appleSignInFailed(.accountDeletionRequiresFreshSignIn))
                                return
                            }
                            store.send(.confirmDeleteAccountWithFreshToken(payload.identityToken))
                        case .failure:
                            store.send(.appleSignInFailed(.accountDeletionRequiresFreshSignIn))
                        }
                    }
                    .signInWithAppleButtonStyle(.black)
                    .frame(height: 50)
                    .disabled(store.isDeletingAccount)
                } else {
                    SaviaPrimaryButton(strings.deleteConfirmAction, systemImage: "trash", tone: .destructive) {
                        store.send(.confirmDeleteAccountTapped)
                    }
                    .disabled(store.isDeletingAccount)
                }

                SaviaSecondaryButton(strings.cancelButton) {
                    store.send(.dismissSheets)
                }
            }
            .padding(SaviaSpacing.xl)
        }
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
    }

    func upgradeSheet(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(strings.settingsUpgradeTitle)
                .font(SaviaTypography.editorialHeadline)
                .foregroundStyle(SaviaColors.inkPrimary)
            ForEach(store.offers) { offer in
                SaviaWhiteCard(cornerRadius: SaviaRadius.card, padding: SaviaSpacing.md) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(offer.displayName)
                                .font(SaviaTypography.rowTitle)
                                .foregroundStyle(SaviaColors.inkPrimary)
                            Text(offer.periodDescription)
                                .font(SaviaTypography.secondary)
                                .foregroundStyle(SaviaColors.inkSecondary)
                        }
                        Spacer()
                        SaviaPrimaryButton(offer.displayPrice, tone: .sage, isFullWidth: false) {
                            store.send(.purchaseOfferTapped(offer.id))
                        }
                    }
                }
            }
            SaviaSecondaryButton(strings.settingsRestorePurchases) {
                store.send(.restorePurchasesTapped)
            }
        }
        .padding(SaviaSpacing.xl)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
    }

    func legalDocumentSheet(doc: SettingsFeature.LegalDocument, strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(doc == .privacy ? strings.settingsPrivacy : strings.settingsTerms)
                .font(SaviaTypography.editorialHeadline)
                .foregroundStyle(SaviaColors.inkPrimary)
            Text(doc == .privacy ? strings.privacySheetBody : strings.termsSheetBody)
                .font(SaviaTypography.chatBody)
                .foregroundStyle(SaviaColors.inkSecondary)
            Spacer(minLength: 0)
            SaviaSecondaryButton(strings.doneButton) {
                store.send(.dismissSheets)
            }
        }
        .padding(SaviaSpacing.xl)
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
    }
}
