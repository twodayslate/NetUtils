import CloudKit
import Combine
import Foundation
import StoreKit
import UIKit

enum MoreStoreKitError: Error {
    case NotPurchased
}

enum PurchaseGroup: CaseIterable {
    case credits
    case whois
    case webRisk
    case monapi

    /// Display order, with the default purchase first.
    var productIDs: [String] {
        switch self {
        case .credits:
            return CreditCatalog.activeProductIDs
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
    static var shared = StoreKitModel()

    typealias Purchase = @MainActor (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult
    typealias PollDelay = @Sendable (Duration) async throws -> Void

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
    /// Consumable packs only appear in transaction history. Nil means the first scan is incomplete.
    @Published private(set) var hasPurchaseHistory: Bool?
    @Published private(set) var creditError: String?
    @Published private(set) var convertedLegacyProducts: Set<String>

    private let requests: PurchaseRequestCoordinator
    private var requestChanges: AnyCancellable?

    let wallet: CreditWallet
    var creditBalance: Int? {
        wallet.balance
    }

    private let defaults: UserDefaults
    private let purchaseProduct: Purchase
    private let pollDelay: PollDelay
    private var walletChanges: AnyCancellable?
    private var appliedGrants = Set<String>()
    private var accountObserver: NSObjectProtocol?

    init(wallet: CreditWallet? = nil, defaults: UserDefaults = .standard,
         pendingStore: PendingPurchaseStore = .shared, pollDelay: PollDelay? = nil, purchaseProduct: Purchase? = nil) {
        self.wallet = wallet ?? CreditWallet()
        self.defaults = defaults
        requests = PurchaseRequestCoordinator(wallet: self.wallet, storage: pendingStore, defaults: defaults)
        self.pollDelay = pollDelay ?? { try await Task.sleep(for: $0) }
        self.purchaseProduct = purchaseProduct ?? Self.purchaseFromAppStore
        convertedLegacyProducts = Set(defaults.stringArray(forKey: "credits.convertedLegacyProducts") ?? [])
        requestChanges = requests.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        walletChanges = self.wallet.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in
            self?.objectWillChange.send()
        }
        accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.appliedGrants.removeAll()
                await self?.refreshEntitlements()
            }
        }
    }

    private var updates: Task<Void, Never>?
    private var storefrontUpdates: Task<Void, Never>?
    private var refresh: Task<Void, Never>?
    private var expiration: Task<Void, Never>?
    private var deliveryCheck: Task<Void, Never>?
    private var productsNeedReload = false

    func start<Updates: AsyncSequence>(observing source: Updates = Transaction.updates)
        where Updates.Element == VerificationResult<Transaction>, Updates.Failure == Never {
        guard updates == nil else { return }

        updates = transactionListener(for: source)
        storefrontUpdates = Task { [weak self] in
            for await _ in Storefront.updates {
                guard let self else { return }
                // Stop displaying prices from the previous storefront while the catalog reloads.
                self.products = [:]
                await self.loadProducts()
            }
        }
        // Register the launch snapshot before callers can wait for history or
        // queue a second refresh. The StoreKit reads themselves stay asynchronous.
        enqueueRefresh()
        Task { await loadProducts() }
    }

    func transactionListener<Updates: AsyncSequence>(for source: Updates) -> Task<Void, Never>
        where Updates.Element == VerificationResult<Transaction>, Updates.Failure == Never {
        Task { [weak self] in
            for await result in source {
                guard let self else { return }
                guard case let .verified(transaction) = result,
                      PurchaseGroup.allProductIDs.contains(transaction.productID) else { continue }
                await self.process(transaction)
            }
        }
    }

    deinit {
        updates?.cancel()
        storefrontUpdates?.cancel()
        expiration?.cancel()
        deliveryCheck?.cancel()
        if let accountObserver { NotificationCenter.default.removeObserver(accountObserver) }
    }

    func products(for group: PurchaseGroup) -> [Product] {
        group.productIDs.compactMap { products[$0] }
    }

    func owns(_ group: PurchaseGroup) -> Bool {
        !purchasedIdentifiers.isDisjoint(with: group.productIDs)
    }

    func hasLegacyAccessAwaitingConversion(_ group: PurchaseGroup) -> Bool {
        group.productIDs.contains { purchasedIdentifiers.contains($0) && !convertedLegacyProducts.contains($0) }
    }

