import CoreDomain
import Foundation

/// Complete EN/PL consumer copy catalog for Savia screens.
/// Every property maps directly to `Localizable.xcstrings` with zero developer jargon.
public extension SaviaStrings {
    // MARK: - Navigation & Tabs

    var tabPlants: String { text(en: "Plants", pl: "Rośliny") }
    var tabChat: String { text(en: "Chat", pl: "Czat") }
    var tabSettings: String { text(en: "Settings", pl: "Ustawienia") }
    var cameraAddAccessibility: String { text(en: "Add a plant with camera", pl: "Dodaj roślinę aparatem") }

    // MARK: - Home / My Plants

    var homeTitle: String { text(en: "My Plants", pl: "Moje rośliny") }
    var emptyStateTitle: String { text(en: "Show Savia your first plant", pl: "Pokaż Savii swoją pierwszą roślinę") }
    var emptyStateBody: String {
        text(
            en: "Take a quick photo and Savia builds a calm care rhythm tailored to each pot and room.",
            pl: "Zrób szybkie zdjęcie, a Savia ułoży spokojny rytm pielęgnacji dopasowany do doniczki i pokoju."
        )
    }
    var emptyStateCameraCTA: String { text(en: "Show a plant", pl: "Pokaż roślinę") }
    var emptyStateExploreSampleCTA: String { text(en: "Explore sample home", pl: "Zobacz przykładowy dom") }
    var todaySubtitleAllElseHappy: String {
        text(en: "Everything else in your home is happy.", pl: "Wszystkie pozostałe rośliny mają się świetnie.")
    }
    var smartSilenceTitle: String {
        text(en: "Everything in your home is happy", pl: "Wszystkie Twoje rośliny mają się świetnie")
    }
    var smartSilenceSubtitle: String {
        text(
            en: "Nothing needs water today. Savia will check in when soil starts to dry.",
            pl: "Dziś nic nie wymaga podlewania. Savia odezwie się, gdy ziemia zacznie przesychać."
        )
    }
    var checkCTA: String { text(en: "Check", pl: "Sprawdź") }
    var journalLink: String { text(en: "Journal", pl: "Dziennik") }
    var offlineBannerCaption: String {
        text(
            en: "Saved offline · Syncs when back online",
            pl: "Zapisano offline · Zsynchronizuje się po powrocie sieci"
        )
    }
    var waterNowAccessibility: String { text(en: "Mark as watered", pl: "Oznacz jako podlane") }
    var checkSoilLabel: String { text(en: "Check soil", pl: "Sprawdź ziemię") }
    var pausedWateringHint: String { text(en: "Watering paused · Check leaves", pl: "Podlewanie wstrzymane · Sprawdź liście") }
    var addedTodayLabel: String { text(en: "Added today", pl: "Dodano dziś") }
    var openChatAccessibility: String { text(en: "Open Savia chat", pl: "Otwórz czat z Savią") }

    // MARK: - Care Chat & Plant Help

