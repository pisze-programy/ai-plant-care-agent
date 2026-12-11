import Foundation

/// Typed Savia domain errors carrying calm, everyday consumer copy in EN and PL.
/// Never surfaces model names, HTTP internals, database names, or developer jargon to users.
public enum SaviaError: Error, Equatable, Hashable, Sendable {
    case offline
    case unauthorized
    case rateLimited(retryAfterSeconds: Int?)
    case requestInFlight
    case photoUnreadable
    case photoTooLarge
    case serverUnavailable
    case invalidRequest(reason: String)
    case decodingFailed
    case persistenceFailure(reason: String)
    case notFound
    case accountDeletionRequiresFreshSignIn
    case notificationPermissionDenied
    case purchaseCancelled
    case purchaseFailed(reason: String)

    /// Warm, zero-jargon consumer description safe for direct UI presentation.
    public func consumerMessage(in language: AppLanguage) -> String {
        let pair = Self.localizedMessages[messageCategory] ?? (
            en: "Something went wrong. Please try again.",
            pl: "Coś poszło nie tak. Spróbuj ponownie."
        )
        return language == .pl ? pair.pl : pair.en
    }

    private enum MessageCategory {
        case offline, unauthorized, rateLimited, requestInFlight
        case photoUnreadable, photoTooLarge, serverUnavailable, invalidRequest
        case decodingFailed, persistenceFailure, notFound, freshSignIn
        case notificationDenied, purchaseCancelled, purchaseFailed
    }

    private var messageCategory: MessageCategory {
        if let network = networkCategory { return network }
        if let mediaOrAccount = mediaOrAccountCategory { return mediaOrAccount }
        return .purchaseFailed
    }

    private var networkCategory: MessageCategory? {
        switch self {
        case .offline: return .offline
        case .unauthorized: return .unauthorized
        case .rateLimited: return .rateLimited
        case .requestInFlight: return .requestInFlight
        case .serverUnavailable: return .serverUnavailable
        case .invalidRequest: return .invalidRequest
        case .decodingFailed: return .decodingFailed
        default: return nil
        }
    }

    private var mediaOrAccountCategory: MessageCategory? {
        switch self {
        case .photoUnreadable: return .photoUnreadable
        case .photoTooLarge: return .photoTooLarge
        case .persistenceFailure: return .persistenceFailure
        case .notFound: return .notFound
        case .accountDeletionRequiresFreshSignIn: return .freshSignIn
        case .notificationPermissionDenied: return .notificationDenied
        case .purchaseCancelled: return .purchaseCancelled
        case .purchaseFailed: return .purchaseFailed
        default: return nil
        }
    }

    private static let localizedMessages: [MessageCategory: (en: String, pl: String)] = [
        .offline: (
            en: "You are offline right now. Your update is saved on this iPhone and will sync automatically.",
            pl: "Brak połączenia z internetem. Zapisaliśmy zmianę na tym iPhonie i zsynchronizujemy ją automatycznie."
        ),
        .unauthorized: (
            en: "Please sign in with Apple again to continue cloud backup.",
            pl: "Zaloguj się ponownie przez Apple, aby kontynuować kopię w chmurze."
        ),
        .rateLimited: (
            en: "Savia is catching its breath for a moment. Please try again shortly.",
            pl: "Savia potrzebuje chwili przerwy. Spróbuj ponownie za moment."
        ),
        .requestInFlight: (
            en: "Savia is already finishing your previous update.",
            pl: "Savia kończy już Twoją poprzednią wiadomość."
        ),
        .photoUnreadable: (
            en: "Could not read that photo clearly. Please try taking another shot in good light.",
            pl: "Nie udało się odczytać tego zdjęcia. Spróbuj zrobić kolejne w dobrym świetle."
        ),
        .photoTooLarge: (
            en: "That photo could not be prepared right now. Please retake it slightly closer.",
            pl: "Nie udało się przygotować tego zdjęcia. Spróbuj zrobić je ponownie nieco bliżej."
        ),
        .serverUnavailable: (
            en: "Savia could not reach cloud care right now. Your saved plants stay available here.",
            pl: "Nie udało się teraz połączyć z usługą Savia. Twoje zapisane rośliny są dostępne lokalnie."
        ),
        .invalidRequest: (
            en: "Something in that request could not be completed. Please try again.",
            pl: "Nie udało się wykonać tej czynności. Spróbuj ponownie."
        ),
        .decodingFailed: (
            en: "We received an unexpected reply. Please try once more.",
            pl: "Otrzymaliśmy nieoczekiwaną odpowiedź. Spróbuj jeszcze raz."
        ),
        .persistenceFailure: (
            en: "Could not save that change on this device right now.",
            pl: "Nie udało się teraz zapisać zmiany na tym urządzeniu."
        ),
        .notFound: (
            en: "That plant entry is no longer here.",
            pl: "Nie znaleziono tego wpisu rośliny."
        ),
        .freshSignIn: (
            en: "Confirm with Sign in with Apple to permanently delete your account and plant data.",
            pl: "Potwierdź przez Apple, aby trwale usunąć swoje konto i dane roślin."
        ),
        .notificationDenied: (
            en: "Morning check-in reminders are turned off in iPhone Settings.",
            pl: "Poranne przypomnienia są wyłączone w Ustawieniach iPhone'a."
        ),
        .purchaseCancelled: (
            en: "No changes were made to your plan.",
            pl: "Nie wprowadzono żadnych zmian w Twoim planie."
        ),
        .purchaseFailed: (
            en: "Could not complete that subscription update right now.",
            pl: "Nie udało się teraz zaktualizować subskrypcji."
        )
    ]
}
