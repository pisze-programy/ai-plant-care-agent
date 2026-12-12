import CoreDomain
import Foundation

/// Complete EN/PL consumer copy catalog resolved directly from compiled `Localizable.xcstrings`.
/// Strictly zero developer jargon across all keys.
public extension SaviaStrings {
    // MARK: - Navigation & Tabs

    var tabPlants: String { localized("tab_plants") }
    var tabChat: String { localized("tab_chat") }
    var tabSettings: String { localized("tab_settings") }
    var cameraAddAccessibility: String { localized("camera_add_accessibility") }

    // MARK: - Home / My Plants

    var homeTitle: String { localized("home_title") }
    var emptyStateTitle: String { localized("empty_state_title") }
    var emptyStateBody: String { localized("empty_state_body") }
    var emptyStateCameraCTA: String { localized("empty_state_camera_cta") }
    var emptyStateExploreSampleCTA: String { localized("empty_state_explore_sample_cta") }
    var todaySubtitleAllElseHappy: String { localized("today_subtitle_all_else_happy") }
    var allInTodayAboveLabel: String { localized("all_in_today_above_label") }
    var keepingAnEyeOnTitle: String { localized("keeping_an_eye_on_title") }
    var recoveringDueLine: String { localized("recovering_due_line") }
    var recoveringShortLabel: String { localized("recovering_short_label") }
    var restingDueLine: String { localized("recovering_due_line") }
    var needsALookLine: String { localized("needs_a_look_line") }
    var smartSilenceTitle: String { localized("smart_silence_title") }
    var smartSilenceSubtitle: String { localized("smart_silence_subtitle") }
    var checkCTA: String { localized("check_cta") }
    var journalLink: String { localized("journal_link") }
    var offlineBannerCaption: String { localized("offline_banner_caption") }
    var waterNowAccessibility: String { localized("water_now_accessibility") }
    var checkSoilLabel: String { localized("check_soil_label") }
    var pausedWateringHint: String { localized("paused_watering_hint") }
    var addedTodayLabel: String { localized("added_today_label") }
    var openChatAccessibility: String { localized("open_chat_accessibility") }
    var persistenceSaveError: String { localized("persistence_save_error") }

    // MARK: - Plant Detail

    var factSinceWatering: String { localized("fact_since_watering") }
    var factUsualRhythm: String { localized("fact_usual_rhythm") }
    var factPerWatering: String { localized("fact_per_watering") }
    var factPausedValue: String { localized("fact_paused_value") }
    var factTodayValue: String { localized("fact_today_value") }
    var plantRhythmSectionTitle: String { localized("plant_rhythm_section_title") }
    var plantCareJournalTitle: String { localized("plant_care_journal_title") }
    var plantShowAllEntries: String { localized("plant_show_all_entries") }
    var plantCheckSoilWithSaviaCTA: String { localized("plant_check_soil_with_savia_cta") }
    var plantMenuAskSavia: String { localized("plant_menu_ask_savia") }
    var plantMenuRemovePlant: String { localized("plant_menu_remove_plant") }
    var plantRemoveConfirmTitle: String { localized("plant_remove_confirm_title") }
    var plantRemoveConfirmBody: String { localized("plant_remove_confirm_body") }
    var plantRemoveConfirmAction: String { localized("plant_remove_confirm_action") }
    var plantMemoryFallback: String { localized("plant_memory_fallback") }

    // MARK: - Care Chat & Plant Help

