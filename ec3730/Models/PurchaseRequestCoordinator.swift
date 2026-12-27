import Foundation
import StoreKit

/// Owns checkout lifetimes and cross-device coordination. It never grants credits.
@MainActor
final class PurchaseRequestCoordinator {
    /// The sheet and the update listener share this handle until purchase()
    /// returns, even if the listener has already released the cloud claim.
    @MainActor final class Checkout {
        let claimKey: String
        let request: WalletPurchaseRequest
        fileprivate(set) var delivery: DeliveryRecord.Identifier?

        init(claimKey: String, request: WalletPurchaseRequest) {
            self.claimKey = claimKey
            self.request = request
        }
    }

    private static let defaultsKey = "credits.pendingRequests"
    private let wallet: CreditWallet
    private let storage: PendingPurchaseStore
    private let defaults: UserDefaults
    private var loaded = false
    private var active: Checkout?
    private var journal: PurchaseRequestJournal
    private var shared = WalletPurchaseRequests()
    private(set) var needsSharedRead = false
    private(set) var needsReconciliation = false

    init(wallet: CreditWallet, storage: PendingPurchaseStore, defaults: UserDefaults) {
        self.wallet = wallet
        self.storage = storage
        self.defaults = defaults
        if let fallback = defaults.data(forKey: Self.defaultsKey),
           let snapshot = try? PropertyListDecoder().decode(PurchaseRequestJournal.self, from: fallback) {
            journal = snapshot
        } else {
            var initial = PurchaseRequestJournal()
            initial.migrate(defaults.dictionary(forKey: Self.defaultsKey) as? [String: Date] ?? [:])
            journal = initial
        }
    }

    private func requestKey(_ productID: String, account: UUID) -> String {
        account.uuidString + "." + productID
    }

    func load() async throws {
        if !loaded {
            let stored = try await storage.readJournal()
            guard !loaded else { return }
            // A saved journal means the previous Keychain write was interrupted.
            // Date-only preferences predate the journal and must be merged instead.
            var merged = defaults.data(forKey: Self.defaultsKey) == nil ? stored : journal
            merged.migrate(journal.pending.mapValues(\.start))
            merged.expire(at: .now)
            loaded = true
            journal = merged
            if merged != stored || defaults.object(forKey: Self.defaultsKey) != nil { await persist() }
        } else if journal.pending.values.contains(where: { $0.deadline <= .now }) {
            journal.expire(at: .now)
            await persist()
        }
    }

    private func persist() async {
        // Keep a fallback until the Keychain write succeeds.
        let snapshot = journal
        do {
            try defaults.set(PropertyListEncoder().encode(snapshot), forKey: Self.defaultsKey)
            try await storage.writeJournal(snapshot)
            if journal == snapshot { defaults.removeObject(forKey: Self.defaultsKey) }
        } catch {
            loaded = false
        }
    }

    func begin(_ productID: String, account: UUID) async throws -> Checkout? {
        let claimKey = requestKey(productID, account: account)
        if let pending = journal.pending[claimKey], pending.deadline > .now { return nil }
        if let release = journal.releases[claimKey] {
            try await retryRelease(claimKey, id: release)
        }
        guard wallet.accountToken == account else { throw CreditError.accountChanged }
        let request = WalletPurchaseRequest()
        try await update(.claim(claimKey, request))
        guard shared[claimKey]?.id == request.id else { return nil }
        let checkout = Checkout(claimKey: claimKey, request: request)
        active = checkout
        return checkout
    }

    func stopTracking(_ checkout: Checkout) {
        if active === checkout { active = nil }
    }

    func wait(_ checkout: Checkout, verificationID: UInt64?) async {
        // A live update may already have completed the request.
        guard active === checkout else { return }
        var request = checkout.request
        request.waitForDelivery(verificationID: verificationID)
        journal.pending[checkout.claimKey] = request
        journal.unpublished.insert(checkout.claimKey)
        await persist()
        await publish(checkout.claimKey)
    }

    func release(_ checkout: Checkout) async {
        guard active === checkout else { return }
        active = nil
        await release(checkout.claimKey, id: checkout.request.id)
    }

    private func release(_ claimKey: String, id: UUID, transactionID: UInt64? = nil) async {
        // Persist the cleanup in the same journal write that removes the
        // pending request. A crash or failed cloud read cannot lose the UUID.
        journal.setRelease(claimKey, id: id, transactionID: transactionID)
        await persist()
        do {
            try await retryRelease(claimKey, id: id)
        } catch {
            // Leave the exact release queued if the immediate retry fails.
            try? await retryRelease(claimKey, id: id)
        }
    }

    private func retryRelease(_ claimKey: String, id: UUID) async throws {
        guard journal.releases[claimKey] == id else { return }
        guard let account = wallet.accountToken, claimKey.hasPrefix(account.uuidString + ".") else {
            throw CreditError.accountChanged
        }
        try await update(.release(claimKey, id, transactionID: journal.releaseTransactions?[claimKey]))
        guard journal.releases[claimKey] == id else { return }
        journal.setRelease(claimKey, id: nil)
        await persist()
    }

