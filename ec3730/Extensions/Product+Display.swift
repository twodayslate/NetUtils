import Foundation
import StoreKit

extension Product {
    var creditPurchaseTitle: String {
        if let pack = CreditCatalog.pack(for: id) {
            return String(localized: "\(pack.credits.formatted()) credits · \(displayPrice)")
        }
        return purchaseTitle
    }

    var creditAllowanceDescription: String {
        if CreditCatalog.pack(for: id) != nil { return String(localized: "One-time credit pack · No expiry") }
        guard let plan = CreditCatalog.subscription(for: id) else { return displayName }
        switch plan.schedule {
        case .weekly: return String(localized: "\(plan.creditsPerGrant.formatted()) credits every week")
        case .monthly: return String(localized: "\(plan.creditsPerGrant.formatted()) credits every month")
        case .annual: return String(localized: "\(plan.creditsPerGrant.formatted()) credits each month · Billed annually")
        }
    }

    var purchaseTitle: String {
        guard let subscription else { return "Buy for \(displayPrice)" }
        let period = subscription.subscriptionPeriod
        switch (period.unit, period.value) {
        case (.week, 1): return String(localized: "Subscribe for \(displayPrice) per week")
        case (.month, 1): return "Subscribe for \(displayPrice) per month"
        case (.year, 1): return "Subscribe for \(displayPrice) per year"
        default: return "Subscribe for \(displayPrice) every \(period.displayDuration)"
        }
    }

    var purchaseOption: String {
        guard let period = subscription?.subscriptionPeriod else { return "One-Time Purchase" }
        switch (period.unit, period.value) {
        case (.week, 1): return String(localized: "Weekly")
        case (.month, 1): return "Monthly"
        case (.year, 1): return "Yearly"
        default: return "Every \(period.displayDuration)"
        }
    }
}

extension Product.SubscriptionPeriod {
    var displayDuration: String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        return formatter.string(from: DateComponents(subscriptionPeriod: self)) ?? ""
    }
}