    var chatDefaultTitle: String { localized("chat_default_title") }
    var chatWholeHomeScope: String { localized("chat_whole_home_scope") }
    var chatMenuRoomsHeader: String { localized("chat_menu_rooms_header") }
    var chatMenuPlantsHeader: String { localized("chat_menu_plants_header") }
    var chatRoomScopePrefix: String { localized("chat_room_scope_prefix") }
    var chatAllPlantsSubtitle: String { localized("chat_all_plants_subtitle") }
    var chatComposerPlaceholder: String { localized("chat_composer_placeholder") }
    var chatSendAccessibility: String { localized("chat_send_accessibility") }
    var chatQuickCareAccessibility: String { localized("chat_quick_care_accessibility") }
    var chatAttachPhotoAccessibility: String { localized("chat_attach_photo_accessibility") }
    var chatThinkingNote: String { localized("chat_thinking_note") }
    var chatRetryButton: String { localized("chat_retry_button") }
    var chatChangeLink: String { localized("chat_change_link") }
    var chatAdjustInChat: String { localized("chat_adjust_in_chat") }
    var chatRemoveEntry: String { localized("chat_remove_entry") }
    var chatAdjustPrefix: String { localized("chat_adjust_prefix") }
    var chatRemovedNotice: String { localized("chat_removed_notice") }
    var chatStepDone: String { localized("chat_step_done") }
    var chatStepRemindMe: String { localized("chat_step_remind_me") }
    var chatConfirmDelete: String { localized("chat_confirm_delete") }
    var chatKeepPlant: String { localized("chat_keep_plant") }
    var chatStillDampChip: String { localized("chat_still_damp_chip") }
    var chatSoilDryChip: String { localized("chat_soil_dry_chip") }
    var chatSendPhotoChip: String { localized("chat_send_photo_chip") }
    var chatRetakePhotoChip: String { localized("chat_retake_photo_chip") }
    var chatTodayLabel: String { localized("chat_today_label") }
    var chatRHSFootnote: String { localized("chat_rhs_footnote") }
    var chatEmptyPromptTitle: String { localized("chat_empty_prompt_title") }
    var chatEmptyPromptSubtitle: String { localized("chat_empty_prompt_subtitle") }
    var chatQuickPromptRoomWater: String { localized("chat_quick_prompt_room_water") }
    var chatQuickPromptFicusHelp: String { localized("chat_quick_prompt_ficus_help") }

    // MARK: - Quick Care Sheet

    var quickCareTitle: String { localized("quick_care_title") }
    var quickCareTakePhoto: String { localized("quick_care_take_photo") }
    var quickCarePhotoLibrary: String { localized("quick_care_photo_library") }
    var quickCareLogWatering: String { localized("quick_care_log_watering") }
    var quickCareSoilDry: String { localized("quick_care_soil_dry") }
    var quickCareSoilDamp: String { localized("quick_care_soil_damp") }
    var quickCareOtherCare: String { localized("quick_care_other_care") }
    var quickCareSampleBlurry: String { localized("quick_care_sample_blurry") }
    var quickCareSampleHealthy: String { localized("quick_care_sample_healthy") }

    // MARK: - Camera Onboarding

    var cameraRetake: String { localized("camera_retake") }
    var cameraClose: String { localized("camera_close") }
    var cameraCaptureTitle: String { localized("camera_capture_title") }
    var cameraCaptureHint: String { localized("camera_capture_hint") }
    var cameraVeryLikely: String { localized("camera_very_likely") }
    var cameraGoodMatch: String { localized("camera_good_match") }
    var cameraChooseFromLibrary: String { localized("camera_choose_from_library") }
    var cameraTakeShot: String { localized("camera_take_shot") }
    var cameraSampleShelfLabel: String { localized("camera_sample_shelf_label") }
    var cameraIdentifyingLabel: String { localized("camera_identifying_label") }
    var cameraWhereDoesItLive: String { localized("camera_where_does_it_live") }
    var cameraAddNewRoomChip: String { localized("camera_add_new_room_chip") }
    var cameraNewRoomPlaceholder: String { localized("camera_new_room_placeholder") }
    var cameraAddRoomConfirm: String { localized("camera_add_room_confirm") }
    var cameraSaveAndAddAnother: String { localized("camera_save_and_add_another") }
    var cameraNotThisPlant: String { localized("camera_not_this_plant") }
    var cameraOtherMatchesTitle: String { localized("camera_other_matches_title") }
    var cameraCustomPlantPlaceholder: String { localized("camera_custom_plant_placeholder") }
    var cameraUseCustomName: String { localized("camera_use_custom_name") }
    var cameraAskSaviaToIdentify: String { localized("camera_ask_savia_to_identify") }
    var cameraBlurryTitle: String { localized("camera_blurry_title") }
    var cameraBlurryFallbackBody: String { localized("camera_blurry_fallback_body") }

