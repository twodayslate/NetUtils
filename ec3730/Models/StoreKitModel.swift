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
    @Published private(set) var purchaseState = PurchaseState()
    var purchasedIdentifiers: Set<String> {
        purchaseState.owned
    }

    var hasPurchaseHistory: Bool? {
        purchaseState.hasHistory
    }

    var hasCheckedEntitlements: Bool {
        purchaseState.history != .checking
    }

    @Published private(set) var isLoadingProducts = false
    @Published private(set) var isProcessing = false
    @Published private(set) var creditError: String?
    @Published private(set) var convertedLegacyProducts: Set<String>

    private let requests: PurchaseRequestCoordinator
    // A confirmed delivery can suppress an offer immediately. A negative
    // answer must wait for the wallet's pending requests as well as StoreKit.
    private var initialDelivery = false
    var historyForOffers: Bool? {
        if !hasCheckedEntitlements, initialDelivery { return true }
        if hasPurchaseHistory == false, refresh != nil || !purchaseState.requestsChecked { return nil }
        return hasPurchaseHistory
    }

    let wallet: CreditWallet
    var creditBalance: Int? {
        // A fresh wallet read can still contain the refunded credits until
        // the reversal commits. Avoid quoting that balance as spendable.
        purchaseState.hasPendingReversal ? nil : wallet.balance
    }

    private let defaults: UserDefaults
    private let purchaseProduct: Purchase
    private let currentDate: () -> Date
    private let pollDelay: PollDelay
    private var walletChanges: AnyCancellable?
    private var deliveries = [DeliveryRecord.Identifier: DeliveryRecord]()
    private var accountChanges: AnyCancellable?

    init(wallet: CreditWallet? = nil, defaults: UserDefaults = .standard,
         pendingStore: PendingPurchaseStore = .shared, pollDelay: PollDelay? = nil,
         currentDate: @escaping () -> Date = { .now }, purchaseProduct: Purchase? = nil) {
        self.wallet = wallet ?? CreditWallet()
        self.defaults = defaults
        self.currentDate = currentDate
        requests = PurchaseRequestCoordinator(wallet: self.wallet, storage: pendingStore, defaults: defaults)
        self.pollDelay = pollDelay ?? { try await Task.sleep(for: $0) }
        self.purchaseProduct = purchaseProduct ?? Self.purchaseFromAppStore
        convertedLegacyProducts = Set(defaults.stringArray(forKey: "credits.convertedLegacyProducts") ?? [])
        purchaseState.pending = requests.snapshot
        walletChanges = self.wallet.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in
            self?.objectWillChange.send()
        }
        accountChanges = self.wallet.$generation.dropFirst().sink { [weak self] _ in
            guard let self else { return }
            deliveries.removeAll()
            enqueueRefresh()
        }
    }

    private var updates: Task<Void, Never>?
    private var storefrontUpdates: Task<Void, Never>?
    private var refresh: Task<Void, Never>?
    private var queuedRefreshes = 0
    private var expiration: Task<Void, Never>?
    private var deliveryRetryDelay: TimeInterval = 0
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
    }

    func products(for group: PurchaseGroup) -> [Product] {
        group.productIDs.compactMap { products[$0] }
    }

    func owns(_ group: PurchaseGroup) -> Bool {
        !purchasedIdentifiers.isDisjoint(with: group.productIDs)
    }

    func hasLegacyAccessAwaitingConversion(_ group: PurchaseGroup) -> Bool {
        // Shared credit products grant a balance; owning one never grants unmetered access.
        group != .credits && group.productIDs.contains { purchasedIdentifiers.contains($0) && !convertedLegacyProducts.contains($0) }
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
}

// MARK: - Checkout

