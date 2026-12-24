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
    case reserve(id: String, amount: Int, date: Date)
    case commit(id: String)
    case release(id: String)

    var id: String {
        switch self {
        case let .grant(id, _, _, _), let .reserve(id, _, _), let .commit(id), let .release(id): return id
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
        case let .reserve(id, amount, date):
            guard amount > 0 else { throw CreditError.invalidOperation }
            if let existing {
                guard existing.amount == amount, existing.kind != .grant else { throw CreditError.invalidOperation }
                guard existing.kind != .released else { throw CreditError.operationClosed }
                return existing
            }
            return CreditLedgerEntry(id: id, amount: amount, kind: .reservation, revoked: false, createdAt: date)
        case .commit:
            guard var existing, existing.kind == .reservation || existing.kind == .spent else {
                throw CreditError.operationClosed
            }
            existing.kind = .spent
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
        if case let .reserve(_, amount, _) = self, old == nil, updated < 0 {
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
}

struct CreditBalanceSnapshot {
    let balance: Int
    let revision: Int
}

protocol CreditLedgerStorage: AnyObject {
    func accountToken() async throws -> UUID
    func snapshot() async throws -> CreditBalanceSnapshot
    func apply(_ mutation: CreditLedgerMutation) async throws -> CreditLedgerResult
}

extension CreditLedgerStorage {
    func balance() async throws -> Int { try await snapshot().balance }
}