    var chatDefaultTitle: String { text(en: "Savia", pl: "Savia") }
    var chatRoomScopePrefix: String { text(en: "Whole room", pl: "Cały pokój") }
    var chatAllPlantsSubtitle: String { text(en: "All plants in this room", pl: "Wszystkie rośliny w pokoju") }
    var chatComposerPlaceholder: String { text(en: "Message Savia...", pl: "Napisz do Savii...") }
    var chatSendAccessibility: String { text(en: "Send message", pl: "Wyślij wiadomość") }
    var chatQuickCareAccessibility: String { text(en: "Quick care actions", pl: "Szybkie czynności") }
    var chatAttachPhotoAccessibility: String { text(en: "Attach plant photo", pl: "Dodaj zdjęcie rośliny") }
    var chatThinkingNote: String { text(en: "Savia is checking your notes...", pl: "Savia sprawdza notatki...") }
    var chatRetryButton: String { text(en: "Retry", pl: "Spróbuj ponownie") }
    var chatChangeLink: String { text(en: "Change", pl: "Zmień") }
    var chatAdjustInChat: String { text(en: "Adjust in chat", pl: "Popraw na czacie") }
    var chatRemoveEntry: String { text(en: "Remove entry", pl: "Usuń wpis") }
    var chatAdjustPrefix: String { text(en: "Actually ", pl: "Właściwie ") }
    var chatRemovedNotice: String { text(en: "Entry removed", pl: "Wpis usunięty") }
    var chatStepDone: String { text(en: "Done", pl: "Gotowe") }
    var chatStepMarkDone: String { text(en: "Mark done", pl: "Oznacz") }
    var chatStepRemindMe: String { text(en: "Remind me", pl: "Przypomnij") }
    var chatConfirmDelete: String { text(en: "Confirm removal", pl: "Potwierdź usunięcie") }
    var chatKeepPlant: String { text(en: "Keep plant", pl: "Zostaw roślinę") }
    var chatStillDampChip: String { text(en: "Still damp", pl: "Ziemia wilgotna") }
    var chatSoilDryChip: String { text(en: "Soil feels dry", pl: "Ziemia jest sucha") }
    var chatSendPhotoChip: String { text(en: "Send photo", pl: "Zdjęcie") }
    var chatRetakePhotoChip: String { text(en: "Retake photo", pl: "Zrób nowe zdjęcie") }
    var chatTodayLabel: String { text(en: "Today", pl: "Dziś") }
    var chatEmptyPromptTitle: String {
        text(en: "Ask Savia about any plant or room", pl: "Zapytaj Savię o dowolną roślinę lub pokój")
    }
    var chatEmptyPromptSubtitle: String {
        text(
            en: "Try \"I watered everything in Living Room\" or share a leaf photo.",
            pl: "Napisz np. \"Podlano wszystkie rośliny w Salonie\" albo wyślij zdjęcie liścia."
        )
    }
    var chatQuickPromptRoomWater: String {
        text(en: "I watered everything in Living Room", pl: "Podlano wszystkie rośliny w Salonie")
    }
    var chatQuickPromptFicusHelp: String {
        text(en: "Why does my Ficus have brown edges?", pl: "Dlaczego mój Fikus ma brązowe brzegi?")
    }

    // MARK: - Quick Care Sheet

    var quickCareTitle: String { text(en: "Quick Care", pl: "Szybka pielęgnacja") }
    var quickCareTakePhoto: String { text(en: "Take photo", pl: "Zrób zdjęcie") }
    var quickCarePhotoLibrary: String { text(en: "Photo library", pl: "Biblioteka zdjęć") }
    var quickCareLogWatering: String { text(en: "Log watering", pl: "Zapisz podlewanie") }
    var quickCareSoilDry: String { text(en: "Soil feels dry", pl: "Ziemia jest sucha") }
    var quickCareSoilDamp: String { text(en: "Soil still damp", pl: "Ziemia nadal wilgotna") }
    var quickCareOtherCare: String { text(en: "Other care", pl: "Inna pielęgnacja") }
    var quickCareSampleBlurry: String { text(en: "Sample blurry leaf photo", pl: "Przykładowe nieostre zdjęcie") }
    var quickCareSampleHealthy: String { text(en: "Sample fresh leaf photo", pl: "Przykładowe zdjęcie nowego liścia") }

    // MARK: - Camera Onboarding

