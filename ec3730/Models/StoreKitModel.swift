import Combine
import Foundation
import StoreKit
import UIKit

enum MoreStoreKitError: Error {
    case NotPurchased
}

enum PurchaseGroup: CaseIterable {
    case whois
    case webRisk
    case monapi

    /// Display order, with the default purchase first.
    var productIDs: [String] {
        switch self {
        case .whois:
            return ["whois.monthly.auto", "whois.yearly.auto", "whois.onetime"]
        case .webRisk:
            return ["googlewebrisk.onetime"]
        case .monapi:
            return ["monapi.monthly.auto", "monapi.yearly.auto", "monapi.onetime"]
        }
    }

    static let allProductIDs = Set(allCases.flatMap(\.productIDs))
}

@MainActor
final class StoreKitModel: ObservableObject {
    static let shared = StoreKitModel()

    enum PurchaseOutcome {
        case purchased
        case pending
        case cancelled
    }

    @Published private(set) var products = [String: Product]()
    @Published private(set) var purchasedIdentifiers = Set<String>()
    @Published private(set) var isLoadingProducts = false
    @Published private(set) var isProcessing = false
    @Published private(set) var hasCheckedEntitlements = false

    private var updates: Task<Void, Never>?
    private var storefrontUpdates: Task<Void, Never>?
    private var refresh: Task<Void, Never>?
    private var expiration: Task<Void, Never>?
    private var productsNeedReload = false

    func start() {
        guard updates == nil else { return }

        updates = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                guard case let .verified(transaction) = result,
                      PurchaseGroup.allProductIDs.contains(transaction.productID) else { continue }
                await self.process(transaction)
            }
        }
        storefrontUpdates = Task { [weak self] in
            for await _ in Storefront.updates {
                guard let self else { return }
                // Stop displaying prices from the previous storefront while the catalog reloads.
                self.products = [:]
                await self.loadProducts()
            }
        }
        Task { await refreshEntitlements() }
        Task { await loadProducts() }
    }

    deinit {
        updates?.cancel()
        storefrontUpdates?.cancel()
        expiration?.cancel()
    }

    func products(for group: PurchaseGroup) -> [Product] {
        group.productIDs.compactMap { products[$0] }
    }

    func owns(_ group: PurchaseGroup) -> Bool {
        !purchasedIdentifiers.isDisjoint(with: group.productIDs)
    }

    func loadProducts() async {
        guard !isLoadingProducts else {
            productsNeedReload = true
            return
        }
        isLoadingProducts = true
        defer { isLoadingProducts = false }

        repeat {
            productsNeedReload = false
            do {
                let available = try await Product.products(for: PurchaseGroup.allProductIDs)
                // A storefront change during this request requires a fresh catalog.
                if !productsNeedReload {
                    products = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0) })
                }
            } catch {
                // Keep previously loaded prices. The purchase screens offer a retry for missing products.
                print("Failed to load products: \(error.localizedDescription)")
            }
        } while productsNeedReload
    }

    func purchase(_ product: Product) async throws -> PurchaseOutcome {
        guard !isProcessing else { return .cancelled }
        guard PurchaseGroup.allProductIDs.contains(product.id) else {
            throw DataFeedError.invalidProduct(id: product.id)
        }

        isProcessing = true
        defer { isProcessing = false }

        let purchaseResult: Product.PurchaseResult
        do {
            if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
                purchaseResult = try await product.purchase(confirmIn: scene)
            } else {
                purchaseResult = try await product.purchase()
            }
        } catch StoreKitError.userCancelled {
            return .cancelled
        }

        switch purchaseResult {
        case let .success(result):
            let transaction = try result.payloadValue
            guard transaction.productID == product.id else {
                throw DataFeedError.invalidProduct(id: transaction.productID)
            }
            await process(transaction)
            return .purchased
        case .userCancelled:
            return .cancelled
        case .pending:
            return .pending
        @unknown default:
            throw StoreKitError.unknown
        }
    }

    func restore() async throws {
        guard !isProcessing else { return }
        isProcessing = true
        defer { isProcessing = false }

        try await AppStore.sync()
        await refreshEntitlements()
    }

    private func process(_ transaction: Transaction) async {
        await refreshEntitlements()
        await transaction.finish()
    }

    func refreshEntitlements() async {
        // Serialize snapshots so a foreground refresh can't overwrite a newer purchase or refund.
        let previous = refresh
        let task = Task {
            await previous?.value
            await readEntitlements()
        }
        refresh = task
        await task.value
    }

    private func readEntitlements() async {
        var identifiers = Set<String>()
        var nextExpiration: Date?
        // StoreKit includes subscriptions in billing grace and excludes expired subscriptions.
        for await result in Transaction.currentEntitlements {
            guard case let .verified(transaction) = result,
                  PurchaseGroup.allProductIDs.contains(transaction.productID),
                  transaction.revocationDate == nil, !transaction.isUpgraded else { continue }

            identifiers.insert(transaction.productID)
            if let date = transaction.expirationDate, date > Date() {
                nextExpiration = min(nextExpiration ?? date, date)
            }
        }

        if purchasedIdentifiers != identifiers {
            purchasedIdentifiers = identifiers
        }
        if !hasCheckedEntitlements {
            hasCheckedEntitlements = true
        }

        expiration?.cancel()
        if let nextExpiration {
            expiration = Task { [weak self] in
                let delay = max(0, nextExpiration.timeIntervalSinceNow)
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await self?.refreshEntitlements()
            }
        }
    }
}