extension StoreKitModel {
    func purchase(_ product: Product) async throws -> PurchaseOutcome {
        guard !isProcessing else { return .cancelled }
        guard CreditCatalog.activeProductIDs.contains(product.id) else {
            throw DataFeedError.invalidProduct(id: product.id)
        }

        isProcessing = true
        defer { isProcessing = false }

        // Serialize the claim and the result, leaving the queue free while
        // StoreKit presents its sheet. An update can arrive before it returns.
        let start = enqueue { [self] in try await beginCheckout(product.id) }
        guard let (checkout, options) = try await start.value else { return .pending }

        let result: CheckoutResult
        do {
            result = try await presentCheckout(product, options: options)
        } catch {
            _ = try? await finishCheckout(checkout, result: .cancelled)
            if case StoreKitError.userCancelled = error { return .cancelled }
            throw error
        }
        return try await finishCheckout(checkout, result: result)
    }

    private typealias Checkout = PurchaseRequestCoordinator.Checkout

    private enum CheckoutResult {
        case signed(Transaction), pending, cancelled, planChange
    }

    private func beginCheckout(_ productID: String) async throws -> (Checkout, Set<Product.PurchaseOption>)? {
        try await requests.load()
        if requests.needsSharedRead { _ = try await reconcilePurchases() }
        let options = try await wallet.purchaseOptions()
        guard let account = wallet.accountToken else { throw CreditError.unavailable }
        guard let checkout = try await requests.begin(productID, account: account) else {
            _ = try await reconcilePurchases()
            return nil
        }
        try await publishCheckout()
        guard wallet.accountToken == account else {
            await requests.release(checkout)
            throw CreditError.accountChanged
        }
        return (checkout, options)
    }

    private func presentCheckout(_ product: Product,
                                 options: Set<Product.PurchaseOption>) async throws -> CheckoutResult {
        switch try await purchaseProduct(product, options) {
        case let .success(result):
            let transaction = try result.payloadValue
            guard matchesPurchase(transaction, product: product) else {
                throw DataFeedError.invalidProduct(id: transaction.productID)
            }
            if transaction.productID == product.id { return .signed(transaction) }
            // A deferred plan change returns the current plan. No new receipt is due until renewal.
            guard try await wallet.accepts(transaction) else { throw CreditError.accountChanged }
            return .planChange
        case .userCancelled: return .cancelled
        case .pending: return .pending
        @unknown default: throw StoreKitError.unknown
        }
    }

    private func finishCheckout(_ checkout: Checkout,
                                result: CheckoutResult) async throws -> PurchaseOutcome {
        try await enqueue { [self] in
            defer {
                requests.stopTracking(checkout)
                monitorPendingDeliveries()
            }
            switch result {
            case let .signed(transaction):
                // Only reconciliation may release a signed checkout.
                return try await reconcilePurchases(delivery: transaction, checkout: checkout)
            case .pending:
                await requests.wait(checkout, verificationID: nil)
                _ = try await reconcilePurchases()
                return completedDelivery(for: checkout)?.purchaseResult ?? .pending
            case .cancelled:
                await requests.release(checkout)
                try await publishCheckout()
                return .cancelled
            case .planChange:
                await requests.release(checkout)
                _ = try await reconcilePurchases()
                return .purchased
            }
        }.value
    }

    /// Only a change confined to this sheet can publish pending state alone.
    private func publishCheckout() async throws {
        if requests.needsReconciliation {
            _ = try await reconcilePurchases()
        } else {
            let pending = requests.snapshot
            if purchaseState.pending != pending { purchaseState.pending = pending }
        }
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
        _ = try? await enqueueRefresh(delivery: transaction).value
    }

    func waitForPurchaseHistory() async {
        guard historyForOffers == nil else { return }
        await refresh?.value
    }

    func refreshEntitlements() async {
        _ = try? await enqueueRefresh().value
    }

    @discardableResult
    private func enqueueRefresh(delivery: Transaction? = nil) -> Task<PurchaseOutcome, Error> {
        enqueue { [self] in try await reconcilePurchases(delivery: delivery) }
    }

    /// Checkout writes, updates, polls and Restore all mutate the same request
    /// snapshot. Wait for the previous operation even when its caller failed.
    private func enqueue<Value: Sendable>(_ operation: @escaping @MainActor () async throws -> Value)
        -> Task<Value, Error> {
        let previous = refresh
        queuedRefreshes += 1
        let task = Task {
            defer {
                queuedRefreshes -= 1
                if queuedRefreshes == 0 { refresh = nil }
            }
            await previous?.value
            return try await operation()
        }
        refresh = Task { _ = try? await task.value }
        return task
    }

