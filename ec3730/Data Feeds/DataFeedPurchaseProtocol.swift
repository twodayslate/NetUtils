import Foundation

protocol DataFeedPurchaseProtocol: DataFeedService {
    var purchaseGroup: PurchaseGroup { get }
}

@MainActor
extension DataFeedPurchaseProtocol {
    var paid: Bool {
        (StoreKitModel.shared.creditBalance ?? 0) > 0 || StoreKitModel.shared.hasLegacyAccessAwaitingConversion(purchaseGroup)
    }

    var owned: Bool {
        #if DEBUG
            if purchaseGroup == .whois, UserDefaults.standard.bool(forKey: "FASTLANE_SNAPSHOT") {
                return true
            }
        #endif
        return userKey != nil || paid
    }
}
