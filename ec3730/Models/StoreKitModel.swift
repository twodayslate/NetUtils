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
        wallet.balance
    }

    private let defaults: UserDefaults
    private let purchaseProduct: Purchase
    private let currentDate: () -> Date
    private let pollDelay: PollDelay
    private var walletChanges: AnyCancellable?
    private var deliveries = [DeliveryRecord.Identifier: DeliveryRecord]()
    private var accountObserver: NSObjectProtocol?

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
        accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.deliveries.removeAll()
                await self?.refreshEntitlements()
            }
        }
    }

    private var updates: Task<Void, Never>?
    private var storefrontUpdates: Task<Void, Never>?
    private var refresh: Task<PurchaseOutcome, Error>?
    private var queuedRefreshes = 0
    private var expiration: Task<Void, Never>?
    private var installmentRetryDelay: TimeInterval = 0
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

        let options = try await prepareCheckout()
        guard let account = wallet.accountToken else { throw CreditError.unavailable }
        guard let checkout = try await requests.begin(product.id, account: account) else {
            await refreshEntitlements()
            return .pending
        }
        publishCheckout()
        defer {
            requests.stopTracking(checkout)
            publishCheckout()
            monitorPendingDeliveries()
        }
        let transaction: Transaction
        do {
            switch try await purchaseProduct(product, options) {
            case let .success(result):
                transaction = try result.payloadValue
                guard matchesPurchase(transaction, product: product) else {
                    throw DataFeedError.invalidProduct(id: transaction.productID)
                }
                if transaction.productID != product.id {
                    // A deferred plan change returns the current plan. No new receipt is due until renewal.
                    guard try await wallet.accepts(transaction) else { throw CreditError.accountChanged }
                    await requests.release(checkout)
                    await refreshEntitlements()
                    return .purchased
                }
            case .userCancelled:
                await requests.release(checkout)
                return .cancelled
            case .pending:
                await requests.wait(checkout, verificationID: nil)
                await refreshEntitlements()
                return try completedDelivery(for: checkout)?.outcome.purchaseResult() ?? .pending
            @unknown default:
                throw StoreKitError.unknown
            }
        } catch {
            await requests.release(checkout)
            if case StoreKitError.userCancelled = error { return .cancelled }
            throw error
        }

        // Only reconciliation may release a signed checkout. A wallet or
        // verification error must leave its exact claim available for retry.
        return try await enqueueRefresh(delivery: transaction, checkout: checkout).value
    }

    private func prepareCheckout() async throws -> Set<Product.PurchaseOption> {
        try await requests.load()
        // If the last delivery couldn't discover its cloud claim, reconcile
        // it before a new Buy tap tries to claim the same product.
        if requests.needsSharedRead { await refreshEntitlements() }
        return try await wallet.purchaseOptions()
    }

    /// A sheet opening or closing can change the checkout state without a receipt.
    private func publishCheckout() {
        let pending = requests.snapshot
        if purchaseState.pending != pending { purchaseState.pending = pending }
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
        _ = try? await refresh?.value
    }

    func refreshEntitlements() async {
        _ = try? await enqueueRefresh().value
    }

    @discardableResult
    private func enqueueRefresh(delivery: Transaction? = nil,
                                checkout: PurchaseRequestCoordinator.Checkout? = nil) -> Task<PurchaseOutcome, Error> {
        // Live updates, direct purchases, polling and Restore all join the same
        // queue. A failed interactive purchase cannot block the next snapshot.
        let previous = refresh
        queuedRefreshes += 1
        let task = Task {
            defer {
                queuedRefreshes -= 1
                if queuedRefreshes == 0 { refresh = nil }
            }
            _ = try? await previous?.value
            return try await reconcilePurchases(delivery: delivery, checkout: checkout)
        }
        refresh = task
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
    private func completedDelivery(for checkout: PurchaseRequestCoordinator.Checkout) -> DeliveryRecord? {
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

    private func reconcilePurchases(delivery: Transaction?,
                                    checkout: PurchaseRequestCoordinator.Checkout?) async throws -> PurchaseOutcome {
        let localLoaded = await (try? requests.load()) != nil
        var scan = await PurchaseReconciliation.read(delivery: delivery, at: currentDate())
        // An earlier queued refresh may already have settled this exact sheet.
        // Check for a newer refund or installment before returning its result.
        if let checkout, let delivery, checkout.delivery?.transactionID == delivery.id,
           let record = completedDelivery(for: checkout),
           let receipt = scan.receipts.first(where: { $0.transaction.id == delivery.id }),
           record.covers(receipt) {
            return try record.outcome.purchaseResult()
        }
        initialDelivery = !hasCheckedEntitlements && scan.receipts.contains(where: \.canDeliver)
        var account = await refreshWallet(for: scan)
        let shared = await requests.refresh(retryRead: !scan.receipts.isEmpty)
        if shared == .requestDisappeared {
            // Another device may have granted and finished after both reads.
            // Recheck once before publishing or stopping the pending poll.
            scan = await PurchaseReconciliation.read(delivery: delivery, at: currentDate())
            account = await refreshWallet(for: scan)
        }
        let pending = requests.snapshot
        if case let .success(token) = account, token != pending.account {
            account = .failure(CreditError.accountChanged)
        }
        var failure = wallet.message
        var checkoutOutcome: DeliveryOutcome?
        var finished = Set<Transaction>()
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
                finished.insert(delivery)
            }
            if case let .unresolved(error?) = outcome { failure = CreditError.message(for: error) }
            scan.record(outcome, for: receipt, matchingRequest: !matches.isEmpty,
                        previous: purchaseState, account: pending.account)
        }

        await retryFinishes(finished)
        await requests.publishOutstanding()
        let result = scan.result(pending: requests.snapshot,
                                 requestsChecked: localLoaded && (shared != .unavailable || wallet.isSignedOut))
        if purchaseState != result { purchaseState = result }
        creditError = failure
        monitorPendingDeliveries()
        scheduleRefresh(for: scan)
        guard let checkoutOutcome else { return checkout == nil ? .purchased : .pending }
        return try checkoutOutcome.purchaseResult()
    }

    /// Return the actual delivery to recheck if StoreKit still lists it as unfinished.
    private func settle(_ outcome: DeliveryOutcome, for receipt: PurchaseReceipt, account: UUID?,
                        matching requestIDs: Set<UUID>, checkout: PurchaseRequestCoordinator.Checkout?) async -> Transaction? {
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
            if previous?.status == .reversed, transaction.revocationDate == nil { return .reversed }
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
            return .unresolved(error)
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

    private func retryFinishes(_ finished: Set<Transaction>) async {
        // A successful finish() can leave a delivery queued. Retry once
        // for this wallet's reconciled receipts without replaying grants.
        if !finished.isEmpty {
            for await case let .verified(transaction) in Transaction.unfinished where finished.contains(transaction) {
                await transaction.finish()
            }
        }
    }

    private func scheduleRefresh(for scan: PurchaseReconciliation) {
        expiration?.cancel()
        var deadlines = [scan.nextExpiration, requests.deadline].compactMap { $0 }
        if scan.needsInstallmentRetry, !wallet.isSignedOut {
            installmentRetryDelay = min(300, max(1, installmentRetryDelay * 2))
            deadlines.append(currentDate().addingTimeInterval(installmentRetryDelay))
        } else {
            installmentRetryDelay = 0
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