    func canUseHostedService(id: String, group: PurchaseGroup) -> Bool {
        if hasLegacyAccessAwaitingConversion(group) { return true }
        guard let charge = CreditCatalog.serviceCharges[id], let balance = creditBalance else { return false }
        return balance >= charge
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
        guard CreditCatalog.activeProductIDs.contains(product.id) else {
            throw DataFeedError.invalidProduct(id: product.id)
        }

        isProcessing = true
        defer { isProcessing = false }

        try await requests.load()
        let options = try await wallet.purchaseOptions()
        guard let account = wallet.accountToken else { throw CreditError.unavailable }
        guard let checkout = try await requests.begin(product.id, account: account) else {
            await refreshEntitlements()
            return .pending
        }
        defer {
            requests.stopTracking(checkout)
            monitorPendingDeliveries()
        }
        do {
            switch try await purchaseProduct(product, options) {
            case let .success(result):
                let transaction = try result.payloadValue
                return try await handleSuccess(transaction, product: product, checkout: checkout)
            case .userCancelled:
                await requests.release(checkout)
                return .cancelled
            case .pending:
                return await waitForDelivery(checkout)
            @unknown default:
                throw StoreKitError.unknown
            }
        } catch {
            await requests.release(checkout)
            if case StoreKitError.userCancelled = error { return .cancelled }
            throw error
        }
    }

    private func handleSuccess(_ transaction: Transaction, product: Product,
                               checkout: PurchaseRequestCoordinator.Checkout) async throws -> PurchaseOutcome {
        guard matchesPurchase(transaction, product: product) else {
            throw DataFeedError.invalidProduct(id: transaction.productID)
        }
        if transaction.productID != product.id {
            // A deferred duration change returns the *current* plan. No new
            // receipt is due until renewal, even if status is temporarily offline.
            guard try await wallet.accepts(transaction) else { throw CreditError.accountChanged }
        } else {
            guard await SubscriptionDelivery.status(for: transaction) != .unconfirmed else {
                return await waitForDelivery(checkout, verificationID: transaction.id)
            }
            guard try await reconcile(transaction) else { throw CreditError.accountChanged }
        }
        await requests.release(checkout)
        await refreshEntitlements()
        return .purchased
    }

    private func waitForDelivery(_ checkout: PurchaseRequestCoordinator.Checkout,
                                 verificationID: UInt64? = nil) async -> PurchaseOutcome {
        await requests.wait(checkout, verificationID: verificationID)
        await refreshEntitlements()
        return requests.isActive(checkout) ? .pending : .purchased
    }

    private static func purchaseFromAppStore(_ product: Product, options: Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult {
        if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
            return try await product.purchase(confirmIn: scene, options: options)
        }
        return try await product.purchase(options: options)
    }

    private func matchesPurchase(_ transaction: Transaction, product: Product) -> Bool {
        if transaction.productID == product.id { return true }
        // Deferred plan changes return the current plan's transaction. Grant
        // only that verified paid period; the new plan grants on renewal.
        guard let subscription = product.subscription else { return false }
        return transaction.productType == .autoRenewable &&
            transaction.subscriptionGroupID == subscription.subscriptionGroupID &&
            CreditCatalog.subscription(for: transaction.productID) != nil
    }

    func restore() async throws {
        guard !isProcessing else { return }
        isProcessing = true
        defer { isProcessing = false }

        try await AppStore.sync()
        await refreshEntitlements()
        if let creditError {
            throw DataFeedError.custom(description: creditError, reason: nil, suggestion: nil, help: nil)
        }
    }

    private func process(_ transaction: Transaction) async {
        try? await requests.load()
        guard await SubscriptionDelivery.status(for: transaction) != .unconfirmed else { return }
        do {
            _ = try await reconcile(transaction)
        } catch {
            creditError = CreditError.message(for: error)
        }
        await refreshEntitlements()
    }

    private func reconcile(_ transaction: Transaction) async throws -> Bool {
        // StoreKit history spans iCloud wallets. Leave foreign receipts untouched,
        // including unfinished purchases their original wallet still needs to grant.
        guard try await wallet.accepts(transaction) else { return false }
        try await grant(transaction)
        await requests.complete(transaction)
        await transaction.finish()
        return true
    }

    private func grant(_ transaction: Transaction) async throws {
        let purchase = transaction.creditPurchase
        let mutations = CreditGrantPlanner.grants(for: purchase)
        let pending = mutations.filter { !appliedGrants.contains($0.id + (purchase.revoked ? ":revoked" : ":granted")) }
        for mutation in pending {
            let key = mutation.id + (purchase.revoked ? ":revoked" : ":granted")
            _ = try await wallet.apply(mutation, transaction: transaction)
            appliedGrants.insert(key)
        }
        if !mutations.isEmpty, !purchase.revoked, !CreditCatalog.activeProductIDs.contains(transaction.productID) {
            convertedLegacyProducts.insert(transaction.productID)
            defaults.set(Array(convertedLegacyProducts), forKey: "credits.convertedLegacyProducts")
        }
    }

