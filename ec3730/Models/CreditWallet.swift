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

    private var storage: CreditLedgerStorage?
    private var environment: String?
    private var accountObserver: NSObjectProtocol?
    private var generation = UUID()
    private var revision = -1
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
                self.balance = nil
                self.accountToken = nil
                self.message = CreditError.accountChanged.localizedDescription
                await self.refresh()
            }
        }
    }

    deinit {
        if let accountObserver { NotificationCenter.default.removeObserver(accountObserver) }
    }

    func refresh() async {
        let current = generation
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let storage = try await ledger()
            let token = try await storage.accountToken()
            let available = try await storage.snapshot()
            guard current == generation else { throw CreditError.accountChanged }
            accountToken = token
            if available.revision >= revision {
                revision = available.revision
                balance = available.balance
            }
            message = nil
        } catch {
            guard current == generation else { return }
            balance = nil
            accountToken = nil
            message = (error as? CreditError ?? .unavailable).localizedDescription
        }
    }

    func purchaseOptions() async throws -> Set<Product.PurchaseOption> {
        await refresh()
        guard let accountToken else { throw CreditError.unavailable }
        return [.appAccountToken(accountToken)]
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
            return result
        } catch {
            if current == generation { message = (error as? CreditError ?? .unavailable).localizedDescription }
            throw error
        }
    }

    /// Called only for uncached hosted requests. Errors release the reservation; a
    /// validated empty success costs the same as any other successful response.
    func perform<T>(id: String = "lookup:" + UUID().uuidString, cost: Int,
                    operation: () async throws -> T) async throws -> T {
        let value: T
        do {
            let reserved = try await apply(.reserve(id: id, amount: cost, date: .now))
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
