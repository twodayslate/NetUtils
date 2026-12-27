import Foundation
import StoreKit

/// A refresh replaces all three UI decisions together. The wallet balance is
/// separately revisioned and is never evidence of a particular purchase.
struct PurchaseState: Equatable {
    enum History {
        case checking, empty, confirmed, unresolved
    }

    var history = History.checking
    var hasHistory: Bool? {
        switch history {
        case .checking, .unresolved: return nil
        case .empty: return false
        case .confirmed: return true
        }
    }

    var owned = Set<String>()
    var fundedCurrent = [UInt64: UUID]()
    var pending = PurchaseRequestSnapshot()
    var requestsChecked = false
    var hasPendingReversal = false
}

extension PurchaseRequestSnapshot {
    func matches(_ transaction: Transaction) -> Bool {
        !matchingIDs(for: transaction).isEmpty
    }

    func matchingIDs(for transaction: Transaction, directID: UUID? = nil) -> Set<UUID> {
        guard let account, transaction.appAccountToken == nil || transaction.appAccountToken == account,
              transaction.reason == .purchase, !transaction.isUpgraded,
              let entries = products[transaction.productID] else { return [] }
        // An exact ID on either copy of one checkout overrides the date on
        // its other copy. Distinct checkouts must each match independently.
        var matches = Set<UUID>()
        var conflicts = Set<UUID>()
        for request in entries {
            if let expected = request.verificationID {
                if transaction.id == expected { matches.insert(request.id) }
                else { conflicts.insert(request.id) }
            } else if request.id == directID || transaction.purchaseDate.timeIntervalSince(request.start) > -0.001 {
                matches.insert(request.id)
            }
        }
        return matches.subtracting(conflicts)
    }
}

/// The only decisions that can acknowledge a delivery are a durable grant,
/// a previously recorded grant, or a recorded reversal.
enum DeliveryOutcome {
    case granted
    case alreadyGranted
    case reversed
    case reversalPending(Error)
    case deferred(until: Date)
    case unresolved(Error?)
    case rejected(CreditError)
    case historyOnly

    var failure: Error? {
        switch self {
        case let .unresolved(error): error
        case let .reversalPending(error): error
        default: nil
        }
    }

    var funded: Bool {
        switch self {
        case .granted, .alreadyGranted: return true
        default: return false
        }
    }

    /// The result of a signed purchase is independent of whether its shared
    /// checkout has been released yet.
    func purchaseResult() throws -> StoreKitModel.PurchaseOutcome {
        switch self {
        case .granted, .alreadyGranted: return .purchased
        case .reversed, .reversalPending: return .cancelled
        case .deferred, .unresolved(nil), .historyOnly: return .pending
        case let .unresolved(error?): throw error
        case let .rejected(error): throw error
        }
    }
}

/// A verified refund supersedes a grant immediately. Keep its receipt until
/// the ledger acknowledges the reversal, even if a later scan only sees an
/// older copy. Only terminal records can acknowledge StoreKit deliveries.
enum DeliveryRecord {
    struct Identifier: Hashable {
        let account: UUID
        let transactionID: UInt64
    }

    case funded(Set<String>)
    case reversing(PurchaseReceipt)
    case reversed(Set<String>)

    var purchaseResult: StoreKitModel.PurchaseOutcome {
        if case .funded = self { return .purchased }
        return .cancelled
    }

    var pendingReversal: PurchaseReceipt? {
        guard case let .reversing(receipt) = self else { return nil }
        return receipt
    }

    init?(outcome: DeliveryOutcome, receipt: PurchaseReceipt) {
        switch outcome {
        case .granted, .alreadyGranted:
            self = .funded(Set(receipt.plan.mutations.map(\.id)))
        case .reversed:
            // A stale grant can discover a reversal without having applied
            // the full refund plan itself.
            let refunded = receipt.transaction.revocationDate != nil
            self = .reversed(refunded ? Set(receipt.plan.mutations.map(\.id)) : [])
        default:
            return nil
        }
    }

    func covers(_ receipt: PurchaseReceipt) -> Bool {
        let refund = receipt.transaction.revocationDate != nil
        if case .reversed = self, !refund { return true }
        return !receipt.transaction.isUpgraded && !receipt.plan.mutations.isEmpty
            && receipt.plan.mutations.allSatisfy { includes($0, refund: refund) }
    }

    func includes(_ mutation: CreditLedgerMutation, refund: Bool) -> Bool {
        switch self {
        case let .reversed(applied): refund && applied.contains(mutation.id)
        case let .funded(applied): !refund && applied.contains(mutation.id)
        case .reversing: false
        }
    }
}

/// Each receipt gets one status and one decision, regardless of how many
/// StoreKit sequences (or direct callbacks) supplied it.
struct PurchaseReceipt {
    let transaction: Transaction
    let status: SubscriptionDelivery
    let delivered: Bool
    let current: Bool
    let plan: CreditGrantPlanner.Plan

    var canDeliver: Bool {
        delivered && status.verifiesPayment
    }

    var shouldApply: Bool {
        canDeliver || transaction.reason == .renewal || transaction.revocationDate != nil
            || !CreditCatalog.activeProductIDs.contains(transaction.productID)
    }

    var annual: Bool {
        CreditCatalog.subscription(for: transaction.productID)?.schedule == .annual
    }