    func waitForPurchaseHistory() async {
        guard hasPurchaseHistory == nil, refresh != nil else { return }
        // An offer needs the StoreKit result, even if iCloud is still loading the balance.
        for await history in $hasPurchaseHistory.values where history != nil { return }
    }

    func refreshEntitlements() async {
        await enqueueRefresh().value
    }

    @discardableResult
    private func enqueueRefresh() -> Task<Void, Never> {
        // Serialize snapshots so a foreground refresh can't overwrite a newer purchase or refund.
        let previous = refresh
        let task = Task {
            await previous?.value
            await readEntitlements()
        }
        refresh = task
        return task
    }

    // A delivery can reach the unfinished queue without waking the update
    // listener. Back off while approval is pending and stop when it resolves.
    private func monitorPendingDeliveries() {
        guard updates != nil, hasPendingPurchase || requests.needsRefresh else {
            deliveryCheck?.cancel()
            deliveryCheck = nil
            return
        }
        guard deliveryCheck == nil else { return }
        deliveryCheck = Task { [weak self, pollDelay] in
            var delay = 1
            while !Task.isCancelled {
                do { try await pollDelay(.seconds(delay)) } catch { return }
                guard let self else { return }
                guard self.hasPendingPurchase || self.requests.needsRefresh else {
                    self.deliveryCheck = nil
                    return
                }
                await self.checkPendingDeliveries()
                delay = min(300, delay * 2)
            }
        }
    }

    private func checkPendingDeliveries() async {
        for await result in Transaction.unfinished {
            guard !Task.isCancelled else { return }
            guard case let .verified(transaction) = result, requests.matchingKey(for: transaction) != nil else { continue }
            await process(transaction)
        }
        guard !Task.isCancelled else { return }
        if requests.needsRefresh {
            await refreshEntitlements()
            return
        }
        guard hasPendingPurchase else { return }
        if await requests.sharedStateChanged() {
            await refreshEntitlements()
            return
        }
        // An older client (or a failed release) can leave the request intact
        // after finishing the delivery. Check only the affected products.
        for id in CreditCatalog.activeProductIDs where isPurchasePending(id) {
            guard case let .verified(transaction)? = await Transaction.latest(for: id),
                  requests.matchingKey(for: transaction) != nil else { continue }
            if transaction.revocationDate == nil {
                guard let first = CreditGrantPlanner.grants(for: transaction.creditPurchase).first else { continue }
                let granted = try? await wallet.hasGrant(id: first.id, for: transaction)
                guard granted == true else { continue }
            }
            await refreshEntitlements()
            return
        }
    }
}

// MARK: - Purchase history