    var cameraRetake: String { text(en: "Retake", pl: "Powtórz") }
    var cameraClose: String { text(en: "Close", pl: "Zamknij") }
    var cameraCaptureTitle: String { text(en: "Show Savia your plant", pl: "Pokaż Savii swoją roślinę") }
    var cameraCaptureHint: String {
        text(
            en: "Frame the whole pot and leaves in soft daylight.",
            pl: "Ujmij całą doniczkę i liście w miękkim dziennym świetle."
        )
    }
    var cameraChooseFromLibrary: String { text(en: "Choose from Photos", pl: "Wybierz ze Zdjęć") }
    var cameraTakeShot: String { text(en: "Snap plant photo", pl: "Zrób zdjęcie rośliny") }
    var cameraSampleShelfLabel: String { text(en: "Try a sample plant", pl: "Wypróbuj przykładową roślinę") }
    var cameraIdentifyingLabel: String { text(en: "Looking closely at your plant...", pl: "Przyglądam się Twojej roślinie...") }
    var cameraWhereDoesItLive: String { text(en: "Where does it live?", pl: "Gdzie stoi ta roślina?") }
    var cameraAddNewRoomChip: String { text(en: "+ New", pl: "+ Nowy") }
    var cameraNewRoomPlaceholder: String { text(en: "Room name (e.g. Study)", pl: "Nazwa pokoju (np. Gabinet)") }
    var cameraAddRoomConfirm: String { text(en: "Add room", pl: "Dodaj pokój") }
    var cameraSaveAndAddAnother: String { text(en: "Save & add another", pl: "Zapisz i dodaj kolejną") }
    var cameraNotThisPlant: String { text(en: "Not this plant?", pl: "To inna roślina?") }
    var cameraOtherMatchesTitle: String { text(en: "Pick the closest match", pl: "Wybierz najbliższe dopasowanie") }
    var cameraCustomPlantPlaceholder: String {
        text(en: "Or type what plant it is (e.g. Calathea)", pl: "Lub wpisz nazwę rośliny (np. Kalatea)")
    }
    var cameraUseCustomName: String { text(en: "Use name", pl: "Użyj nazwy") }
    var cameraAskSaviaToIdentify: String { text(en: "Ask Savia in Chat", pl: "Zapytaj Savię na czacie") }
    var cameraBlurryTitle: String { text(en: "Let us try one clearer shot", pl: "Spróbujmy jeszcze jedno ostrzejsze zdjęcie") }
    var cameraBlurryFallbackBody: String {
        text(
            en: "Move a little closer in daylight so Savia can see the leaves and pot clearly.",
            pl: "Podejdź nieco bliżej w dziennym świetle, aby Savia dobrze widziała liście i doniczkę."
        )
    }

    // MARK: - Room Care Journal

    var journalWhatSaviaRemembers: String { text(en: "What Savia remembers", pl: "Co Savia pamięta") }
    var journalRecentCare: String { text(en: "Recent Care", pl: "Ostatnia pielęgnacja") }
    var journalUpcoming: String { text(en: "Upcoming", pl: "Nadchodzące") }
    var journalAskSaviaCTA: String { text(en: "Ask Savia to update anything", pl: "Poproś Savię o zmianę") }
    var journalNoRecentCare: String {
        text(
            en: "Care notes appear here as you water and check in.",
            pl: "Notatki pojawią się tutaj po podlaniu lub sprawdzeniu ziemi."
        )
    }
    var journalNoUpcoming: String { text(en: "No reminders scheduled yet.", pl: "Brak zaplanowanych przypomnień.") }
    var journalDefaultMemory: String {
        text(
            en: "Savia learns this room's light and drying pace as you check in.",
            pl: "Savia poznaje światło i tempo przesychania ziemi w tym pokoju z każdym wpisem."
        )
    }

    // MARK: - Settings & Language Picker

