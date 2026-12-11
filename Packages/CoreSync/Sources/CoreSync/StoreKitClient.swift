import CoreDomain
import Dependencies
import DependenciesMacros
import Foundation
import StoreKit

/// Minimal StoreKit 2 product summary safe for consumer UI display.
public struct SubscriptionOffer: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let displayPrice: String
    public let periodDescription: String

    public init(
        id: String,
        displayName: String,
        displayPrice: String,
        periodDescription: String
    ) {
        self.id = id
        self.displayName = displayName
        self.displayPrice = displayPrice
        self.periodDescription = periodDescription
    }
}

public struct SubscriptionEntitlementStatus: Equatable, Hashable, Sendable {
    public let isProActive: Bool
    public let activeProductId: String?
    public let originalTransactionId: String?

    public init(
        isProActive: Bool = false,
        activeProductId: String? = nil,
        originalTransactionId: String? = nil
    ) {
        self.isProActive = isProActive
        self.activeProductId = activeProductId
        self.originalTransactionId = originalTransactionId
    }

    public static let free = SubscriptionEntitlementStatus()
}

/// StoreKit 2 In-App Purchase client (Guideline 3.1.1 compliant; zero PassKit/Apple Pay checkout).
@DependencyClient
public struct StoreKitClient: Sendable {
    public var fetchOffers: @Sendable () async throws -> [SubscriptionOffer]
    public var currentEntitlement: @Sendable () async -> SubscriptionEntitlementStatus = { .free }
    public var purchase: @Sendable (_ productId: String) async throws -> SubscriptionEntitlementStatus
    public var restorePurchases: @Sendable () async throws -> SubscriptionEntitlementStatus
}

extension StoreKitClient {
    /// Evaluates whether the consumer upgrade sheet may appear given server flags and remaining quota.
    public static func shouldShowPaywall(
        flags: FeatureFlagSet,
        dailyQuotaRemaining: Int?,
        entitlement: SubscriptionEntitlementStatus
    ) -> Bool {
        guard flags.aiPaywallEnabled else { return false }
        guard !entitlement.isProActive else { return false }
        if flags.aiDailyQuota < 0 {
            return false
        }
        if let remaining = dailyQuotaRemaining {
            return remaining <= 0
        }
        return false
    }

    public static var live: StoreKitClient {
        @Dependency(\.apiClient) var apiClient
        return .live(apiClient: apiClient)
    }

    public static func live(apiClient: APIClient) -> StoreKitClient {
        StoreKitClient(
            fetchOffers: { try await fetchLiveOffers() },
            currentEntitlement: { await fetchCurrentLiveEntitlement() },
            purchase: { productId in
                try await performLivePurchase(productId: productId, apiClient: apiClient)
            },
            restorePurchases: {
                try await performLiveRestore(apiClient: apiClient)
            }
        )
    }

    private static func fetchLiveOffers() async throws -> [SubscriptionOffer] {
        let products = try await Product.products(for: AppGroupConstants.SubscriptionProductID.all)
        return products.map { product in
            SubscriptionOffer(
                id: product.id,
                displayName: product.displayName,
                displayPrice: product.displayPrice,
                periodDescription: product.description
            )
        }
    }

    private static func fetchCurrentLiveEntitlement() async -> SubscriptionEntitlementStatus {
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               AppGroupConstants.SubscriptionProductID.all.contains(transaction.productID),
               transaction.revocationDate == nil {
                return SubscriptionEntitlementStatus(
                    isProActive: true,
                    activeProductId: transaction.productID,
                    originalTransactionId: String(transaction.originalID)
                )
            }
        }
        return .free
    }

    private static func performLivePurchase(
        productId: String,
        apiClient: APIClient
    ) async throws -> SubscriptionEntitlementStatus {
        let products = try await Product.products(for: [productId])
        guard let product = products.first else {
            throw SaviaError.purchaseFailed(reason: "Plan unavailable")
        }
        let result = try await product.purchase()
        switch result {
        case .success(let verification):
            switch verification {
            case .verified(let transaction):
                let serverActive = try await apiClient.verifyStoreKitTransaction(
                    verification.jwsRepresentation
                )
                await transaction.finish()
                return SubscriptionEntitlementStatus(
                    isProActive: serverActive,
                    activeProductId: transaction.productID,
                    originalTransactionId: String(transaction.originalID)
                )
            case .unverified:
                throw SaviaError.purchaseFailed(reason: "Verification incomplete")
            }
        case .userCancelled:
            throw SaviaError.purchaseCancelled
        case .pending:
            return .free
        @unknown default:
            throw SaviaError.purchaseFailed(reason: "Unexpected status")
        }
    }

    private static func performLiveRestore(
        apiClient: APIClient
    ) async throws -> SubscriptionEntitlementStatus {
        try await AppStore.sync()
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               AppGroupConstants.SubscriptionProductID.all.contains(transaction.productID),
               transaction.revocationDate == nil {
                let serverActive = try await apiClient.verifyStoreKitTransaction(
                    result.jwsRepresentation
                )
                return SubscriptionEntitlementStatus(
                    isProActive: serverActive,
                    activeProductId: transaction.productID,
                    originalTransactionId: String(transaction.originalID)
                )
            }
        }
        return .free
    }

    /// Deterministic sandbox mock client for Simulator & local tests.
    public static func mock(initiallyPro: Bool = false) -> StoreKitClient {
        actor MockState {
            var status: SubscriptionEntitlementStatus
            init(initiallyPro: Bool) {
                self.status = initiallyPro
                    ? SubscriptionEntitlementStatus(
                        isProActive: true,
                        activeProductId: AppGroupConstants.SubscriptionProductID.monthlyPro,
                        originalTransactionId: "mock-tx-1001"
                    )
                    : .free
            }
            func activate(productId: String) -> SubscriptionEntitlementStatus {
                status = SubscriptionEntitlementStatus(
                    isProActive: true,
                    activeProductId: productId,
                    originalTransactionId: "mock-tx-1001"
                )
                return status
            }
        }

        let state = MockState(initiallyPro: initiallyPro)
        return StoreKitClient(
            fetchOffers: {
                [
                    SubscriptionOffer(
                        id: AppGroupConstants.SubscriptionProductID.monthlyPro,
                        displayName: "Savia Plus Monthly",
                        displayPrice: "$4.99",
                        periodDescription: "Billed monthly"
                    ),
                    SubscriptionOffer(
                        id: AppGroupConstants.SubscriptionProductID.annualPro,
                        displayName: "Savia Plus Annual",
                        displayPrice: "$39.99",
                        periodDescription: "Billed yearly"
                    )
                ]
            },
            currentEntitlement: {
                await state.status
            },
            purchase: { productId in
                await state.activate(productId: productId)
            },
            restorePurchases: {
                await state.status
            }
        )
    }
}

extension StoreKitClient: DependencyKey {
    public static var liveValue: StoreKitClient {
        let environment = AppEnvironment.load()
        return environment.apiMode == .mock ? .mock() : .live
    }

    public static var previewValue: StoreKitClient {
        .mock()
    }
}

extension DependencyValues {
    public var storeKitClient: StoreKitClient {
        get { self[StoreKitClient.self] }
        set { self[StoreKitClient.self] = newValue }
    }
}