extension StoreKitModel {
    private func readEntitlements() async {
        try? await requests.load()
        // Use one status per transaction throughout this snapshot, even if
        // approval arrives between the unfinished and current entitlement scans.
        var statuses = [UInt64: SubscriptionDelivery]()
        func status(for transaction: Transaction) async -> SubscriptionDelivery {
            if let cached = statuses[transaction.id] { return cached }
            let result = await SubscriptionDelivery.status(for: transaction)
            statuses[transaction.id] = result
            return result
        }

        var identifiers = Set<String>()
        var transactions = [UInt64: Transaction]()
        var pendingEntitlements = Set<UInt64>()
        var nextExpiration: Date?
        for await result in Transaction.unfinished {
            guard case let .verified(transaction) = result,
                  PurchaseGroup.allProductIDs.contains(transaction.productID),
                  await status(for: transaction) != .unconfirmed else { continue }
            transactions[transaction.id] = transaction
        }
        let delivered = Set(transactions.keys)

        // Use the same delivery snapshot for ownership and credit recovery.
        // StoreKit includes subscriptions in billing grace and excludes expired ones.
        for await result in Transaction.currentEntitlements {
            guard case let .verified(transaction) = result,
                  PurchaseGroup.allProductIDs.contains(transaction.productID),
                  transaction.revocationDate == nil, !transaction.isUpgraded,
                  await status(for: transaction) == .confirmed else { continue }
            if !delivered.contains(transaction.id), requests.matchingKey(for: transaction) != nil {
                pendingEntitlements.insert(transaction.id)
            } else {
                identifiers.insert(transaction.productID)
            }
            if !delivered.contains(transaction.id) { transactions[transaction.id] = transaction }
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

        var foundPurchases = !delivered.isEmpty || !identifiers.isEmpty
        for await result in Transaction.all {
            guard case let .verified(transaction) = result,
                  PurchaseGroup.allProductIDs.contains(transaction.productID) else { continue }
            if !foundPurchases, requests.matchingKey(for: transaction) == nil, await status(for: transaction) != .unconfirmed {
                foundPurchases = true
            }
            // Finish the queued delivery itself. Only a refund or upgrade in
            // history should supersede a transaction we already collected.
            if let existing = transactions[transaction.id] {
                guard existing.revocationDate == nil, transaction.revocationDate != nil || transaction.isUpgraded else { continue }
            }
            transactions[transaction.id] = transaction
        }
        if hasPurchaseHistory != foundPurchases {
            hasPurchaseHistory = foundPurchases
        }

        await wallet.refresh()
        try? await requests.refresh()
        // A wallet failure also matters when StoreKit returns no transactions.
        // Restore must not report success (or no purchases) while storage failed.
        creditError = wallet.message
        var finished = Set<Transaction>()
        for transaction in transactions.values {
            do {
                guard try await reconcileSnapshot(transaction, delivered: delivered.contains(transaction.id),
                                                  pendingEntitlement: pendingEntitlements.contains(transaction.id)) else { continue }
                if delivered.contains(transaction.id) { finished.insert(transaction) }
            } catch {
                creditError = CreditError.message(for: error)
            }
            if CreditCatalog.subscription(for: transaction.productID)?.schedule == .annual,
               let end = transaction.expirationDate, end > Date(), transaction.revocationDate == nil, !transaction.isUpgraded {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(secondsFromGMT: 0)!
                for month in 1 ..< 12 {
                    if let due = calendar.date(byAdding: .month, value: month, to: transaction.purchaseDate), due > Date(), due < end {
                        nextExpiration = min(nextExpiration ?? due, due)
                    }
                }
            }
        }

        // A successful finish() can leave the same delivery queued. Retry once
        // only for receipts reconciled by this wallet, without replaying grants.
        if !finished.isEmpty {
            for await result in Transaction.unfinished {
                guard case let .verified(transaction) = result, finished.contains(transaction) else { continue }
                await transaction.finish()
            }
        }

        await requests.publishOutstanding()
        monitorPendingDeliveries()
        scheduleRefresh(at: nextExpiration)
    }

    private func scheduleRefresh(at entitlementDeadline: Date?) {
        expiration?.cancel()
        if let nextExpiration = [entitlementDeadline, requests.deadline].compactMap({ $0 }).min() {
            expiration = Task { [weak self] in
                let delay = max(0, nextExpiration.timeIntervalSinceNow)
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await self?.refreshEntitlements()
            }
        }
    }

    private func reconcileSnapshot(_ transaction: Transaction, delivered: Bool, pendingEntitlement: Bool) async throws -> Bool {
        if delivered || transaction.reason == .renewal || transaction.revocationDate != nil
            || !CreditCatalog.activeProductIDs.contains(transaction.productID) {
            return try await reconcile(transaction)
        }

        // Another device can grant and finish an approval before we resume.
        // Check the exact grant only for outstanding requests and annual installments.
        let annual = CreditCatalog.subscription(for: transaction.productID)?.schedule == .annual
        guard annual || pendingEntitlement || requests.matchingKey(for: transaction) != nil,
              let first = CreditGrantPlanner.grants(for: transaction.creditPurchase).first,
              try await wallet.hasGrant(id: first.id, for: transaction) else { return false }

        if hasPurchaseHistory != true { hasPurchaseHistory = true }
        if pendingEntitlement { purchasedIdentifiers.insert(transaction.productID) }
        await requests.complete(transaction)
        // A finished purchase already funded the wallet. Only later annual installments can be due.
        if annual { try await grant(transaction) }
        return true
    }
}

// MARK: - Pending purchases

extension StoreKitModel {
    func isPurchasePending(_ productID: String, at date: Date = .now) -> Bool {
        requests.phase(productID, at: date) != nil
    }

    func pendingMessage(for productID: String) -> String? {
        switch requests.phase(productID) {
        case .checkingOut: String(localized: "Purchase in progress.")
        case .awaitingApproval: String(localized: "Purchase requested. Credits will appear here after approval.")
        case .verifying: String(localized: "Checking your purchase with the App Store.")
        case nil: nil
        }
    }

    var hasPendingPurchase: Bool { requests.hasPending }

    func canPurchase(_ product: Product) -> Bool {
        hasCheckedEntitlements && !isProcessing && wallet.accountToken != nil
            && !isPurchasePending(product.id)
    }
}

private extension Transaction {
    var creditPurchase: CreditPurchase {
        CreditPurchase(id: String(id), originalID: String(originalID), productID: productID,
                       purchasedAt: purchaseDate, expiresAt: expirationDate,
                       revoked: revocationDate != nil, upgraded: isUpgraded)
    }
}
