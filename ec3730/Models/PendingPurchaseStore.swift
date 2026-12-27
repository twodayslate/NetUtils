import Foundation
import KeychainAccess

/// One checkout per wallet and product. A crashed sheet must not block a
/// customer for a full day. Only an Ask to Buy result extends that deadline.
struct WalletPurchaseRequest: Codable, Equatable {
    static let approvalLifetime: TimeInterval = 24 * 60 * 60
    let id: UUID
    let start: Date
    var awaitingApproval = false

    init(start: Date = .now) {
        id = UUID()
        self.start = start
    }

    var deadline: Date {
        start.addingTimeInterval(awaitingApproval ? Self.approvalLifetime : 10 * 60)
    }
}

typealias WalletPurchaseRequests = [String: WalletPurchaseRequest]

enum PurchaseRequestUpdate {
    case read
    case claim(String, WalletPurchaseRequest)
    case pending(String, UUID)
    case release(String, UUID)

    func applying(to stored: WalletPurchaseRequests, at date: Date = .now) -> WalletPurchaseRequests {
        var requests = stored.filter { $0.value.deadline > date }
        switch self {
        case .read: break
        case let .claim(claimKey, request):
            if requests[claimKey] == nil { requests[claimKey] = request }
        case let .pending(claimKey, id):
            // An approval can arrive before the purchase sheet returns.
            // Never resurrect a completed request or replace a newer one.
            if var request = stored[claimKey], request.id == id {
                request.awaitingApproval = true
                if request.deadline > date { requests[claimKey] = request }
            }
        case let .release(claimKey, id):
            if requests[claimKey]?.id == id { requests[claimKey] = nil }
        }
        return requests
    }
}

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