    /// A delivery can reach the unfinished queue without waking the update
    /// listener. Back off while approval is pending and stop when it resolves.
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
        let pending = requests.snapshot
        for await result in Transaction.unfinished {
            guard !Task.isCancelled else { return }
            guard case let .verified(transaction) = result, pending.matches(transaction) else { continue }
            // The reconciliation pass will collect the rest of the queue too.
            await process(transaction)
            return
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
                  pending.matches(transaction) else { continue }
            if transaction.revocationDate == nil {
                guard await (try? hasFirstGrant(for: transaction)) == true else { continue }
            }
            await refreshEntitlements()
            return
        }
    }
}

// MARK: - Purchase reconciliation

extension StoreKitModel {
    private func completedDelivery(for checkout: Checkout) -> DeliveryRecord? {
        guard let identifier = checkout.delivery, !wallet.isSignedOut,
              wallet.accountToken == nil || wallet.accountToken == identifier.account else { return nil }
        return deliveries[identifier]
    }

    private func refreshWallet(for scan: PurchaseReconciliation) async -> Result<UUID, Error> {
        let account = await wallet.refresh()
        if case .failure = account, !wallet.isSignedOut, !scan.receipts.isEmpty {
            return await wallet.refresh()
        }
        return account
    }

    private func readPurchases(_ delivery: Transaction?) async -> PurchaseReconciliation {
        requests.beginReconciliation()
        let reversals = deliveries.values.compactMap(\.pendingReversal)
        let scan = await PurchaseReconciliation.read(delivery: delivery, reversals: reversals,
                                                     at: currentDate())
        // Invalidate a funded result before any wallet I/O, including when
        // the wallet has just become unavailable.
        for receipt in scan.receipts where receipt.transaction.revocationDate != nil {
            let transaction = receipt.transaction
            guard let account = transaction.appAccountToken ?? wallet.accountToken else { continue }
            let identifier = DeliveryRecord.Identifier(account: account, transactionID: transaction.id)
            if case .funded = deliveries[identifier] { deliveries[identifier] = .reversing(receipt) }
        }
        return scan
    }

    private func confirmedResult(for checkout: Checkout?, delivery: Transaction?,
                                 in scan: PurchaseReconciliation) -> PurchaseOutcome? {
        guard let checkout, let delivery, checkout.delivery?.transactionID == delivery.id,
              let record = completedDelivery(for: checkout),
              let receipt = scan.receipts.first(where: { $0.transaction.id == delivery.id }),
              record.covers(receipt) else { return nil }
        return record.purchaseResult
    }

    private func reconcilePurchases(delivery: Transaction? = nil,
                                    checkout: Checkout? = nil) async throws -> PurchaseOutcome {
        let localLoaded = await (try? requests.load()) != nil
        var scan = await readPurchases(delivery)
        // Reuse a completed checkout without skipping an outstanding refund
        // discovered on another transaction in the same scan.
        if let result = confirmedResult(for: checkout, delivery: delivery, in: scan),
           !deliveries.values.contains(where: { $0.pendingReversal != nil }) { return result }
        initialDelivery = !hasCheckedEntitlements && scan.receipts.contains(where: \.canDeliver)
        var account = await refreshWallet(for: scan)
        let sharedLoaded = await requests.refresh(retryRead: !scan.receipts.isEmpty)
        var checkoutOutcome: DeliveryOutcome?
        var failure: String?
        repeat {
            // Both reads and writes (including cleanup and retries) can
            // discover a completion after the last balance and receipt scan.
            if requests.needsReconciliation {
                scan = await readPurchases(delivery)
                account = await refreshWallet(for: scan)
            }
            failure = wallet.message
            let outcome = await settleReceipts(&scan, account: account, delivery: delivery,
                                               checkout: checkout, failure: &failure)
            if let outcome { checkoutOutcome = outcome }
            await requests.publishOutstanding()
        } while requests.needsReconciliation

        let result = scan.result(pending: requests.snapshot,
                                 requestsChecked: localLoaded && (sharedLoaded || wallet.isSignedOut))
        if purchaseState != result { purchaseState = result }
        creditError = failure
        monitorPendingDeliveries()
        scheduleRefresh(for: scan)
        if let result = confirmedResult(for: checkout, delivery: delivery, in: scan) { return result }
        guard let checkoutOutcome else { return checkout == nil ? .purchased : .pending }
        return try checkoutOutcome.purchaseResult()
    }

