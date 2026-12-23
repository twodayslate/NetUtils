import Foundation

/// Share one hosted operation when the same uncached request arrives concurrently.
/// A later explicit lookup is a new operation; service caches are checked before this layer.
@MainActor
final class PaidLookupCoordinator {
    static let shared = PaidLookupCoordinator()
    private var pending = [String: Task<Data, Error>]()

    func perform(key: String, serviceID: String, personalKey: Bool, group: PurchaseGroup,
                 operation: @escaping () async throws -> Data) async throws -> Data {
        let identity = serviceID + "|" + key
        if let task = pending[identity] { return try await task.value }
        let task = Task {
            let store = StoreKitModel.shared
            if personalKey || store.hasLegacyAccessAwaitingConversion(group) {
                return try await operation()
            }
            guard let cost = CreditCatalog.serviceCharges[serviceID] else { throw CreditError.unknownService }
            return try await store.wallet.perform(cost: cost, operation: operation)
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
