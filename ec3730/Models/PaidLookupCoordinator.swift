import Foundation

/// Share the complete lookup, including provider preflight and caching after payment.
/// Cache reads, flight registration, and cache writes are serialized on the main actor.
@MainActor
final class PaidLookupCoordinator {
    static let shared = PaidLookupCoordinator()
    private struct LookupKey: Hashable {
        let serviceID: String
        let serverCached: Bool
        let cacheKey: String
        let maximumCharge: Int?
    }

    private struct Lookup: Sendable {
        let id: UUID
        let callers: PaidLookupCallers
        let task: Task<Data, Error>
    }

    private var pending = [LookupKey: Lookup]()

    func perform(key: String, serviceID: String, personalKey: Bool, group: PurchaseGroup,
                 serverCached: Bool = false,
                 cache: TimedCache? = nil, configuration: HostToolConfiguration? = nil, preflight: @escaping () async throws -> Void = {},
                 operation: @escaping () async throws -> Data) async throws -> Data {
        try Task.checkCancellation()
        if let cached: Data = cache?.value(for: key) { return cached }
        let cost = CreditCatalog.charge(for: serviceID, configuration: configuration)
        // A caller that authorized zero credits must not keep a paid request alive.
        let identity = LookupKey(serviceID: serviceID, serverCached: serverCached, cacheKey: key,
                                 maximumCharge: configuration?.maximumCharge ?? cost)
        let callerID = UUID()
        let lookup: Lookup
        if let existing = pending[identity], existing.callers.add(callerID) {
            lookup = existing
        } else {
            let lookupID = UUID()
            let callers = PaidLookupCallers()
            _ = callers.add(callerID)
            let task = Task {
                defer {
                    // An abandoned preflight may finish after a replacement has started.
                    if self.pending[identity]?.id == lookupID { self.pending.removeValue(forKey: identity) }
                }
                try Task.checkCancellation()
                try await preflight()
                try Task.checkCancellation()
                let store = StoreKitModel.shared
                let dispatch = {
                    // Check again after the asynchronous credit reservation. Once this
                    // boundary is crossed, a validated success must still be charged.
                    try callers.beginDispatch()
                    return try await operation()
                }
                let data: Data
                if serverCached || personalKey || store.hasLegacyAccessAwaitingConversion(group) {
                    data = try await dispatch()
                } else {
                    // Legacy access may have converted to credits during provider preflight.
                    guard let cost, let maximum = identity.maximumCharge else {
                        throw CreditError.unknownService
                    }
                    guard cost <= maximum else { throw CreditError.priceChanged }
                    data = try await store.wallet.perform(cost: cost, serviceID: serviceID, operation: dispatch)
                }
                // Publish only validated, paid results, before this flight can be removed.
                cache?.add(data, for: key)
                return data
            }
            lookup = Lookup(id: lookupID, callers: callers, task: task)
            pending[identity] = lookup
        }

        return try await withTaskCancellationHandler {
            let data = try await lookup.task.value
            try Task.checkCancellation()
            return data
        } onCancel: {
            if lookup.callers.cancel(callerID) { lookup.task.cancel() }
        }
    }
}

/// Cancellation handlers run outside the main actor. The lock makes the last
/// caller's cancellation and the provider-dispatch boundary one atomic decision.
private final class PaidLookupCallers: @unchecked Sendable {
    private let lock = NSLock()
    private var active = Set<UUID>()
    private var abandoned = false
    private var dispatched = false

    func add(_ id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !abandoned else { return false }
        active.insert(id)
        return true
    }

    /// Returns whether the worker can be cancelled without interrupting a paid request.
    func cancel(_ id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        active.remove(id)
        guard active.isEmpty, !dispatched else { return false }
        abandoned = true
        return true
    }

    func beginDispatch() throws {
        lock.lock(); defer { lock.unlock() }
        guard !abandoned, !active.isEmpty else { throw CancellationError() }
        dispatched = true
    }
}

extension Service {
    var creditServiceID: String? {
        if let service = self as? TregHostService { return service.api.serviceID }
        if let service = self as? WhoisXMLService { return service.id }
        if self is GoogleWebRisk.GoogleWebRiskLookupService { return "webRisk" }
        return nil
    }
}