    private func settleReceipts(_ scan: inout PurchaseReconciliation, account: Result<UUID, Error>,
                                delivery: Transaction?, checkout: Checkout?,
                                failure: inout String?) async -> DeliveryOutcome? {
        let pending = requests.snapshot
        var account = account
        if case let .success(token) = account, token != pending.account {
            account = .failure(CreditError.accountChanged)
        }
        var checkoutOutcome: DeliveryOutcome?
        var finished = [UInt64: Transaction]()
        for receipt in scan.receipts {
            let transaction = receipt.transaction
            let purchase = transaction.id == delivery?.id ? checkout : nil
            var matches = pending.matchingIDs(for: transaction, directID: purchase?.request.id)
            // Only the returned transaction can resolve this particular checkout.
            if let checkout, purchase == nil { matches.remove(checkout.request.id) }
            let outcome = await resolve(receipt, account: account, matchingRequest: !matches.isEmpty,
                                        historyKnown: scan.hasHistory)
            if purchase != nil { checkoutOutcome = outcome }
            if let delivery = await settle(outcome, for: receipt, account: pending.account,
                                           matching: matches, checkout: purchase) {
                finished[delivery.id] = delivery
            }
            if let error = outcome.failure { failure = CreditError.message(for: error) }
            scan.record(outcome, for: receipt, matchingRequest: !matches.isEmpty,
                        previous: purchaseState, account: pending.account)
        }
        await retryFinishes(finished)
        return checkoutOutcome
    }

    /// Return the actual delivery to recheck if StoreKit still lists it as unfinished.
    private func settle(_ outcome: DeliveryOutcome, for receipt: PurchaseReceipt, account: UUID?,
                        matching requestIDs: Set<UUID>, checkout: Checkout?) async -> Transaction? {
        let transaction = receipt.transaction
        if let account, let record = DeliveryRecord(outcome: outcome, receipt: receipt) {
            let identifier = DeliveryRecord.Identifier(account: account, transactionID: transaction.id)
            deliveries[identifier] = record
            await requests.complete(transaction, delivery: identifier, matching: requestIDs)
            guard receipt.delivered else { return nil }
            await transaction.finish()
            return transaction
        }
        switch outcome {
        case .reversalPending:
            if let account = account ?? transaction.appAccountToken {
                let identifier = DeliveryRecord.Identifier(account: account, transactionID: transaction.id)
                deliveries[identifier] = .reversing(receipt)
                requests.noteReversal(identifier, matching: requestIDs)
            }
            if let checkout { await requests.wait(checkout, verificationID: transaction.id) }
        case .deferred, .unresolved:
            if let checkout { await requests.wait(checkout, verificationID: transaction.id) }
        case .rejected:
            if let checkout { await requests.release(checkout) }
        case .historyOnly, .granted, .alreadyGranted, .reversed:
            break
        }
        return nil
    }

    private func resolve(_ receipt: PurchaseReceipt, account: Result<UUID, Error>,
                         matchingRequest: Bool, historyKnown: Bool) async -> DeliveryOutcome {
        let transaction = receipt.transaction
        do {
            let token = try account.get()
            guard token == wallet.accountToken else { throw CreditError.accountChanged }
            let previous = deliveries[.init(account: token, transactionID: transaction.id)]
            if case .reversed = previous, transaction.revocationDate == nil { return .reversed }
            if receipt.shouldApply {
                guard try await wallet.accepts(transaction) else { return .rejected(.accountChanged) }
                return try await grant(receipt, previous: previous)
            }
            if receipt.needsGrantLookup(matchingRequest: matchingRequest, historyKnown: historyKnown),
               let first = receipt.plan.mutations.first,
               try await wallet.hasGrant(id: first.id, for: transaction) {
                // Only a previously funded annual purchase may catch up from history.
                if receipt.annual { return try await grant(receipt, previous: previous) }
                return .alreadyGranted
            }
            return receipt.delivered ? .unresolved(nil) : .historyOnly
        } catch {
            return transaction.revocationDate == nil ? .unresolved(error) : .reversalPending(error)
        }
    }