    // MARK: - Room Care Journal

    var journalWhatSaviaRemembers: String { localized("journal_what_savia_remembers") }
    var journalRecentCare: String { localized("journal_recent_care") }
    var journalUpcoming: String { localized("journal_upcoming") }
    var journalAskSaviaCTA: String { localized("journal_ask_savia_cta") }
    var journalNoRecentCare: String { localized("journal_no_recent_care") }
    var journalNoUpcoming: String { localized("journal_no_upcoming") }
    var journalDefaultMemory: String { localized("journal_default_memory") }

    // MARK: - Settings & Language Picker

    var settingsTitle: String { localized("settings_title") }
    var settingsSectionAccount: String { localized("settings_section_account") }
    var settingsSectionPreferences: String { localized("settings_section_preferences") }
    var settingsSectionYourData: String { localized("settings_section_your_data") }
    var settingsSectionMembership: String { localized("settings_section_membership") }
    var settingsSignedInSubtitle: String { localized("settings_signed_in_subtitle") }
    var settingsAppleAccountFallback: String { localized("settings_apple_account_fallback") }
    var settingsDeleteFreshConfirmHint: String { localized("settings_delete_fresh_confirm_hint") }
    var settingsSignInTitle: String { localized("settings_sign_in_title") }
    var settingsSignInSubtitle: String { localized("settings_sign_in_subtitle") }
    var settingsSignOut: String { localized("settings_sign_out") }
    var settingsSignOutConfirmTitle: String { localized("settings_sign_out_confirm_title") }
    var settingsSignOutConfirmBody: String { localized("settings_sign_out_confirm_body") }
    var settingsLanguage: String { localized("settings_language") }
    var settingsReminders: String { localized("settings_reminders") }
    var settingsRemindersDailyPrefix: String { localized("settings_reminders_daily_prefix") }
    var settingsQuietHours: String { localized("settings_quiet_hours") }
    var settingsUnits: String { localized("settings_units") }
    var settingsExportJournal: String { localized("settings_export_journal") }
    var settingsDeleteAccount: String { localized("settings_delete_account") }
    var settingsDeleteAllData: String { localized("settings_delete_all_data") }
    var settingsAboutVersion: String { localized("settings_about_version") }
    var settingsPrivacy: String { localized("settings_privacy") }
    var settingsTerms: String { localized("settings_terms") }
    var settingsUpgradeTitle: String { localized("settings_upgrade_title") }
    var settingsRestorePurchases: String { localized("settings_restore_purchases") }
    var settingsManageSubscription: String { localized("settings_manage_subscription") }

    var languageSheetTitle: String { localized("language_sheet_title") }
    var languageSearchPlaceholder: String { localized("language_search_placeholder") }
    var languageEmptySearchTitle: String { localized("language_empty_search_title") }
    var languageInstantNote: String { localized("language_instant_note") }

    var remindersSheetTitle: String { localized("reminders_sheet_title") }
    var quietHoursSheetTitle: String { localized("quiet_hours_sheet_title") }
    var quietHoursStartLabel: String { localized("quiet_hours_start_label") }
    var quietHoursEndLabel: String { localized("quiet_hours_end_label") }
    var unitsSheetTitle: String { localized("units_sheet_title") }
    var doneButton: String { localized("done_button") }
    var cancelButton: String { localized("cancel_button") }

    var exportSheetTitle: String { localized("export_sheet_title") }
    var exportSheetSubtitle: String { localized("export_sheet_subtitle") }
    var exportCSVButton: String { localized("export_csvbutton") }
    var exportJSONButton: String { localized("export_jsonbutton") }
    var exportReadyNotice: String { localized("export_ready_notice") }

    var deleteConfirmTitle: String { localized("delete_confirm_title") }
    var deleteConfirmBody: String { localized("delete_confirm_body") }
    var deleteAllDataConfirmTitle: String { localized("delete_all_data_confirm_title") }
    var deleteAllDataConfirmBody: String { localized("delete_all_data_confirm_body") }
    var deleteConfirmAction: String { localized("delete_confirm_action") }

