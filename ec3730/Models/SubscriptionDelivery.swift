import StoreKit

/// Classify a verified delivery independently of checkout and current ownership.
/// Only the unfinished queue, live updates and direct results authorize new grants.
enum SubscriptionDelivery {
    case confirmed, pastPeriod, unconfirmed

    static func status(for transaction: Transaction) async -> Self {
        guard transaction.productType == .autoRenewable, transaction.reason == .purchase,
              CreditCatalog.activeProductIDs.contains(transaction.productID),
              transaction.revocationDate == nil, !transaction.isUpgraded else { return .confirmed }

        // Ask to Buy can expose a signed transaction before approval.
        guard let status = await transaction.subscriptionStatus,
              case let .verified(latest) = status.transaction else { return .unconfirmed }
        if latest.id == transaction.id {
            switch status.state {
            case .subscribed, .inGracePeriod: return .confirmed
            case .expired, .inBillingRetryPeriod: return .pastPeriod
            default: return .unconfirmed
            }
        }

        // The current status belongs to a different receipt. A verified successor
        // can establish a previous paid period, but its refund only reverses itself.
        guard latest.originalID == transaction.originalID,
              latest.appAccountToken == transaction.appAccountToken,
              latest.purchaseDate >= transaction.purchaseDate else { return .unconfirmed }
        if latest.reason == .renewal { return .pastPeriod }
        guard latest.reason == .purchase, let expiration = transaction.expirationDate,
              expiration <= latest.purchaseDate else { return .unconfirmed }
        switch status.state {
        case .subscribed, .inGracePeriod, .expired, .inBillingRetryPeriod: return .pastPeriod
        case .revoked where latest.revocationDate != nil: return .pastPeriod
        default: return .unconfirmed
        }
    }
}