    /// Every response contains the entire wallet's requests, even when we
    /// only wrote one product. Only our own exact release is already accounted for.
    private func update(_ change: PurchaseRequestUpdate) async throws {
        guard let account = wallet.accountToken else { throw CreditError.unavailable }
        let latest = try await wallet.purchaseRequests(change)
        guard wallet.accountToken == account else { throw CreditError.accountChanged }
        let prefix = account.uuidString + "."
        for (claimKey, request) in shared where claimKey.hasPrefix(prefix) {
            guard latest[claimKey]?.id != request.id else { continue }
            if case .release(claimKey, request.id, _) = change { continue }
            needsReconciliation = true
        }
        shared = latest
    }

    func beginReconciliation() {
        needsReconciliation = false
    }

    func refresh(retryRead: Bool) async -> Bool {
        let account = wallet.accountToken
        var loaded = await (try? update(.read)) != nil
        if !loaded, retryRead, account != nil, wallet.accountToken == account {
            loaded = await (try? update(.read)) != nil
        }
        guard loaded, let account, wallet.accountToken == account else {
            // An unseen approval may exist even on a device with no journal.
            needsSharedRead = !wallet.isSignedOut
            return false
        }
        needsSharedRead = false
        for (claimKey, identifier) in journal.releases where claimKey.hasPrefix(account.uuidString + ".") {
            // A failed release stays in the journal independently of the read.
            try? await retryRelease(claimKey, id: identifier)
        }
        return true
    }

    /// Migrate only unresolved local requests, after reconciling finished receipts.
    func publishOutstanding() async {
        guard let account = wallet.accountToken else { return }
        for productID in CreditCatalog.activeProductIDs {
            let claimKey = requestKey(productID, account: account)
            if journal.unpublished.contains(claimKey) { await publish(claimKey) }
        }
    }

    private func publish(_ claimKey: String) async {
        guard let request = journal.pending[claimKey], request.deadline > .now else { return }
        do {
            if journal.firstClaims?.contains(claimKey) == true {
                // Only a legacy date can create a claim. A different, newer
                // checkout must survive migration.
                if shared[claimKey] == nil { try await update(.claim(claimKey, request)) }
                if let existing = shared[claimKey], existing.start == request.start,
                   existing.phase == .checkingOut {
                    try await update(.pending(claimKey, existing.id, verificationID: request.verificationID))
                }
            } else {
                // begin() already confirmed this UUID. A missing or replaced
                // claim is a completed update, never permission to create it.
                try await update(.pending(claimKey, request.id, verificationID: request.verificationID))
            }
            guard journal.pending[claimKey]?.id == request.id else { return }
            journal.published(claimKey)
            await persist()
        } catch {
            // The journal retains this exact request for the next refresh.
        }
    }

    var needsRefresh: Bool {
        if needsSharedRead, !wallet.isSignedOut { return true }
        guard let account = wallet.accountToken else { return snapshot.hasPending || !journal.releases.isEmpty }
        let prefix = account.uuidString + "."
        return journal.releases.keys.contains { $0.hasPrefix(prefix) }
            || journal.unpublished.contains { $0.hasPrefix(prefix) }
    }

    func sharedStateChanged() async -> Bool {
        guard let latest = try? await wallet.purchaseRequests(.read) else { return false }
        return shared != latest
    }

    /// Decisions within a refresh must all see the same request IDs, even
    /// when finishing one receipt removes a shared checkout.
    var snapshot: PurchaseRequestSnapshot {
        guard let account = wallet.accountToken else {
            return PurchaseRequestSnapshot(unidentifiedDeadline: journal.pending.values.map(\.deadline).max())
        }
        var products = [String: [WalletPurchaseRequest]]()
        for productID in CreditCatalog.activeProductIDs {
            let claimKey = requestKey(productID, account: account)
            var entries = [shared[claimKey], journal.pending[claimKey]].compactMap { $0 }
            if let active, active.claimKey == claimKey, !entries.contains(where: { $0.id == active.request.id }) {
                entries.append(active.request)
            }
            if !entries.isEmpty { products[productID] = entries }
        }
        return PurchaseRequestSnapshot(account: account, products: products)
    }

    /// The sheet needs the refund result even while the ledger is offline.
    /// Keep the request until the reversal is durable.
    func noteReversal(_ delivery: DeliveryRecord.Identifier, matching matches: Set<UUID>) {
        if let active, matches.contains(active.request.id) { active.delivery = delivery }
    }

    /// Called only after the wallet accepted a grant or recorded its reversal.
    func complete(_ transaction: Transaction, delivery: DeliveryRecord.Identifier,
                  matching matches: Set<UUID>) async {
        guard !matches.isEmpty else { return }
        let claimKey = requestKey(transaction.productID, account: delivery.account)
        // A missing cached record does not prove the claim was released.
        // Prefer a matching shared UUID, then the matching local copy.
        var releaseID = shared[claimKey].flatMap { matches.contains($0.id) ? $0.id : nil }
        if let active, active.claimKey == claimKey, matches.contains(active.request.id) {
            releaseID = releaseID ?? active.request.id
            active.delivery = delivery
            self.active = nil
        }
        if let local = journal.pending[claimKey], matches.contains(local.id) {
            releaseID = releaseID ?? local.id
            journal.pending[claimKey] = nil
            journal.published(claimKey)
        }
        if let releaseID { await release(claimKey, id: releaseID, transactionID: transaction.id) }
    }

    var deadline: Date? {
        (journal.pending.values.map(\.deadline) + shared.values.map(\.deadline)).filter { $0 > .now }.min()
    }
}
