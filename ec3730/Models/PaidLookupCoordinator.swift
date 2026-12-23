import Foundation

/// Share the complete lookup, including provider preflight and caching after payment.
/// Cache reads, flight registration, and cache writes are serialized on the main actor.
@MainActor
final class PaidLookupCoordinator {
    static let shared = PaidLookupCoordinator()
    private var pending = [String: Task<Data, Error>]()

    func perform(key: String, serviceID: String, personalKey: Bool, group: PurchaseGroup,
                 cache: TimedCache? = nil, preflight: @escaping () async throws -> Void = {},
                 operation: @escaping () async throws -> Data) async throws -> Data {
        let identity = serviceID + "|" + key
        if let cached: Data = cache?.value(for: key) { return cached }
        if let task = pending[identity] { return try await task.value }
        let task = Task {
            try await preflight()
            let store = StoreKitModel.shared
            let data: Data
            if personalKey || store.hasLegacyAccessAwaitingConversion(group) {
                data = try await operation()
            } else {
                guard let cost = CreditCatalog.serviceCharges[serviceID] else { throw CreditError.unknownService }
                data = try await store.wallet.perform(cost: cost, operation: operation)
            }
            // Publish only validated, paid results, before this flight can be removed.
            cache?.add(data, for: key)
            return data
        }
        pending[identity] = task
        defer { pending.removeValue(forKey: identity) }
        return try await task.value
    }
}

extension Service {
    var creditServiceID: String? {
        if let service = self as? WhoisXMLService { return service.id }
        if self is GoogleWebRisk.GoogleWebRiskLookupService { return "webRisk" }
        return nil
    }
}
