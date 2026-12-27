import Foundation
import KeychainAccess

/// One checkout per wallet and product. A crashed sheet must not block a
/// customer for a full day. Approval or verification can take longer.
struct WalletPurchaseRequest: Codable, Equatable {
    static let approvalLifetime: TimeInterval = 24 * 60 * 60
    let id: UUID
    let start: Date
    private var isPending = false
    private(set) var verificationID: UInt64?

    /// Older clients use this Boolean to select the 24-hour deadline.
    private enum CodingKeys: String, CodingKey {
        case id, start, verificationID
        case isPending = "awaitingApproval"
    }

    enum Phase {
        case checkingOut, awaitingApproval, verifying
    }

    var phase: Phase {
        if verificationID != nil { return .verifying }
        return isPending ? .awaitingApproval : .checkingOut
    }

    mutating func waitForDelivery(verificationID: UInt64? = nil) {
        isPending = true
        self.verificationID = verificationID ?? self.verificationID
    }

    init(start: Date = .now) {
        id = UUID()
        self.start = start
    }

    var deadline: Date {
        start.addingTimeInterval(phase == .checkingOut ? 10 * 60 : Self.approvalLifetime)
    }
}

typealias WalletPurchaseRequests = [String: WalletPurchaseRequest]

/// Only requests belonging to the selected wallet are visible to the UI.
struct PurchaseRequestSnapshot: Equatable {
    var account: UUID?
    // A migrated local request and a shared checkout can have different IDs.
    var products = [String: [WalletPurchaseRequest]]()
    var unidentifiedDeadline: Date?

    func phase(_ productID: String, at date: Date = .now) -> WalletPurchaseRequest.Phase? {
        let live = products[productID]?.filter { $0.deadline > date }
        return live?.first(where: { $0.verificationID != nil })?.phase
            ?? live?.max(by: { $0.start < $1.start })?.phase
    }

    var hasPending: Bool {
        if let unidentifiedDeadline, unidentifiedDeadline > .now { return true }
        return products.values.contains { $0.contains { $0.deadline > .now } }
    }
}

enum PurchaseRequestUpdate {
    case read
    case claim(String, WalletPurchaseRequest)
    case pending(String, UUID, verificationID: UInt64? = nil)
    case release(String, UUID, transactionID: UInt64? = nil)

    func applying(to stored: WalletPurchaseRequests, at date: Date = .now) -> WalletPurchaseRequests {
        var requests = stored.filter { $0.value.deadline > date }
        switch self {
        case .read: break
        case let .claim(claimKey, request):
            if requests[claimKey] == nil, request.deadline > date { requests[claimKey] = request }
        case let .pending(claimKey, id, verificationID):
            // An approval can arrive before the purchase sheet returns.
            // Never resurrect a completed request or replace a newer one.
            if var request = stored[claimKey], request.id == id,
               request.verificationID == nil || request.verificationID == verificationID {
                request.waitForDelivery(verificationID: verificationID)
                if request.deadline > date { requests[claimKey] = request }
            }
        case let .release(claimKey, id, transactionID):
            guard let request = requests[claimKey], request.id == id else { break }
            // The cloud copy may have acquired a verification ID since the
            // local approval was saved. Respect it even on a delayed release.
            if let transactionID, let expected = request.verificationID, expected != transactionID { break }
            requests[claimKey] = nil
        }
        return requests
    }
}

/// Durable local work for a wallet. Only requests that were never published
/// can create a missing claim. A remote completion must not be undone on launch.
struct PurchaseRequestJournal: Codable, Equatable {
    var pending = WalletPurchaseRequests()
    var unpublished = Set<String>()
    // Only a date-only migration has never claimed the wallet. Older journals
    // did not distinguish a new claim from an unsent phase update, so default
    // to updating the original UUID only.
    private(set) var firstClaims: Set<String>?
    var releases = [String: UUID]()
    /// Optional for journals that predate receipt-bound cleanup.
    private(set) var releaseTransactions: [String: UInt64]?

    mutating func setRelease(_ claimKey: String, id: UUID?, transactionID: UInt64? = nil) {
        releases[claimKey] = id
        if transactionID != nil, releaseTransactions == nil { releaseTransactions = [:] }
        releaseTransactions?[claimKey] = transactionID
        if releaseTransactions?.isEmpty == true { releaseTransactions = nil }
    }

    mutating func migrate(_ dates: [String: Date]) {
        for (claimKey, start) in dates {
            if let existing = pending[claimKey], existing.verificationID != nil || existing.start >= start { continue }
            var request = WalletPurchaseRequest(start: start)
            request.waitForDelivery()
            pending[claimKey] = request
            unpublished.insert(claimKey)
            if firstClaims == nil { firstClaims = [] }
            firstClaims?.insert(claimKey)
        }
    }

    mutating func published(_ claimKey: String) {
        unpublished.remove(claimKey)
        firstClaims?.remove(claimKey)
        if firstClaims?.isEmpty == true { firstClaims = nil }
    }

    mutating func expire(at date: Date) {
        pending = pending.filter { $0.value.deadline > date }
        unpublished.formIntersection(pending.keys)
        firstClaims?.formIntersection(unpublished)
        if firstClaims?.isEmpty == true { firstClaims = nil }
    }
}

/// Device-local Ask to Buy markers. The wallet and product identify a request.
/// A marker can prevent another purchase, but never authorizes a credit grant.
actor PendingPurchaseStore {
    static let shared = PendingPurchaseStore()

    private let keychain: Keychain
    private let keychainKey = "pendingRequests"

    init(service: String = "com.twodayslate.ec3730.pendingPurchases") {
        keychain = Keychain(service: service).synchronizable(false).accessibility(.afterFirstUnlockThisDeviceOnly)
    }

    func readJournal() throws -> PurchaseRequestJournal {
        guard let data = try keychain.getData(keychainKey) else { return PurchaseRequestJournal() }
        let decoder = PropertyListDecoder()
        if let journal = try? decoder.decode(PurchaseRequestJournal.self, from: data) { return journal }
        var journal = PurchaseRequestJournal()
        try journal.migrate(decoder.decode([String: Date].self, from: data))
        return journal
    }

    func writeJournal(_ journal: PurchaseRequestJournal) throws {
        if journal.pending.isEmpty, journal.releases.isEmpty {
            try keychain.remove(keychainKey)
        } else {
            try keychain.set(PropertyListEncoder().encode(journal), key: keychainKey)
        }
    }

    /// Date-only access supports the previous on-device format.
    func load() throws -> [String: Date] {
        try readJournal().pending.mapValues(\.start)
    }

    func save(_ requests: [String: Date]) throws {
        if requests.isEmpty {
            try keychain.remove(keychainKey)
        } else {
            try keychain.set(PropertyListEncoder().encode(requests), key: keychainKey)
        }
    }
}
