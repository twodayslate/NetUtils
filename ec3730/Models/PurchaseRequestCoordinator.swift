import Combine
import Foundation
import StoreKit

/// Owns checkout lifetimes and cross-device coordination. It never grants credits.
@MainActor
final class PurchaseRequestCoordinator: ObservableObject {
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
    @Published private var journal: PurchaseRequestJournal
    @Published private var shared = WalletPurchaseRequests()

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

    private func release(_ claimKey: String, id: UUID) async {
        do {
            try await update(.release(claimKey, id))
        } catch {
            // Release is conditional on this UUID, so replay is safe even after
            // a crash or if another device has since started a new checkout.
            journal.releases[claimKey] = id
            await persist()
            try? await retryRelease(claimKey, id: id)
        }
    }

    private func retryRelease(_ claimKey: String, id: UUID) async throws {
        try await update(.release(claimKey, id))
        guard journal.releases[claimKey] == id else { return }
        journal.releases[claimKey] = nil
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
        guard let account = wallet.accountToken else { return hasPending || !journal.releases.isEmpty }
        let prefix = account.uuidString + "."
        return journal.releases.keys.contains { $0.hasPrefix(prefix) }
            || journal.unpublished.contains { $0.hasPrefix(prefix) }
    }

    func sharedStateChanged() async -> Bool {
        guard let latest = try? await wallet.purchaseRequests(.read) else { return false }
        return shared != latest
    }

    func matchingKey(for transaction: Transaction) -> String? {
        guard transaction.reason == .purchase, !transaction.isUpgraded,
              let account = transaction.appAccountToken ?? wallet.accountToken else { return nil }
        let claimKey = requestKey(transaction.productID, account: account)
        let request = [active?.claimKey == claimKey ? active?.request : nil, journal.pending[claimKey],
                       shared[claimKey]].compactMap { $0 }.max { $0.start < $1.start }
        // StoreKit timestamps have millisecond precision. Earlier receipts and
        // ordinary renewals cannot complete a new purchase of the same product.
        guard let request, transaction.purchaseDate.timeIntervalSince(request.start) > -0.001 else { return nil }
        return claimKey
    }

    /// Called only after the wallet accepted a grant or recorded its reversal.
    func complete(_ transaction: Transaction) async {
        guard let claimKey = matchingKey(for: transaction) else { return }
        let identifier = shared[claimKey]?.id ?? (active?.claimKey == claimKey ? active?.request.id : nil)
        if active?.claimKey == claimKey { active = nil }
        if journal.pending.removeValue(forKey: claimKey) != nil {
            journal.unpublished.remove(claimKey)
            await persist()
        }
        if let identifier { await release(claimKey, id: identifier) }
    }

    func phase(_ productID: String, at date: Date = .now) -> WalletPurchaseRequest.Phase? {
        guard let account = wallet.accountToken else { return nil }
        let claimKey = requestKey(productID, account: account)
        if let local = journal.pending[claimKey], local.deadline > date { return local.phase }
        if let remote = shared[claimKey], remote.deadline > date { return remote.phase }
        return nil
    }

    var hasPending: Bool {
        guard wallet.accountToken != nil else { return journal.pending.values.contains { $0.deadline > .now } }
        return CreditCatalog.activeProductIDs.contains { phase($0) != nil }
    }

    var deadline: Date? {
        (journal.pending.values.map(\.deadline) + shared.values.map(\.deadline)).filter { $0 > .now }.min()
    }
}
