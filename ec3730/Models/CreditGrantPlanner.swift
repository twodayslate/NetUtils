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
    struct Plan {
        var mutations = [CreditLedgerMutation]()
        var nextDue: Date?
    }

    static func grants(for purchase: CreditPurchase, now: Date = .now,
                       cutover: Date = CreditCatalog.migrationCutover) -> [CreditLedgerMutation] {
        plan(for: purchase, at: now, cutover: cutover).mutations
    }

    static func plan(for purchase: CreditPurchase, at timestamp: Date,
                     cutover: Date = CreditCatalog.migrationCutover) -> Plan {
        if let pack = CreditCatalog.pack(for: purchase.productID) {
            return Plan(mutations: [.grant(id: "purchase:\(purchase.id)", amount: pack.credits,
                                           revoked: purchase.revoked, date: purchase.purchasedAt)])
        }
        if let amount = CreditCatalog.lifetimeGrants[purchase.productID] {
            return Plan(mutations: [.grant(id: "lifetime:\(purchase.originalID)", amount: amount,
                                           revoked: purchase.revoked, date: purchase.purchasedAt)])
        }
        guard let plan = CreditCatalog.subscription(for: purchase.productID),
              let expiration = purchase.expiresAt, expiration > cutover,
              !purchase.upgraded || purchase.revoked else { return Plan() }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let count = plan.schedule == .annual ? 12 : 1
        var result = Plan()
        for index in 0 ..< count {
            // Always anchor to the purchase day: Jan 31 -> Feb 28 -> Mar 31.
            guard let start = calendar.date(byAdding: .month, value: index, to: purchase.purchasedAt),
                  start < expiration else { break }
            let next = calendar.date(byAdding: .month, value: index + 1, to: purchase.purchasedAt) ?? expiration
            let end = min(next, expiration)
            guard end > cutover else { continue }
            let due = max(start, cutover)
            if !purchase.revoked, due > timestamp {
                result.nextDue = due
                break
            }
            result.mutations.append(.grant(id: "subscription:\(purchase.id):\(index)", amount: plan.creditsPerGrant,
                                           revoked: purchase.revoked, date: due))
        }
        return result
    }
}
