import Foundation
import StoreKit

extension Product {
    var purchaseTitle: String {
        guard let subscription else { return "Buy for \(displayPrice)" }
        let period = subscription.subscriptionPeriod
        switch (period.unit, period.value) {
        case (.month, 1): return "Subscribe for \(displayPrice) per month"
        case (.year, 1): return "Subscribe for \(displayPrice) per year"
        default: return "Subscribe for \(displayPrice) every \(period.displayDuration)"
        }
    }

    var purchaseOption: String {
        guard let period = subscription?.subscriptionPeriod else { return "One-Time Purchase" }
        switch (period.unit, period.value) {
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
