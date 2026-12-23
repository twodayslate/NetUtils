import Foundation

/// Construct this only after StoreKit verifies the transaction.
struct CreditPurchase {
    let id: String
    let originalID: String
    let productID: String
    let purchasedAt: Date
    let expiresAt: Date?
    let revoked: Bool
    let upgraded: Bool
}

enum CreditGrantPlanner {
    static func grants(for purchase: CreditPurchase, now: Date = .now,
                       cutover: Date = CreditCatalog.migrationCutover) -> [CreditLedgerMutation] {
        if let pack = CreditCatalog.pack(for: purchase.productID) {
            return [.grant(id: "purchase:\(purchase.id)", amount: pack.credits, revoked: purchase.revoked, date: purchase.purchasedAt)]
        }
        if let amount = CreditCatalog.lifetimeGrants[purchase.productID] {
            return [.grant(id: "lifetime:\(purchase.originalID)", amount: amount, revoked: purchase.revoked, date: purchase.purchasedAt)]
        }
        guard let plan = CreditCatalog.subscription(for: purchase.productID),
              let expiration = purchase.expiresAt, expiration > cutover, !purchase.upgraded || purchase.revoked else { return [] }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let count = plan.schedule == .annual ? 12 : 1
        return (0 ..< count).compactMap { index in
            // Always anchor to the purchase day: Jan 31 -> Feb 28 -> Mar 31.
            guard let start = calendar.date(byAdding: .month, value: index, to: purchase.purchasedAt),
                  start < expiration else { return nil }
            let next = calendar.date(byAdding: .month, value: index + 1, to: purchase.purchasedAt) ?? expiration
            let end = min(next, expiration)
            guard end > cutover else { return nil }
            let due = max(start, cutover)
            guard purchase.revoked || due <= now else { return nil }
            return .grant(id: "subscription:\(purchase.id):\(index)", amount: plan.creditsPerGrant,
                          revoked: purchase.revoked, date: due)
        }
    }
}