    var settingsTitle: String { text(en: "Settings", pl: "Ustawienia") }
    var settingsSectionAccount: String { text(en: "ACCOUNT", pl: "KONTO") }
    var settingsSectionPreferences: String { text(en: "PREFERENCES", pl: "PREFERENCJE") }
    var settingsSectionYourData: String { text(en: "YOUR DATA", pl: "TWOJE DANE") }
    var settingsSectionMembership: String { text(en: "SAVIA PLUS", pl: "SAVIA PLUS") }
    var settingsSignedInSubtitle: String {
        text(en: "Signed in with Apple · Cloud backup on", pl: "Zalogowano przez Apple · Kopia w chmurze włączona")
    }
    var settingsAppleAccountFallback: String { text(en: "Apple Account", pl: "Konto Apple") }
    var settingsDeleteFreshConfirmHint: String {
        text(
            en: "Confirm with Apple below to permanently erase your account and cloud backup.",
            pl: "Potwierdź przez Apple poniżej, aby trwale usunąć konto i kopię w chmurze."
        )
    }
    var settingsSignInTitle: String { text(en: "Sign in with Apple", pl: "Zaloguj przez Apple") }
    var settingsSignInSubtitle: String {
        text(en: "Turn on private cloud backup across devices", pl: "Włącz prywatną kopię w chmurze między urządzeniami")
    }
    var settingsSignOut: String { text(en: "Sign out", pl: "Wyloguj") }
    var settingsSignOutConfirmTitle: String { text(en: "Sign out of cloud backup?", pl: "Wylogować z kopii w chmurze?") }
    var settingsSignOutConfirmBody: String {
        text(
            en: "Your plants stay saved on this iPhone, and cloud sync pauses until you sign in again.",
            pl: "Twoje rośliny zostaną na tym iPhonie, a synchronizacja zatrzyma się do kolejnego zalogowania."
        )
    }
    var settingsLanguage: String { text(en: "Language", pl: "Język") }
    var settingsReminders: String { text(en: "Reminders", pl: "Przypomnienia") }
    var settingsRemindersDailyPrefix: String { text(en: "Daily", pl: "Codziennie") }
    var settingsQuietHours: String { text(en: "Quiet Hours", pl: "Cisza nocna") }
    var settingsUnits: String { text(en: "Measurement Units", pl: "Jednostki") }
    var settingsExportJournal: String { text(en: "Export Plant Journal", pl: "Eksportuj dziennik roślin") }
    var settingsDeleteAccount: String { text(en: "Delete Account & Data", pl: "Usuń konto i dane") }
    var settingsAboutVersion: String { "Savia 1.0" }
    var settingsPrivacy: String { text(en: "Privacy", pl: "Prywatność") }
    var settingsTerms: String { text(en: "Terms", pl: "Regulamin") }
    var settingsUpgradeTitle: String { text(en: "Savia Plus", pl: "Savia Plus") }
    var settingsRestorePurchases: String { text(en: "Restore Purchases", pl: "Przywróć zakupy") }
    var settingsManageSubscription: String { text(en: "Manage Subscription", pl: "Zarządzaj subskrypcją") }

    var languageSheetTitle: String { text(en: "App Language", pl: "Język aplikacji") }
    var languageSearchPlaceholder: String { text(en: "Search languages...", pl: "Szukaj języka...") }
    var languageEmptySearchTitle: String {
        text(en: "No matching languages yet", pl: "Brak pasujących języków")
    }
    var languageInstantNote: String {
        text(en: "Switches menus and Savia's replies right away.", pl: "Zmienia menu i odpowiedzi Savii natychmiast.")
    }
    var languageGrowthNote: String {
        text(
            en: "New languages appear automatically here as Savia grows.",
            pl: "Nowe języki będą pojawiać się tutaj automatycznie wraz z rozwojem Savii."
        )
    }

    var remindersSheetTitle: String { text(en: "Morning Check-In", pl: "Poranne przypomnienie") }
    var quietHoursSheetTitle: String { text(en: "Quiet Hours", pl: "Cisza nocna") }
    var quietHoursStartLabel: String { text(en: "Starts", pl: "Początek") }
    var quietHoursEndLabel: String { text(en: "Ends", pl: "Koniec") }
    var unitsSheetTitle: String { text(en: "Measurement Units", pl: "Jednostki miary") }
    var doneButton: String { text(en: "Done", pl: "Gotowe") }
    var cancelButton: String { text(en: "Cancel", pl: "Anuluj") }