    var privacySheetBody: String { localized("privacy_sheet_body") }
    var termsSheetBody: String { localized("terms_sheet_body") }

    // MARK: - Complete Audit Surface for CI Zero-Jargon Tests

    static var allConsumerStrings: [String] {
        var collected: [String] = []
        for lang in AppLanguage.allCases {
            let s = SaviaStrings(lang)
            collected.append(contentsOf: [
                s.tabPlants, s.tabChat, s.tabSettings, s.cameraAddAccessibility,
                s.homeTitle, s.emptyStateTitle, s.emptyStateBody, s.emptyStateCameraCTA,
                s.emptyStateExploreSampleCTA, s.todaySubtitleAllElseHappy, s.allInTodayAboveLabel,
                s.keepingAnEyeOnTitle, s.recoveringDueLine, s.recoveringShortLabel,
                s.needsALookLine, s.smartSilenceTitle, s.smartSilenceSubtitle,
                s.checkCTA, s.journalLink, s.offlineBannerCaption, s.waterNowAccessibility,
                s.checkSoilLabel, s.pausedWateringHint, s.addedTodayLabel, s.openChatAccessibility,
                s.persistenceSaveError, s.factSinceWatering, s.factUsualRhythm, s.factPerWatering,
                s.factPausedValue, s.factTodayValue, s.plantRhythmSectionTitle, s.plantCareJournalTitle,
                s.plantShowAllEntries, s.plantCheckSoilWithSaviaCTA, s.plantMenuAskSavia,
                s.plantMenuRemovePlant, s.plantRemoveConfirmTitle, s.plantRemoveConfirmBody,
                s.plantRemoveConfirmAction, s.plantMemoryFallback, s.chatDefaultTitle,
                s.chatWholeHomeScope, s.chatMenuRoomsHeader, s.chatMenuPlantsHeader,
                s.chatRoomScopePrefix, s.chatAllPlantsSubtitle, s.chatComposerPlaceholder,
                s.chatSendAccessibility, s.chatQuickCareAccessibility, s.chatAttachPhotoAccessibility,
                s.chatThinkingNote, s.chatRetryButton, s.chatChangeLink, s.chatAdjustInChat,
                s.chatRemoveEntry, s.chatAdjustPrefix, s.chatRemovedNotice, s.chatStepDone,
                s.chatStepRemindMe, s.chatConfirmDelete, s.chatKeepPlant, s.chatStillDampChip,
                s.chatSoilDryChip, s.chatSendPhotoChip, s.chatRetakePhotoChip, s.chatTodayLabel,
                s.chatRHSFootnote, s.chatEmptyPromptTitle, s.chatEmptyPromptSubtitle,
                s.chatQuickPromptRoomWater, s.chatQuickPromptFicusHelp, s.quickCareTitle,
                s.quickCareTakePhoto, s.quickCarePhotoLibrary, s.quickCareLogWatering,
                s.quickCareSoilDry, s.quickCareSoilDamp, s.quickCareOtherCare,
                s.quickCareSampleBlurry, s.quickCareSampleHealthy, s.cameraRetake, s.cameraClose,
                s.cameraCaptureTitle, s.cameraCaptureHint, s.cameraVeryLikely, s.cameraGoodMatch,
                s.cameraChooseFromLibrary, s.cameraTakeShot, s.cameraSampleShelfLabel,
                s.cameraIdentifyingLabel, s.cameraWhereDoesItLive, s.cameraAddNewRoomChip,
                s.cameraNewRoomPlaceholder, s.cameraAddRoomConfirm, s.cameraSaveAndAddAnother,
                s.cameraNotThisPlant, s.cameraOtherMatchesTitle, s.cameraCustomPlantPlaceholder,
                s.cameraUseCustomName, s.cameraAskSaviaToIdentify, s.cameraBlurryTitle,
                s.cameraBlurryFallbackBody, s.journalWhatSaviaRemembers, s.journalRecentCare,
                s.journalUpcoming, s.journalAskSaviaCTA, s.journalNoRecentCare, s.journalNoUpcoming,
                s.journalDefaultMemory, s.settingsTitle, s.settingsSectionAccount,
                s.settingsSectionPreferences, s.settingsSectionYourData, s.settingsSectionMembership,
                s.settingsSignedInSubtitle, s.settingsAppleAccountFallback,
                s.settingsDeleteFreshConfirmHint, s.settingsSignInTitle, s.settingsSignInSubtitle,
                s.settingsSignOut, s.settingsSignOutConfirmTitle, s.settingsSignOutConfirmBody,
                s.settingsLanguage, s.settingsReminders, s.settingsRemindersDailyPrefix,
                s.settingsQuietHours, s.settingsUnits, s.settingsExportJournal, s.settingsDeleteAccount,
                s.settingsDeleteAllData, s.settingsAboutVersion, s.settingsPrivacy, s.settingsTerms,
                s.settingsUpgradeTitle, s.settingsRestorePurchases, s.settingsManageSubscription,
                s.languageSheetTitle, s.languageSearchPlaceholder, s.languageEmptySearchTitle,
                s.languageInstantNote, s.remindersSheetTitle, s.quietHoursSheetTitle,
                s.quietHoursStartLabel, s.quietHoursEndLabel, s.unitsSheetTitle, s.doneButton,
                s.cancelButton, s.exportSheetTitle, s.exportSheetSubtitle, s.exportCSVButton,
                s.exportJSONButton, s.exportReadyNotice, s.deleteConfirmTitle, s.deleteConfirmBody,
                s.deleteAllDataConfirmTitle, s.deleteAllDataConfirmBody, s.deleteConfirmAction,
                s.privacySheetBody, s.termsSheetBody,
                s.plantCount(0), s.plantCount(1), s.plantCount(2), s.plantCount(5),
                s.dayCount(1), s.dayCount(2), s.dayCount(5), s.fractionalDayCount(1.5),
                s.reminderCount(1), s.reminderCount(2), s.reminderCount(5),
                s.todayWaterHeadline(1), s.todayWaterHeadline(2), s.todayWaterHeadline(5),
                s.todayDueHeadline(1), s.todayDueHeadline(2), s.todayDueHeadline(5),
                s.allPlantsHappyLine(1), s.allPlantsHappyLine(4), s.allPlantsHappyLine(5),
                s.daysSinceWateringLine(9), s.wateredDaysAgo(0), s.wateredDaysAgo(1), s.wateredDaysAgo(9),
                s.shownAboveSummary(names: ["Monstera"]),
                s.shownAboveSummary(names: ["Monstera", "Fiddle Leaf Fig"]),
                s.savedBatchProgress(1), s.savedBatchProgress(3),
                s.saveToRoom("Living Room"), s.waterAboutVolume("490 ml"),
                s.wateredVolume("490 ml"), s.wateredAboutVolume("490 ml"),
                s.askAboutPlant("Fiddle Leaf Fig"),
                s.plantDetailSoilCheckPrompt("Fiddle Leaf Fig"),
                s.restingStatusSentence(depthText: "5 cm"),
                s.readyToWaterStatusSentence(volumeText: "490 ml"),
                s.healthyStatusSentence(nextCheckDays: 4),
                s.rhythmRangeLabel(min: 8, max: 10),
                s.rhythmLearnedFootnote(count: 8),
                s.chatContextMemoryLine(waterings: 8, photos: 3),
                s.carePlanSummary(intervalDays: 9, volumeMl: 490, unit: .metric),
                s.carePlanSummary(intervalDays: 9, volumeMl: 490, unit: .imperial),
                s.carePlanSummary(intervalDays: 6, volumeMl: nil, unit: .metric),
                s.timeAwareGreeting(at: Date(timeIntervalSince1970: 1_765_441_800)),
                s.timeAwareGreeting(at: Date(timeIntervalSince1970: 1_765_488_600))
            ])
        }
        return collected
    }
}
