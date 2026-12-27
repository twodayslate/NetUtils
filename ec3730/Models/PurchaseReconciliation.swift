import Foundation
import StoreKit

/// A refresh replaces all three UI decisions together. The wallet balance is
/// separately revisioned and is never evidence of a particular purchase.
struct PurchaseState: Equatable {
    var hasHistory: Bool?
    var owned = Set<String>()
    var pending = PurchaseRequestSnapshot()
}

extension PurchaseRequestSnapshot {
    func matches(_ transaction: Transaction) -> Bool {
        guard let account, transaction.appAccountToken == nil || transaction.appAccountToken == account,
              transaction.reason == .purchase, !transaction.isUpgraded,
              let request = products[transaction.productID] else { return false }
        if let expected = request.verificationID { return transaction.id == expected }
        // Ask to Buy has no receipt ID until approval. Ignore older purchases
        // and allow for StoreKit's millisecond timestamp precision.
        return transaction.purchaseDate.timeIntervalSince(request.start) > -0.001
    }
}

/// Each receipt gets one status and one decision, regardless of how many
/// StoreKit sequences (or direct callbacks) supplied it.
struct PurchaseReceipt {
    let transaction: Transaction
    let status: SubscriptionDelivery
    let delivered: Bool
    let current: Bool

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
    let nextExpiration: Date?
    private(set) var owned = Set<String>()
    private(set) var hasHistory = false

    /// Prefer the unfinished receipt so finish() addresses the queued delivery.
    /// A newer refund or upgrade supersedes it regardless of sequence order.
    static func read(delivery: Transaction?) async -> Self {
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
        var nextExpiration: Date?
        for transaction in transactions.values {
            let isCurrent = current.contains(transaction.id) && transaction.revocationDate == nil && !transaction.isUpgraded
            let status = await SubscriptionDelivery.status(for: transaction)
            let receipt = PurchaseReceipt(transaction: transaction, status: status,
                                          delivered: delivered.contains(transaction.id), current: isCurrent)
            receipts.append(receipt)
            if let deadline = receipt.nextDeadline {
                nextExpiration = min(nextExpiration ?? deadline, deadline)
            }
        }
        return Self(receipts: receipts, nextExpiration: nextExpiration)
    }

    /// Record the result using the request that existed when reconciliation
    /// started. Completing or releasing it cannot change another decision.
    mutating func record(_ receipt: PurchaseReceipt, matchingRequest: Bool, funded: Bool) {
        let confirmed = receipt.status.verifiesPayment && !matchingRequest
        guard receipt.canDeliver || confirmed || funded || receipt.transaction.revocationDate != nil else { return }
        hasHistory = true
        // During a status outage a verified, unexpired current entitlement
        // and its exact paid grant can retain ownership. Neither alone suffices.
        guard receipt.current else { return }
        let paidCurrent = receipt.status == .unavailable && funded
            && receipt.transaction.expirationDate.map { $0 > .now } == true
        if receipt.status == .confirmed || paidCurrent { owned.insert(receipt.transaction.productID) }
    }

    func result(pending: PurchaseRequestSnapshot) -> PurchaseState {
        PurchaseState(hasHistory: hasHistory, owned: owned, pending: pending)
    }
}

private extension PurchaseReceipt {
    var nextDeadline: Date? {
        guard let expiration = transaction.expirationDate, expiration > Date(),
              transaction.revocationDate == nil, !transaction.isUpgraded else { return nil }
        if annual {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            for month in 1 ..< 12 {
                if let installment = calendar.date(byAdding: .month, value: month, to: transaction.purchaseDate),
                   installment > Date(), installment < expiration { return installment }
            }
        }
        return current ? expiration : nil
    }
}

extension Transaction {
    var creditPurchase: CreditPurchase {
        CreditPurchase(id: String(id), originalID: String(originalID), productID: productID,
                       purchasedAt: purchaseDate, expiresAt: expirationDate,
                       revoked: revocationDate != nil, upgraded: isUpgraded)
    }
}
