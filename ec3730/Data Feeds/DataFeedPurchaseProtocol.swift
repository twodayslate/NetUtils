import Foundation

protocol DataFeedPurchaseProtocol: DataFeedService {
    var purchaseGroup: PurchaseGroup { get }
}

extension DataFeedPurchaseProtocol {
    @MainActor
    var paid: Bool {
        StoreKitModel.shared.owns(purchaseGroup)
    }

    @MainActor
    var owned: Bool {
        #if DEBUG
            if purchaseGroup == .whois, UserDefaults.standard.bool(forKey: "FASTLANE_SNAPSHOT") {
                return true
            }
        #endif
        return userKey != nil || paid
    }
}
