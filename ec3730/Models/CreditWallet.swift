import CloudKit
import Combine
import Foundation
import StoreKit

@MainActor
final class CreditWallet: ObservableObject {
    @Published private(set) var balance: Int?
    @Published private(set) var accountToken: UUID?
    @Published private(set) var message: String?
    @Published private(set) var isRefreshing = false
    @Published private(set) var spendingRevision = 0
    private(set) var isSignedOut = false

    private var storage: CreditLedgerStorage?
    private var environment: String?
    private var accountObserver: NSObjectProtocol?
    // Only the wallet decides when its identity has been invalidated. A
    // transient read failure can clear accountToken without starting a new generation.
    @Published private(set) var generation = UUID()
    private var revision = -1
    private var pendingSpending = [String: CreditLedgerEntry]()
    private let injectedStorage: Bool

    init(storage: CreditLedgerStorage? = nil) {
        self.storage = storage
        injectedStorage = storage != nil
        accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.injectedStorage else { return }
                self.generation = UUID()
                self.revision = -1
                self.storage = nil
                self.pendingSpending = [:]
                self.balance = nil
                self.accountToken = nil
                self.isSignedOut = false
                self.spendingRevision += 1
                self.message = CreditError.accountChanged.localizedDescription
                await self.refresh()
            }
        }
    }

    deinit {
        if let accountObserver { NotificationCenter.default.removeObserver(accountObserver) }
    }

    @discardableResult
    func refresh() async -> Result<UUID, Error> {
        let current = generation
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let storage = try await ledger()
            let token = try await storage.accountToken()
            let available = try await storage.snapshot()
            guard current == generation else { throw CreditError.accountChanged }
            isSignedOut = false
            accountToken = token
            if available.revision >= revision {
                if available.revision > revision { spendingRevision += 1 }
                revision = available.revision
                balance = available.balance
            }
            message = nil
            return .success(token)
        } catch {
            guard current == generation else { return .failure(CreditError.accountChanged) }
            isSignedOut = (error as? CKError)?.code == .notAuthenticated
            balance = nil
            accountToken = nil
            message = CreditError.message(for: error)
            return .failure(error)
        }
    }

    func purchaseOptions() async throws -> Set<Product.PurchaseOption> {
        await refresh()
        guard let accountToken else { throw CreditError.unavailable }
        return [.appAccountToken(accountToken)]
    }

    func purchaseRequests(_ update: PurchaseRequestUpdate) async throws -> WalletPurchaseRequests {
        let current = generation
        guard accountToken != nil else { throw CreditError.unavailable }
        let storage = try await ledger()
        let requests = try await storage.purchaseRequests(update)
        guard current == generation else { throw CreditError.accountChanged }
        return requests
    }

    func hasGrant(id: String, for transaction: Transaction) async throws -> Bool {
        let current = generation
        let storage = try await ledger()
        guard try await accepts(transaction, in: storage) else { return false }
        let granted = try await storage.hasGrant(id: id)
        guard generation == current else { throw CreditError.accountChanged }
        return granted
    }

    func accepts(_ transaction: Transaction) async throws -> Bool {
        let storage = try await ledger()
        return try await accepts(transaction, in: storage)
    }

    private func accepts(_ transaction: Transaction, in storage: CreditLedgerStorage) async throws -> Bool {
        guard injectedStorage || transaction.environment.rawValue == environment else { return false }
        let token = try await storage.accountToken()
        // Old transactions have no token. New purchases remain bound to the original
        // iCloud wallet even when the App Store account is restored under another iCloud ID.
        return transaction.appAccountToken == nil || transaction.appAccountToken == token
    }

    @discardableResult
    func apply(_ mutation: CreditLedgerMutation, transaction: Transaction? = nil) async throws -> CreditLedgerResult {
        let current = generation
        do {
            let storage = try await ledger()
            if let transaction {
                guard try await accepts(transaction, in: storage) else { throw CreditError.accountChanged }
            }
            guard current == generation else { throw CreditError.accountChanged }
            let result = try await storage.apply(mutation)
            guard current == generation else { throw CreditError.accountChanged }
            if result.revision >= revision {
                revision = result.revision
                balance = result.balance
            }
            message = nil
            if result.entry.kind == .spent {
                pendingSpending[result.entry.id] = result.entry
                spendingRevision += 1
            }
            return result
        } catch {
            if current == generation { message = CreditError.message(for: error) }
            throw error
        }
    }

    /// Called only for uncached hosted requests. Errors release the reservation; a
    /// validated empty success costs the same as any other successful response.
    func perform<T>(id: String = "lookup:" + UUID().uuidString, cost: Int, serviceID: String? = nil,
                    operation: () async throws -> T) async throws -> T {
        let value: T
        do {
            let reserved = try await apply(.reserve(id: id, amount: cost, date: .now, serviceID: serviceID))
            guard reserved.entry.kind == .reservation else { throw CreditError.operationClosed }
            value = try await operation()
        } catch {
            // A failed reservation response may still have saved the hold on the server.
            _ = try? await apply(.release(id: id))
            throw error
        }

        do {
            _ = try await apply(.commit(id: id))
            return value
        } catch {
            // Release preserves committed debits. If reconciliation confirms the charge,
            // deliver the validated result instead of discarding a result already paid for.
            let recovered = try? await apply(.release(id: id))
            if recovered?.entry.kind == .spent { return value }
            throw error
        }
    }

    func spendingHistory() async throws -> [CreditLedgerEntry] {
        let current = generation
        let storage = try await ledger()
        let entries = try await storage.spendingHistory()
        guard current == generation else { throw CreditError.accountChanged }
        var confirmed = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for entry in entries where pendingSpending[entry.id] == entry {
            pendingSpending.removeValue(forKey: entry.id)
        }
        // Zone change feeds can lag a completed save. Keep confirmed local
        // receipts visible until that feed acknowledges them, without counting twice.
        for entry in pendingSpending.values {
            confirmed[entry.id] = entry
        }
        return Array(confirmed.values)
    }

    private func ledger() async throws -> CreditLedgerStorage {
        if let storage { return storage }
        let currentGeneration = generation
        let transaction = try await AppTransaction.shared.payloadValue
        guard currentGeneration == generation else { throw CreditError.accountChanged }
        let current = transaction.environment.rawValue
        environment = current
        let created = CloudKitCreditLedgerStorage(environment: current)
        storage = created
        return created
    }
}
