import Foundation
import StoreKit

/// Owns checkout lifetimes and cross-device coordination. It never grants credits.
@MainActor
final class PurchaseRequestCoordinator {
    struct Checkout {
        let claimKey: String
        let request: WalletPurchaseRequest
    }

    private static let defaultsKey = "credits.pendingRequests"
    private let wallet: CreditWallet
    private let storage: PendingPurchaseStore
    private let defaults: UserDefaults
    private var loaded = false
    private var active: Checkout?
    private var journal: PurchaseRequestJournal
    private var shared = WalletPurchaseRequests()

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

    func isActive(_ checkout: Checkout) -> Bool {
        active?.request.id == checkout.request.id
    }

    func stopTracking(_ checkout: Checkout) {
        if isActive(checkout) { active = nil }
    }

    func wait(_ checkout: Checkout, verificationID: UInt64?) async {
        // A live update may already have completed the request.
        guard isActive(checkout) else { return }
        var request = checkout.request
        request.waitForDelivery(verificationID: verificationID)
        journal.pending[checkout.claimKey] = request
        journal.unpublished.insert(checkout.claimKey)
        await persist()
        await publish(checkout.claimKey)
    }

    func release(_ checkout: Checkout) async {
        guard isActive(checkout) else { return }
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

    private func update(_ change: PurchaseRequestUpdate) async throws {
        let requests = try await wallet.purchaseRequests(change)
        if requests != shared { shared = requests }
    }

    func refresh() async throws {
        try await update(.read)
        guard let account = wallet.accountToken else { return }
        for (claimKey, identifier) in journal.releases where claimKey.hasPrefix(account.uuidString + ".") {
            try await retryRelease(claimKey, id: identifier)
        }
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
            if let existing = shared[claimKey] {
                guard existing.id == request.id || existing.start == request.start else {
                    // Never re-create an older marker after its replacement completes.
                    if existing.start > request.start {
                        journal.unpublished.remove(claimKey)
                        await persist()
                    }
                    return
                }
                if existing.phase == .checkingOut {
                    try await update(.pending(claimKey, existing.id, verificationID: request.verificationID))
                }
            } else {
                // A legacy marker or an interrupted upload keeps its original deadline.
                try await update(.claim(claimKey, request))
            }
            guard journal.pending[claimKey]?.id == request.id,
                  let saved = shared[claimKey], saved.start == request.start, saved.phase != .checkingOut else { return }
            journal.unpublished.remove(claimKey)
            await persist()
        } catch {
            // The journal retains this exact request for the next refresh.
        }
    }

    var needsRefresh: Bool {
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

    /// Called only after the wallet accepted a grant or recorded its reversal.
    func complete(_ transaction: Transaction, account: UUID?, matching matches: Set<UUID>) async {
        guard let account, !matches.isEmpty else { return }
        let claimKey = requestKey(transaction.productID, account: account)
        // A missing cached record does not prove the claim was released.
        // Prefer a matching shared UUID, then the matching local copy.
        var releaseID = shared[claimKey].flatMap { matches.contains($0.id) ? $0.id : nil }
        if let active, active.claimKey == claimKey, matches.contains(active.request.id) {
            releaseID = releaseID ?? active.request.id
            self.active = nil
        }
        if let local = journal.pending[claimKey], matches.contains(local.id) {
            releaseID = releaseID ?? local.id
            journal.pending[claimKey] = nil
            journal.unpublished.remove(claimKey)
        }
        if let releaseID { await release(claimKey, id: releaseID, transactionID: transaction.id) }
    }

    var deadline: Date? {
        (journal.pending.values.map(\.deadline) + shared.values.map(\.deadline)).filter { $0 > .now }.min()
    }
}
