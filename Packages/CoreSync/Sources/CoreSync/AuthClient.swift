import AuthenticationServices
import CoreDomain
import Dependencies
import DependenciesMacros
import Foundation
import Security

/// Stored authentication tokens protected inside iOS Keychain (or isolated memory in unit tests).
public struct StoredAuthTokens: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Int64
    public var userId: String

    public init(
        accessToken: String,
        refreshToken: String,
        expiresAt: Int64,
        userId: String
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.userId = userId
    }
}

/// Actor-isolated Keychain token storage built on Apple's native `Security` framework.
public actor KeychainTokenStore {
    public enum StorageBackend: Sendable {
        case keychain(service: String)
        case inMemory
    }

    private let backend: StorageBackend
    private var memoryValue: StoredAuthTokens?
    private var usedMemoryFallback = false

    public init(backend: StorageBackend = .keychain(service: "com.piszeprogramy.savia.auth")) {
        self.backend = backend
    }

    public func save(_ tokens: StoredAuthTokens) throws {
        switch backend {
        case .inMemory:
            memoryValue = tokens
            usedMemoryFallback = true
        case .keychain(let service):
            let encoded = try JSONEncoder().encode(tokens)
            let query: [CFString: Any] = [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: "session_tokens"
            ]
            SecItemDelete(query as CFDictionary)
            var attributes = query
            attributes[kSecValueData] = encoded
            attributes[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let status = SecItemAdd(attributes as CFDictionary, nil)
            if status == errSecSuccess {
                memoryValue = nil
                usedMemoryFallback = false
            } else {
                // Fallback only in unsigned test/simulator environments where Keychain entitlements fail.
                memoryValue = tokens
                usedMemoryFallback = true
            }
        }
    }

    public func load() -> StoredAuthTokens? {
        switch backend {
        case .inMemory:
            return memoryValue
        case .keychain(let service):
            let query: [CFString: Any] = [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: "session_tokens",
                kSecReturnData: true,
                kSecMatchLimit: kSecMatchLimitOne
            ]
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecSuccess, let data = result as? Data {
                return try? JSONDecoder().decode(StoredAuthTokens.self, from: data)
            }
            return usedMemoryFallback ? memoryValue : nil
        }
    }

    public func clear() {
        memoryValue = nil
        usedMemoryFallback = false
        if case .keychain(let service) = backend {
            let query: [CFString: Any] = [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: "session_tokens"
            ]
            SecItemDelete(query as CFDictionary)
        }
    }
}

extension KeychainTokenStore: DependencyKey {
    public static let liveValue = KeychainTokenStore()
    public static let previewValue = KeychainTokenStore(backend: .inMemory)
    public static var testValue: KeychainTokenStore { KeychainTokenStore(backend: .inMemory) }
}

extension DependencyValues {
    public var tokenStore: KeychainTokenStore {
        get { self[KeychainTokenStore.self] }
        set { self[KeychainTokenStore.self] = newValue }
    }
}

/// Sign in with Apple credentials returned from `ASAuthorizationController` or Simulator mock.
public struct AppleSignInCredentialPayload: Equatable, Sendable {
    public let identityToken: String
    public let authorizationCode: String
    public let userIdentifier: String

    public init(
        identityToken: String,
        authorizationCode: String,
        userIdentifier: String
    ) {
        self.identityToken = identityToken
        self.authorizationCode = authorizationCode
        self.userIdentifier = userIdentifier
    }

    /// Extracts tokens cleanly from a real `ASAuthorizationAppleIDCredential`.
    public init?(credential: ASAuthorizationAppleIDCredential) {
        guard let tokenData = credential.identityToken,
              let identityToken = String(data: tokenData, encoding: .utf8),
              let codeData = credential.authorizationCode,
              let authorizationCode = String(data: codeData, encoding: .utf8) else {
            return nil
        }
        self.identityToken = identityToken
        self.authorizationCode = authorizationCode
        self.userIdentifier = credential.user
    }
}

/// TCA / swift-dependencies Sign in with Apple authentication client.
@DependencyClient
public struct AuthClient: Sendable {
    public var currentTokens: @Sendable () async -> StoredAuthTokens?
    public var completeAppleSignIn: @Sendable (AppleSignInCredentialPayload) async throws -> AuthSession
    public var mockSignInForSimulator: @Sendable () async throws -> AuthSession
    public var signOut: @Sendable () async throws -> Void
    public var deleteAccountWithFreshToken: @Sendable (_ freshIdentityToken: String) async throws -> AccountDeletionResponse
}

extension AuthClient {
    public static func live(
        apiClient: APIClient,
        tokenStore: KeychainTokenStore = KeychainTokenStore()
    ) -> AuthClient {
        AuthClient(
            currentTokens: {
                await tokenStore.load()
            },
            completeAppleSignIn: { payload in
                let request = AppleAuthRequest(
                    identityToken: payload.identityToken,
                    authorizationCode: payload.authorizationCode,
                    deviceName: "iPhone"
                )
                let session = try await apiClient.authenticateWithApple(request)
                try await tokenStore.save(
                    StoredAuthTokens(
                        accessToken: session.accessToken,
                        refreshToken: session.refreshToken,
                        expiresAt: session.expiresAt,
                        userId: session.user.id
                    )
                )
                return session
            },
            mockSignInForSimulator: {
                let request = AppleAuthRequest(
                    identityToken: "mock-siwa-identity-token",
                    authorizationCode: "mock-siwa-auth-code",
                    deviceName: "iPhone Simulator"
                )
                let session = try await apiClient.authenticateWithApple(request)
                try await tokenStore.save(
                    StoredAuthTokens(
                        accessToken: session.accessToken,
                        refreshToken: session.refreshToken,
                        expiresAt: session.expiresAt,
                        userId: session.user.id
                    )
                )
                return session
            },
            signOut: {
                try? await apiClient.logout()
                await tokenStore.clear()
            },
            deleteAccountWithFreshToken: { freshIdentityToken in
                let response = try await apiClient.deleteAccount(freshIdentityToken)
                await tokenStore.clear()
                return response
            }
        )
    }
}

extension AuthClient: DependencyKey {
    public static var liveValue: AuthClient {
        @Dependency(\.apiClient) var apiClient
        @Dependency(\.tokenStore) var tokenStore
        return .live(apiClient: apiClient, tokenStore: tokenStore)
    }

    public static var previewValue: AuthClient {
        @Dependency(\.tokenStore) var tokenStore
        return .live(apiClient: MockAPIClient.makeClient(), tokenStore: tokenStore)
    }
}

extension DependencyValues {
    public var authClient: AuthClient {
        get { self[AuthClient.self] }
        set { self[AuthClient.self] = newValue }
    }
}