    var exportSheetTitle: String { text(en: "Export Plant Journal", pl: "Eksportuj dziennik roślin") }
    var exportSheetSubtitle: String {
        text(
            en: "Save a copy of your rooms, plants, and care timeline on this iPhone.",
            pl: "Zapisz kopię swoich pokoi, roślin i historii pielęgnacji na tym iPhonie."
        )
    }
    var exportCSVButton: String { text(en: "Export Care Timeline (CSV)", pl: "Eksportuj historię (CSV)") }
    var exportJSONButton: String { text(en: "Export Full Journal (JSON)", pl: "Eksportuj pełny dziennik (JSON)") }
    var exportReadyNotice: String {
        text(en: "Your journal export is ready to share.", pl: "Twój dziennik jest gotowy do udostępnienia.")
    }

    var deleteConfirmTitle: String { text(en: "Delete Account & Data?", pl: "Usunąć konto i dane?") }
    var deleteConfirmBody: String {
        text(
            en: "This permanently erases all rooms, plants, photos, and care notes from this iPhone and cloud backup. "
                + "Active Apple subscriptions must be managed in Apple Account Settings.",
            pl: "Spowoduje to trwałe usunięcie wszystkich pokoi, roślin, zdjęć i notatek z tego iPhone'a oraz kopii w chmurze. "
                + "Aktywne subskrypcje Apple należy wyłączyć w ustawieniach konta Apple."
        )
    }
    var deleteConfirmAction: String { text(en: "Delete permanently", pl: "Usuń trwale") }

    var privacySheetBody: String {
        text(
            en: "Savia keeps your plant photos private, strips location details before upload, and never includes ad trackers. "
                + "You can export or permanently erase all your data at any time.",
            pl: "Savia chroni prywatność zdjęć Twoich roślin, usuwa dane lokalizacji przed wysłaniem i nie używa żadnych trackerów. "
                + "W każdej chwili możesz wyeksportować lub trwale usunąć wszystkie dane."
        )
    }
    var termsSheetBody: String {
        text(
            en: "Savia offers calm everyday plant care guidance tailored to your home. "
                + "Always inspect soil moisture and roots directly before repotting or treating sensitive plants.",
            pl: "Savia oferuje spokojne wskazówki pielęgnacyjne dopasowane do Twojego domu. "
                + "Przed przesadzaniem lub zabiegami na wrażliwych roślinach zawsze sprawdź stan ziemi i korzeni."
        )
    }

    // MARK: - Complete Audit Surface for CI Zero-Jargon Tests

