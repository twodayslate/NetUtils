import Foundation
import KeychainAccess

/// Device-local Ask to Buy markers. The wallet and product identify a request.
/// A marker can prevent another purchase, but never authorizes a credit grant.
actor PendingPurchaseStore {
    static let shared = PendingPurchaseStore()

    private let keychain: Keychain
    private let key = "pendingRequests"

    init(service: String = "com.twodayslate.ec3730.pendingPurchases") {
        keychain = Keychain(service: service).synchronizable(false).accessibility(.afterFirstUnlockThisDeviceOnly)
    }

    func load() throws -> [String: Date] {
        guard let data = try keychain.getData(key) else { return [:] }
        return try PropertyListDecoder().decode([String: Date].self, from: data)
    }

    func save(_ requests: [String: Date]) throws {
        if requests.isEmpty {
            try keychain.remove(key)
        } else {
            try keychain.set(PropertyListEncoder().encode(requests), key: key)
        }
    }
}