    private func grant(_ receipt: PurchaseReceipt,
                       previous: DeliveryRecord?) async throws -> DeliveryOutcome {
        let transaction = receipt.transaction
        let plan = receipt.plan
        guard !plan.mutations.isEmpty else {
            if let date = plan.nextDue { return .deferred(until: date) }
            return .rejected(.invalidOperation)
        }
        let revoked = transaction.revocationDate != nil
        var changed = false
        for mutation in plan.mutations where previous?.includes(mutation, refund: revoked) != true {
            let result = try await wallet.apply(mutation, transaction: transaction)
            if !revoked, result.entry.revoked { return .reversed }
            if result.changed { changed = true }
        }
        if revoked { return .reversed }
        if !CreditCatalog.activeProductIDs.contains(transaction.productID) {
            convertedLegacyProducts.insert(transaction.productID)
            defaults.set(Array(convertedLegacyProducts), forKey: "credits.convertedLegacyProducts")
        }
        return changed ? .granted : .alreadyGranted
    }

    private func hasFirstGrant(for transaction: Transaction) async throws -> Bool {
        guard let first = CreditGrantPlanner.grants(for: transaction.creditPurchase).first else { return false }
        return try await wallet.hasGrant(id: first.id, for: transaction)
    }

    private func retryFinishes(_ finished: [UInt64: Transaction]) async {
        // StoreKit can keep returning a receipt after finish(). Only wait
        // when the queue still contains our acknowledged version. A newer
        // refund or upgrade must go through reconciliation first.
        var pending = finished
        for delay in [Duration.zero, .milliseconds(100), .milliseconds(300)] {
            guard !pending.isEmpty else { return }
            if delay > .zero { try? await Task.sleep(for: delay) }
            var remaining = [UInt64: Transaction]()
            for await case let .verified(transaction) in Transaction.unfinished {
                guard let settled = pending[transaction.id],
                      settled.productID == transaction.productID,
                      settled.appAccountToken == transaction.appAccountToken,
                      settled.revocationDate == transaction.revocationDate,
                      settled.isUpgraded == transaction.isUpgraded else { continue }
                remaining[transaction.id] = transaction
                await transaction.finish()
            }
            pending = remaining
        }
    }

    private func scheduleRefresh(for scan: PurchaseReconciliation) {
        expiration?.cancel()
        var deadlines = [scan.nextExpiration, requests.deadline].compactMap { $0 }
        if scan.needsDeliveryRetry, !wallet.isSignedOut {
            deliveryRetryDelay = min(300, max(1, deliveryRetryDelay * 2))
            deadlines.append(currentDate().addingTimeInterval(deliveryRetryDelay))
        } else {
            deliveryRetryDelay = 0
        }
        if let nextExpiration = deadlines.min() {
            expiration = Task { [weak self, currentDate] in
                let delay = max(0, nextExpiration.timeIntervalSince(currentDate()))
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await self?.refreshEntitlements()
            }
        }
    }
}

// MARK: - Pending purchases

extension StoreKitModel {
    func isPurchasePending(_ productID: String, at date: Date = .now) -> Bool {
        purchaseState.pending.phase(productID, at: date) != nil
    }

    func pendingMessage(for productID: String) -> String? {
        switch purchaseState.pending.phase(productID) {
        case .checkingOut: String(localized: "Purchase in progress.")
        case .awaitingApproval: String(localized: "Purchase requested. Credits will appear here after approval.")
        case .verifying: String(localized: "Checking your purchase with the App Store.")
        case nil: nil
        }
    }

    var hasPendingPurchase: Bool {
        purchaseState.pending.hasPending
    }

    func canPurchase(_ product: Product) -> Bool {
        hasCheckedEntitlements && !isProcessing && wallet.accountToken != nil
            && !isPurchasePending(product.id)
    }
}