    static var allConsumerStrings: [String] {
        var collected: [String] = []
        for lang in AppLanguage.allCases {
            let s = SaviaStrings(lang)
            collected.append(contentsOf: [
                s.tabPlants, s.tabChat, s.tabSettings, s.cameraAddAccessibility,
                s.homeTitle, s.emptyStateTitle, s.emptyStateBody, s.emptyStateCameraCTA,
                s.emptyStateExploreSampleCTA, s.todaySubtitleAllElseHappy, s.smartSilenceTitle,
                s.smartSilenceSubtitle, s.checkCTA, s.journalLink, s.offlineBannerCaption,
                s.waterNowAccessibility, s.checkSoilLabel, s.pausedWateringHint, s.addedTodayLabel,
                s.openChatAccessibility, s.chatDefaultTitle, s.chatRoomScopePrefix,
                s.chatAllPlantsSubtitle, s.chatComposerPlaceholder, s.chatSendAccessibility,
                s.chatQuickCareAccessibility, s.chatAttachPhotoAccessibility, s.chatThinkingNote,
                s.chatRetryButton, s.chatChangeLink, s.chatAdjustInChat, s.chatRemoveEntry,
                s.chatAdjustPrefix, s.chatRemovedNotice, s.chatStepDone, s.chatStepMarkDone,
                s.chatStepRemindMe, s.chatConfirmDelete, s.chatKeepPlant, s.chatStillDampChip,
                s.chatSoilDryChip, s.chatSendPhotoChip, s.chatRetakePhotoChip, s.chatTodayLabel,
                s.chatEmptyPromptTitle, s.chatEmptyPromptSubtitle, s.chatQuickPromptRoomWater,
                s.chatQuickPromptFicusHelp, s.quickCareTitle, s.quickCareTakePhoto,
                s.quickCarePhotoLibrary, s.quickCareLogWatering, s.quickCareSoilDry,
                s.quickCareSoilDamp, s.quickCareOtherCare, s.quickCareSampleBlurry,
                s.quickCareSampleHealthy, s.cameraRetake, s.cameraClose, s.cameraCaptureTitle,
                s.cameraCaptureHint, s.cameraChooseFromLibrary, s.cameraTakeShot,
                s.cameraSampleShelfLabel, s.cameraIdentifyingLabel, s.cameraWhereDoesItLive,
                s.cameraAddNewRoomChip, s.cameraNewRoomPlaceholder, s.cameraAddRoomConfirm,
                s.cameraSaveAndAddAnother, s.cameraNotThisPlant, s.cameraOtherMatchesTitle,
                s.cameraCustomPlantPlaceholder, s.cameraUseCustomName, s.cameraAskSaviaToIdentify,
                s.cameraBlurryTitle, s.cameraBlurryFallbackBody, s.journalWhatSaviaRemembers,
                s.journalRecentCare, s.journalUpcoming, s.journalAskSaviaCTA, s.journalNoRecentCare,
                s.journalNoUpcoming, s.journalDefaultMemory, s.settingsTitle, s.settingsSectionAccount,
                s.settingsSectionPreferences, s.settingsSectionYourData, s.settingsSectionMembership,
                s.settingsSignedInSubtitle, s.settingsAppleAccountFallback,
                s.settingsDeleteFreshConfirmHint, s.settingsSignInTitle, s.settingsSignInSubtitle,
                s.settingsSignOut, s.settingsSignOutConfirmTitle, s.settingsSignOutConfirmBody,
                s.settingsLanguage, s.settingsReminders, s.settingsRemindersDailyPrefix,
                s.settingsQuietHours, s.settingsUnits, s.settingsExportJournal, s.settingsDeleteAccount,
                s.settingsAboutVersion, s.settingsPrivacy, s.settingsTerms, s.settingsUpgradeTitle,
                s.settingsRestorePurchases, s.settingsManageSubscription, s.languageSheetTitle,
                s.languageSearchPlaceholder, s.languageEmptySearchTitle, s.languageInstantNote,
                s.languageGrowthNote, s.remindersSheetTitle, s.quietHoursSheetTitle,
                s.quietHoursStartLabel, s.quietHoursEndLabel, s.unitsSheetTitle, s.doneButton,
                s.cancelButton, s.exportSheetTitle, s.exportSheetSubtitle, s.exportCSVButton,
                s.exportJSONButton, s.exportReadyNotice, s.deleteConfirmTitle, s.deleteConfirmBody,
                s.deleteConfirmAction, s.privacySheetBody, s.termsSheetBody,
                s.plantCount(0), s.plantCount(1), s.plantCount(2), s.plantCount(5),
                s.dayCount(1), s.dayCount(2), s.dayCount(5), s.fractionalDayCount(1.5),
                s.reminderCount(1), s.reminderCount(2), s.reminderCount(5),
                s.todayDueHeadline(1), s.todayDueHeadline(2), s.todayDueHeadline(5),
                s.wateredDaysAgo(0), s.wateredDaysAgo(1), s.wateredDaysAgo(9),
                s.savedBatchProgress(1), s.savedBatchProgress(3),
                s.saveToRoom("Living Room"), s.waterAboutVolume("500 ml"),
                s.wateredVolume("500 ml"),
                s.carePlanSummary(intervalDays: 8, volumeMl: 400, unit: .metric),
                s.carePlanSummary(intervalDays: 8, volumeMl: 400, unit: .imperial),
                s.carePlanSummary(intervalDays: 6, volumeMl: nil, unit: .metric),
                s.timeAwareGreeting(at: Date(timeIntervalSince1970: 1_765_441_800)),
                s.timeAwareGreeting(at: Date(timeIntervalSince1970: 1_765_488_600))
            ])
        }
        return collected
    }
}