    func needsGrantLookup(matchingRequest: Bool, historyKnown: Bool) -> Bool {
        // Never infer an earlier payment from the balance or a new signed
        // history entry. Only its existing, unrevoked grant proves delivery.
        annual || matchingRequest || (!status.verifiesPayment && (current || !historyKnown))
    }
}

@MainActor
struct PurchaseReconciliation {
    let receipts: [PurchaseReceipt]
    private let timestamp: Date
    private(set) var nextExpiration: Date?
    private(set) var needsDeliveryRetry = false
    private var hasPendingReversal = false
    private(set) var owned = Set<String>()
    private var history = PurchaseState.History.empty
    private var fundedCurrent = [UInt64: UUID]()

    var hasHistory: Bool { history == .confirmed }

    /// Prefer the unfinished receipt so finish() addresses the queued delivery.
    /// A newer refund or upgrade supersedes it regardless of sequence order.
    static func read(delivery: Transaction?, reversals: [PurchaseReceipt], at timestamp: Date) async -> Self {
        var transactions = [UInt64: Transaction]()
        var delivered = Set<UInt64>()
        var current = Set<UInt64>()
        func collect(_ transaction: Transaction) {
            if let existing = transactions[transaction.id] {
                guard existing.revocationDate == nil, transaction.revocationDate != nil || transaction.isUpgraded else { return }
            }
            transactions[transaction.id] = transaction
        }
        for await case let .verified(transaction) in Transaction.unfinished
            where PurchaseGroup.allProductIDs.contains(transaction.productID) {
            collect(transaction)
            delivered.insert(transaction.id)
        }
        if let delivery {
            collect(delivery)
            delivered.insert(delivery.id)
        }
        for reversal in reversals {
            collect(reversal.transaction)
            if reversal.delivered { delivered.insert(reversal.transaction.id) }
        }
        for await case let .verified(transaction) in Transaction.currentEntitlements
            where PurchaseGroup.allProductIDs.contains(transaction.productID) {
            collect(transaction)
            current.insert(transaction.id)
        }
        for await case let .verified(transaction) in Transaction.all
            where PurchaseGroup.allProductIDs.contains(transaction.productID) {
            collect(transaction)
        }

        var receipts = [PurchaseReceipt]()
        for transaction in transactions.values {
            let isCurrent = current.contains(transaction.id) && transaction.revocationDate == nil && !transaction.isUpgraded
            let status = await SubscriptionDelivery.status(for: transaction)
            let receipt = PurchaseReceipt(transaction: transaction, status: status,
                                          delivered: delivered.contains(transaction.id), current: isCurrent,
                                          plan: CreditGrantPlanner.plan(for: transaction.creditPurchase, at: timestamp))
            receipts.append(receipt)
        }
        return Self(receipts: receipts, timestamp: timestamp)
    }

    private mutating func schedule(_ date: Date?) {
        if let date { nextExpiration = min(nextExpiration ?? date, date) }
    }

    /// A failed grant read is different from an authoritative missing grant.
    /// Retain an indicator only for the same funded, still-current receipt.
    mutating func record(_ outcome: DeliveryOutcome, for receipt: PurchaseReceipt, matchingRequest: Bool,
                         previous: PurchaseState, account: UUID?) {
        let transaction = receipt.transaction
        let expires = transaction.expirationDate
        if receipt.current, let expires, expires > timestamp { schedule(expires) }

        let previouslyFunded = account != nil && previous.fundedCurrent[transaction.id] == account
        let canRetain: Bool
        switch outcome {
        case let .deferred(until):
            schedule(until)
            canRetain = false
        case .granted, .alreadyGranted:
            schedule(receipt.plan.nextDue)
            canRetain = true
        case let .unresolved(error):
            if error != nil, !hasHistory { history = .unresolved }
            canRetain = error != nil && previouslyFunded
            if error != nil, receipt.annual, receipt.current {
                // A read failure doesn't move the anniversary. At or after
                // the deadline nextDue already points to the following month.
                schedule(receipt.plan.nextDue)
                needsDeliveryRetry = true
            }
        case .reversalPending:
            history = .confirmed
            hasPendingReversal = true
            needsDeliveryRetry = true
            return
        case .reversed, .rejected:
            if receipt.status.verifiesPayment || transaction.revocationDate != nil { history = .confirmed }
            return
        case .historyOnly:
            canRetain = false
        }

        let confirmed = receipt.canDeliver || (receipt.status.verifiesPayment && !matchingRequest)
        if confirmed || outcome.funded || transaction.revocationDate != nil { history = .confirmed }
        guard receipt.current else { return }
        let paidCurrent = receipt.status == .unavailable && canRetain
            && expires.map { $0 > timestamp } == true
        if (receipt.status == .confirmed && (confirmed || outcome.funded)) || paidCurrent {
            owned.insert(transaction.productID)
            if outcome.funded || previouslyFunded { fundedCurrent[transaction.id] = account }
        }
    }

    func result(pending: PurchaseRequestSnapshot, requestsChecked: Bool) -> PurchaseState {
        PurchaseState(history: history, owned: owned, fundedCurrent: fundedCurrent,
                      pending: pending, requestsChecked: requestsChecked, hasPendingReversal: hasPendingReversal)
    }
}

extension Transaction {
    var creditPurchase: CreditPurchase {
        CreditPurchase(id: String(id), originalID: String(originalID), productID: productID,
                       purchasedAt: purchaseDate, expiresAt: expirationDate,
                       revoked: revocationDate != nil, upgraded: isUpgraded)
    }
}
