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

    // StoreKit sends approval through transaction updates, but no decline
    // callback. An unanswered Ask to Buy request expires after 24 hours.
    private static let pendingKey = "credits.pendingRequests"
    private static let requestLifetime = WalletPurchaseRequest.approvalLifetime
    @Published private var sharedRequests = WalletPurchaseRequests()
    @Published private var pendingRequests: [String: Date]
    private let pendingStore: PendingPurchaseStore
    private var loadedRequests = false

    // A history scan can overlap the purchase sheet, before StoreKit returns .pending.
    private var requesting: (key: String, request: WalletPurchaseRequest)?

    let wallet: CreditWallet
    var creditBalance: Int? {
        wallet.balance
    }

    private let defaults: UserDefaults
    private let purchaseProduct: Purchase
    private var walletChanges: AnyCancellable?
    private var appliedGrants = Set<String>()
    private var accountObserver: NSObjectProtocol?

    init(wallet: CreditWallet? = nil, defaults: UserDefaults = .standard,
         pendingStore: PendingPurchaseStore = .shared, purchaseProduct: Purchase? = nil) {
        self.wallet = wallet ?? CreditWallet()
        self.defaults = defaults
        self.pendingStore = pendingStore
        self.purchaseProduct = purchaseProduct ?? Self.purchaseFromAppStore
        pendingRequests = defaults.dictionary(forKey: Self.pendingKey) as? [String: Date] ?? [:]
        convertedLegacyProducts = Set(defaults.stringArray(forKey: "credits.convertedLegacyProducts") ?? [])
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
        Task { await refreshEntitlements() }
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

        // Check the device record even if a purchase starts before the initial refresh.
        try await loadPendingRequests()
        let options = try await wallet.purchaseOptions()
        guard let account = wallet.accountToken else { throw CreditError.unavailable }
        let claimKey = requestKey(product.id, account: account)
        if let start = pendingRequests[claimKey], start.addingTimeInterval(Self.requestLifetime) > .now {
            return .pending
        }

        // A cached balance or a device-local marker cannot serialize two checkouts.
        let request = WalletPurchaseRequest()
        let claims = try await updateRequests(.claim(claimKey, request))
        guard claims[claimKey]?.id == request.id else {
            await refreshEntitlements()
            return .pending
        }
        requesting = (claimKey, request)
        defer { requesting = nil }
        do {
            switch try await purchaseProduct(product, options) {
            case let .success(result):
                let transaction = try result.payloadValue
                guard matchesPurchase(transaction, product: product) else {
                    throw DataFeedError.invalidProduct(id: transaction.productID)
                }
                // Retrying a pending plan can return a signed success before approval.
                guard await deliveryStatus(transaction) != .unconfirmed else {
                    return await recordPendingPurchase()
                }
                guard try await reconcile(transaction) else { throw CreditError.accountChanged }
                // A deferred plan change may return the old plan's transaction.
                await releaseRequest(claimKey, id: request.id)
                await refreshEntitlements()
                return .purchased
            case .userCancelled:
                await releaseRequest(claimKey, id: request.id)
                return .cancelled
            case .pending:
                return await recordPendingPurchase()
            @unknown default:
                throw StoreKitError.unknown
            }
        } catch {
            await releaseRequest(claimKey, id: request.id)
            if case StoreKitError.userCancelled = error { return .cancelled }
            throw error
        }
    }

    private func recordPendingPurchase() async -> PurchaseOutcome {
        // Approval may already have arrived through Transaction.updates.
        if let requesting {
            pendingRequests[requesting.key] = requesting.request.start
            await savePendingRequests()
            _ = try? await updateRequests(.pending(requesting.key, requesting.request.id))
        }
        await refreshEntitlements()
        return requesting == nil ? .purchased : .pending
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
        try? await loadPendingRequests()
        guard await deliveryStatus(transaction) != .unconfirmed else { return }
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
        await completeRequest(for: transaction)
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
        // Serialize snapshots so a foreground refresh can't overwrite a newer purchase or refund.
        let previous = refresh
        let task = Task {
            await previous?.value
            await readEntitlements()
        }
        refresh = task
        await task.value
    }

    // A delivery can reach the unfinished queue without waking the update
    // listener. Back off while approval is pending and stop when it resolves.
    private func monitorPendingDeliveries() {
        guard updates != nil, hasPendingPurchase else {
            deliveryCheck?.cancel()
            deliveryCheck = nil
            return
        }
        guard deliveryCheck == nil else { return }
        deliveryCheck = Task { [weak self] in
            var delay = 1
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, self.hasPendingPurchase else { return }
                await self.checkPendingDeliveries()
                delay = min(300, delay * 2)
            }
        }
    }

    private func checkPendingDeliveries() async {
        for await result in Transaction.unfinished {
            guard !Task.isCancelled else { return }
            guard case let .verified(transaction) = result, matchingRequest(transaction) != nil else { continue }
            await process(transaction)
        }
        guard !Task.isCancelled, hasPendingPurchase else { return }
        if wallet.accountToken == nil {
            await refreshEntitlements()
            return
        }
        if let latest = try? await readRequests(), latest != sharedRequests {
            await refreshEntitlements()
            return
        }
        // An older client (or a failed release) can leave the request intact
        // after finishing the delivery. Check only the affected products.
        for id in CreditCatalog.activeProductIDs where isPurchasePending(id) {
            guard case let .verified(transaction)? = await Transaction.latest(for: id),
                  matchingRequest(transaction) != nil else { continue }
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
    private enum DeliveryStatus {
        case confirmed, pastPeriod, unconfirmed
    }

    private func deliveryStatus(_ transaction: Transaction) async -> DeliveryStatus {
        // Ask to Buy can briefly surface an initial subscription in both queues.
        // Another device won't have the request marker, so check every new plan.
        guard transaction.productType == .autoRenewable, transaction.reason == .purchase,
              CreditCatalog.activeProductIDs.contains(transaction.productID),
              transaction.revocationDate == nil, !transaction.isUpgraded else { return .confirmed }
        guard let status = await transaction.subscriptionStatus,
              case let .verified(latest) = status.transaction else { return .unconfirmed }

        if latest.id == transaction.id {
            switch status.state {
            case .subscribed, .inGracePeriod: return .confirmed
            case .expired, .inBillingRetryPeriod: return .pastPeriod
            default: return .unconfirmed
            }
        }

        // A new purchase after a lapse also replaces the status transaction.
        // Require the same wallet and subscription chain, and never use a new
        // unapproved attempt as proof of payment for an earlier period.
        guard latest.originalID == transaction.originalID,
              latest.appAccountToken == transaction.appAccountToken,
              latest.purchaseDate >= transaction.purchaseDate else { return .unconfirmed }
        if latest.reason == .renewal { return .pastPeriod }
        guard latest.reason == .purchase, let expiration = transaction.expirationDate,
              expiration <= latest.purchaseDate,
              [.subscribed, .inGracePeriod, .expired, .inBillingRetryPeriod].contains(status.state) else {
            return .unconfirmed
        }
        return .pastPeriod
    }

    private func readEntitlements() async {
        try? await loadPendingRequests()
        let now = Date.now
        let validRequests = pendingRequests.filter { $0.value.addingTimeInterval(Self.requestLifetime) > now }
        if validRequests.count != pendingRequests.count {
            pendingRequests = validRequests
            await savePendingRequests()
        }

        // Use one status per transaction throughout this snapshot, even if
        // approval arrives between the unfinished and current entitlement scans.
        var statuses = [UInt64: DeliveryStatus]()
        func status(for transaction: Transaction) async -> DeliveryStatus {
            if let cached = statuses[transaction.id] { return cached }
            let result = await deliveryStatus(transaction)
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
            if !delivered.contains(transaction.id), matchingRequest(transaction) != nil {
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
            if !foundPurchases, matchingRequest(transaction) == nil, await status(for: transaction) != .unconfirmed {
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
        if let latest = try? await readRequests(), latest != sharedRequests { sharedRequests = latest }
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

        monitorPendingDeliveries()
        scheduleRefresh(at: nextExpiration)
    }

    private func scheduleRefresh(at entitlementDeadline: Date?) {
        let localDeadline = pendingRequests.values.min()?.addingTimeInterval(Self.requestLifetime)
        let sharedDeadline = sharedRequests.values.map(\.deadline).filter { $0 > .now }.min()
        expiration?.cancel()
        if let nextExpiration = [entitlementDeadline, localDeadline, sharedDeadline].compactMap({ $0 }).min() {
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
        guard annual || pendingEntitlement || matchingRequest(transaction) != nil,
              let first = CreditGrantPlanner.grants(for: transaction.creditPurchase).first,
              try await wallet.hasGrant(id: first.id, for: transaction) else { return false }

        if hasPurchaseHistory != true { hasPurchaseHistory = true }
        if pendingEntitlement { purchasedIdentifiers.insert(transaction.productID) }
        await completeRequest(for: transaction)
        // A finished purchase already funded the wallet. Only later annual installments can be due.
        if annual { try await grant(transaction) }
        return true
    }
}

// MARK: - Pending purchases

extension StoreKitModel {
    private func loadPendingRequests() async throws {
        guard !loadedRequests else { return }
        let stored = try await pendingStore.load()
        guard !loadedRequests else { return }
        loadedRequests = true
        pendingRequests.merge(stored, uniquingKeysWith: max)
        if pendingRequests != stored { await savePendingRequests() }
    }

    private func savePendingRequests() async {
        // Keep the old defaults record as a fallback if a Keychain write fails.
        defaults.set(pendingRequests, forKey: Self.pendingKey)
        guard loadedRequests else { return }
        do {
            try await pendingStore.save(pendingRequests)
        } catch {
            loadedRequests = false
        }
    }

    private func readRequests() async throws -> WalletPurchaseRequests {
        var requests = try await wallet.purchaseRequests(.read)
        // Connectivity may have dropped after StoreKit returned .pending.
        // Extend only this device's original checkout, never a replacement.
        for (claimKey, request) in requests where !request.awaitingApproval && pendingRequests[claimKey] == request.start {
            requests = try await wallet.purchaseRequests(.pending(claimKey, request.id))
        }
        return requests
    }

    private func updateRequests(_ update: PurchaseRequestUpdate) async throws -> WalletPurchaseRequests {
        let requests = try await wallet.purchaseRequests(update)
        if sharedRequests != requests { sharedRequests = requests }
        return requests
    }

    private func releaseRequest(_ claimKey: String, id: UUID) async {
        guard sharedRequests[claimKey]?.id == id else { return }
        _ = try? await updateRequests(.release(claimKey, id))
    }

    private func completeRequest(for transaction: Transaction) async {
        guard let claimKey = matchingRequest(transaction) else { return }
        let claim = sharedRequests[claimKey]
        if requesting?.key == claimKey { requesting = nil }
        if pendingRequests.removeValue(forKey: claimKey) != nil { await savePendingRequests() }
        if let claim { await releaseRequest(claimKey, id: claim.id) }
    }

    private func requestKey(_ productID: String, account: UUID) -> String {
        account.uuidString + "." + productID
    }

    private func matchingRequest(_ transaction: Transaction) -> String? {
        // A verified refund resolves the original request even when the app
        // never saw approval. The ledger processes the reversal before clearing it.
        guard transaction.reason == .purchase, !transaction.isUpgraded,
              let account = transaction.appAccountToken ?? wallet.accountToken else { return nil }
        let claimKey = requestKey(transaction.productID, account: account)
        let start = [requesting?.key == claimKey ? requesting?.request.start : nil, pendingRequests[claimKey],
                     sharedRequests[claimKey]?.start].compactMap { $0 }.max()
        // StoreKit dates have millisecond precision. Older purchases and renewals
        // must still reconcile without clearing this wallet's new request.
        guard let start, transaction.purchaseDate.timeIntervalSince(start) > -0.001 else { return nil }
        return claimKey
    }

    func isPurchasePending(_ productID: String, at date: Date = .now) -> Bool {
        guard let account = wallet.accountToken else { return false }
        let claimKey = requestKey(productID, account: account)
        if let claim = sharedRequests[claimKey], claim.deadline > date { return true }
        guard let start = pendingRequests[claimKey] else { return false }
        return start.addingTimeInterval(Self.requestLifetime) > date
    }

    var hasPendingPurchase: Bool {
        // Suppress automatic offers while a wallet outage prevents us from identifying
        // the account. Product-specific purchase controls still require a matching wallet.
        guard wallet.accountToken != nil else {
            return pendingRequests.values.contains { $0.addingTimeInterval(Self.requestLifetime) > .now }
        }
        return CreditCatalog.activeProductIDs.contains { isPurchasePending($0) }
    }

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
