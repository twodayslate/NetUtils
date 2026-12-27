import Foundation

/// An immutable grant amount or an operation's reservation and final disposition.
/// The storage layer must save an entry and its balance delta atomically.
struct CreditLedgerEntry: Codable, Equatable {
    enum Kind: String, Codable { case grant, reservation, spent, released }

    let id: String
    let amount: Int
    var kind: Kind
    var revoked: Bool
    let createdAt: Date
    // Optional so receipts written by earlier app versions remain readable.
    let serviceID: String?
    var spentAt: Date?

    init(id: String, amount: Int, kind: Kind, revoked: Bool, createdAt: Date,
         serviceID: String? = nil, spentAt: Date? = nil) {
        self.id = id
        self.amount = amount
        self.kind = kind
        self.revoked = revoked
        self.createdAt = createdAt
        self.serviceID = serviceID
        self.spentAt = spentAt
    }

    var balanceContribution: Int {
        switch kind {
        case .grant: return revoked ? 0 : amount
        case .reservation, .spent: return -amount
        case .released: return 0
        }
    }
}

enum CreditLedgerMutation {
    case grant(id: String, amount: Int, revoked: Bool, date: Date)
    case reserve(id: String, amount: Int, date: Date, serviceID: String? = nil)
    case commit(id: String, date: Date = .now)
    case release(id: String)

    var id: String {
        switch self {
        case let .grant(id, _, _, _), let .reserve(id, _, _, _), let .commit(id, _), let .release(id): return id
        }
    }

    func entry(replacing existing: CreditLedgerEntry?) throws -> CreditLedgerEntry {
        if let existing, existing.id != id { throw CreditError.invalidOperation }
        switch self {
        case let .grant(id, amount, revoked, date):
            guard amount > 0 else { throw CreditError.invalidOperation }
            if var existing {
                guard existing.kind == .grant else { throw CreditError.invalidOperation }
                // Preserve the original grant if a future app changes the catalog quantity.
                // A stale verified transaction must never undo a previously recorded refund.
                existing.revoked = existing.revoked || revoked
                return existing
            }
            return CreditLedgerEntry(id: id, amount: amount, kind: .grant, revoked: revoked, createdAt: date)
        case let .reserve(id, amount, date, serviceID):
            guard amount > 0 else { throw CreditError.invalidOperation }
            if let existing {
                guard existing.amount == amount, existing.kind != .grant,
                      existing.serviceID == serviceID else { throw CreditError.invalidOperation }
                guard existing.kind != .released else { throw CreditError.operationClosed }
                return existing
            }
            return CreditLedgerEntry(id: id, amount: amount, kind: .reservation, revoked: false, createdAt: date, serviceID: serviceID)
        case let .commit(_, date):
            guard var existing, existing.kind == .reservation || existing.kind == .spent else {
                throw CreditError.operationClosed
            }
            if existing.kind == .reservation {
                existing.kind = .spent
                existing.spentAt = date
            }
            return existing
        case .release:
            guard var existing, existing.kind != .grant else { throw CreditError.operationClosed }
            // Delivery of a late failure cannot refund an operation already committed.
            if existing.kind == .reservation { existing.kind = .released }
            return existing
        }
    }

    func updatedBalance(_ balance: Int, old: CreditLedgerEntry?, new: CreditLedgerEntry) throws -> Int {
        let (withoutOld, overflow1) = balance.subtractingReportingOverflow(old?.balanceContribution ?? 0)
        let (updated, overflow2) = withoutOld.addingReportingOverflow(new.balanceContribution)
        guard !overflow1, !overflow2 else { throw CreditError.invalidOperation }
        if case let .reserve(_, amount, _, _) = self, old == nil, updated < 0 {
            throw CreditError.insufficientBalance(required: amount, available: balance)
        }
        // Refunds may leave a negative balance after credits have been spent. New grants
        // repay that amount; cancellation or subscription expiration never removes credits.
        return updated
    }
}

struct CreditLedgerResult {
    let balance: Int
    let entry: CreditLedgerEntry
    let revision: Int
    let changed: Bool
}

struct CreditBalanceSnapshot {
    let balance: Int
    let revision: Int
}

protocol CreditLedgerStorage: AnyObject {
    func accountToken() async throws -> UUID
    func snapshot() async throws -> CreditBalanceSnapshot
    func purchaseRequests(_ update: PurchaseRequestUpdate) async throws -> WalletPurchaseRequests
    func hasGrant(id: String) async throws -> Bool
    func apply(_ mutation: CreditLedgerMutation) async throws -> CreditLedgerResult
    func spendingHistory() async throws -> [CreditLedgerEntry]
}

extension CreditLedgerStorage {
    func purchaseRequests(_ update: PurchaseRequestUpdate) async throws -> WalletPurchaseRequests {
        guard case .read = update else { throw CreditError.unavailable }
        return [:]
    }

    func hasGrant(id: String) async throws -> Bool { false }

    func balance() async throws -> Int {
        try await snapshot().balance
    }

    func spendingHistory() async throws -> [CreditLedgerEntry] {
        throw CreditError.unavailable
    }
}
