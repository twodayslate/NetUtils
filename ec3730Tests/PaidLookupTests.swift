import XCTest
@testable import ec3730

@MainActor
final class PaidLookupTests: XCTestCase {
    private var savedStore: StoreKitModel!

    override func setUp() async throws {
        savedStore = StoreKitModel.shared
    }

    override func tearDown() async throws {
        StoreKitModel.shared = savedStore
    }

    private func wallet(credits: Int) async throws -> CreditWallet {
        let ledger = MemoryCreditLedgerStorage()
        if credits > 0 { _ = try await ledger.apply(.grant(id: "fixture", amount: credits, revoked: false, date: .now)) }
        let wallet = CreditWallet(storage: ledger)
        StoreKitModel.shared = StoreKitModel(wallet: wallet, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await wallet.refresh()
        return wallet
    }

    func testConcurrentDeliverySharesOneSuccessfulEmptyResultAndOneCharge() async throws {
        let wallet = try await wallet(credits: 100)
        let coordinator = PaidLookupCoordinator()
        var requests = 0
        let operation = {
            requests += 1
            try await Task.sleep(nanoseconds: 20_000_000)
            return Data("{}".utf8)
        }
        async let first = coordinator.perform(key: "same", serviceID: "1", personalKey: false, group: .whois, operation: operation)
        async let repeated = coordinator.perform(key: "same", serviceID: "1", personalKey: false, group: .whois, operation: operation)
        let results = try await [first, repeated]
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(wallet.balance, 40)
        let history = try await wallet.spendingHistory()
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.amount, 60)
        XCTAssertEqual(history.first?.serviceID, "1")
        XCTAssertNotNil(history.first?.spentAt)
    }

    func testAlreadyCancelledCallerSkipsPreflightAndProvider() async throws {
        let wallet = try await wallet(credits: 100)
        let coordinator = PaidLookupCoordinator()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await coordinator.perform(key: "cancelled", serviceID: "1", personalKey: false, group: .whois,
                                                 preflight: { XCTFail("A cancelled caller must not start preflight") }) {
                XCTFail("A cancelled caller must not start a provider request")
                return Data()
            }
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(wallet.balance, 100)
    }

    func testCancellingOnePreflightCallerKeepsOtherCallerAndOneCharge() async throws {
        let wallet = try await wallet(credits: 100)
        let coordinator = PaidLookupCoordinator()
        let misses = [expectation(description: "First cache miss"), expectation(description: "Second cache miss")]
        let cache = ObservedPaidLookupCache(misses: misses)
        let gate = PaidLookupGate(started: expectation(description: "Provider preflight"))
        var checks = 0
        var requests = 0
        let preflight = { checks += 1; await gate.wait() }
        let operation = { requests += 1; return Data("{}".utf8) }
        let first = Task {
            try await coordinator.perform(key: "shared", serviceID: "1", personalKey: false, group: .whois,
                                          cache: cache, preflight: preflight, operation: operation)
        }
        await fulfillment(of: [gate.started], timeout: 5)
        let second = Task {
            try await coordinator.perform(key: "shared", serviceID: "1", personalKey: false, group: .whois,
                                          cache: cache, preflight: preflight, operation: operation)
        }
        await fulfillment(of: misses, timeout: 5)
        first.cancel()
        gate.open()
        do { _ = try await first.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError) }
        let result = try await second.value
        XCTAssertEqual(result, Data("{}".utf8))
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(wallet.balance, 40)
    }

    func testZeroCreditCallerCannotKeepACancelledPaidLookupAlive() async throws {
        let wallet = try await wallet(credits: 100)
        let coordinator = PaidLookupCoordinator()
        let missed = expectation(description: "Zero-credit caller missed the cache")
        let cache = ObservedPaidLookupCache(misses: [missed])
        let gate = PaidLookupGate(started: expectation(description: "Paid preflight"))
        let operation = {
            XCTFail("Neither caller authorized this request after cancellation")
            return Data()
        }
        let paid = Task {
            try await coordinator.perform(key: "same", serviceID: "1", personalKey: false, group: .whois,
                                          preflight: { await gate.wait() }, operation: operation)
        }
        await fulfillment(of: [gate.started], timeout: 5)
        let limited = Task {
            let settings = HostToolConfiguration(tool: .whois, values: [:], maximumCharge: 0)
            return try await coordinator.perform(
                key: "same", serviceID: "1", personalKey: false, group: .whois,
                cache: cache, configuration: settings, operation: operation
            )
        }
        await fulfillment(of: [missed], timeout: 5)
        paid.cancel()
        gate.open()
        do {
            _ = try await paid.value
            XCTFail("Expected cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
        do {
            _ = try await limited.value
            XCTFail("Expected a fresh confirmation")
        } catch { XCTAssertEqual(error as? CreditError, .priceChanged) }
        XCTAssertEqual(wallet.balance, 100)
    }

    func testAllPreflightCallersCanCancelAndReplacementStillSharesOneRequest() async throws {
        let wallet = try await wallet(credits: 200)
        let coordinator = PaidLookupCoordinator()
        let misses = (1 ... 4).map { expectation(description: "Caller \($0) missed cache") }
        let cache = ObservedPaidLookupCache(misses: misses)
        let oldGate = PaidLookupGate(started: expectation(description: "Abandoned preflight"))
        let newGate = PaidLookupGate(started: expectation(description: "Replacement preflight"))
        var checks = 0
        var requests = 0
        let operation = { requests += 1; return Data("{}".utf8) }
        let abandonedPreflight = { checks += 1; await oldGate.wait() }
        let first = Task {
            try await coordinator.perform(key: "replacement", serviceID: "1", personalKey: false, group: .whois,
                                          cache: cache, preflight: abandonedPreflight, operation: operation)
        }
        await fulfillment(of: [oldGate.started], timeout: 5)
        let second = Task {
            try await coordinator.perform(key: "replacement", serviceID: "1", personalKey: false, group: .whois,
                                          cache: cache, preflight: abandonedPreflight, operation: operation)
        }
        await fulfillment(of: Array(misses.prefix(2)), timeout: 5)
        first.cancel()
        second.cancel()
        let replacement = Task {
            try await coordinator.perform(key: "replacement", serviceID: "1", personalKey: false, group: .whois,
                                          cache: cache, preflight: { checks += 1; await newGate.wait() }, operation: operation)
        }
        await fulfillment(of: [newGate.started], timeout: 5)
        // Let the abandoned worker finish after the replacement is registered.
        oldGate.open()
        for task in [first, second] {
            do { _ = try await task.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError) }
        }
        let joined = Task {
            try await coordinator.perform(key: "replacement", serviceID: "1", personalKey: false, group: .whois,
                                          cache: cache, preflight: {
                XCTFail("The old worker must not remove the replacement's pending request")
                throw DataFeedError.parse
            }, operation: operation)
        }
        await fulfillment(of: [misses[2], misses[3]], timeout: 5)
        newGate.open()
        let results = try await [replacement.value, joined.value]
        XCTAssertEqual(results, [Data("{}".utf8), Data("{}".utf8)])
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(wallet.balance, 140)
    }

    func testCancellationDuringReservationReleasesHoldWithoutProviderRequest() async throws {
        let storage = DeferredReservationStorage(started: expectation(description: "Credit reservation saved"))
        _ = try await storage.apply(.grant(id: "fixture", amount: 100, revoked: false, date: .now))
        let wallet = CreditWallet(storage: storage)
        StoreKitModel.shared = StoreKitModel(wallet: wallet, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await wallet.refresh()
        let coordinator = PaidLookupCoordinator()
        let cache = TimedCache(expiresIn: 600)
        let task = Task {
            try await coordinator.perform(key: "reserving", serviceID: "1", personalKey: false, group: .whois, cache: cache) {
                XCTFail("Cancellation before dispatch must skip the provider")
                return Data("{}".utf8)
            }
        }
        await fulfillment(of: [storage.started], timeout: 5)
        task.cancel()
        await storage.confirmReservation()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError) }
        let snapshot = try await storage.snapshot()
        let cached: Data? = cache.value(for: "reserving")
        XCTAssertNil(cached)
        XCTAssertEqual(snapshot.balance, 100)
        XCTAssertEqual(wallet.balance, 100)
    }

    func testCancellationAfterDispatchStillChargesAndCachesValidatedSuccess() async throws {
        let wallet = try await wallet(credits: 100)
        let coordinator = PaidLookupCoordinator()
        let gate = PaidLookupGate(started: expectation(description: "Provider request dispatched"))
        let cache = TimedCache(expiresIn: 600)
        let expected = Data("{}".utf8)
        let task = Task {
            try await coordinator.perform(key: "dispatched", serviceID: "1", personalKey: false, group: .whois, cache: cache) {
                await gate.wait()
                return expected
            }
        }
        await fulfillment(of: [gate.started], timeout: 5)
        task.cancel()
        gate.open()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(wallet.balance, 40)
        let result = try await coordinator.perform(key: "dispatched", serviceID: "1", personalKey: false, group: .whois, cache: cache) {
            XCTFail("The paid result must remain cached")
            return Data()
        }
        XCTAssertEqual(result, expected)
        XCTAssertEqual(wallet.balance, 40)
    }

    func testFailedResponseDoesNotConsumeCredits() async throws {
        let wallet = try await wallet(credits: 100)
        let coordinator = PaidLookupCoordinator()
        let cache = TimedCache(expiresIn: 600)
        do {
            _ = try await coordinator.perform(key: "failed", serviceID: "1", personalKey: false, group: .whois, cache: cache) {
                throw DataFeedError.parse
            }
            XCTFail("Expected failure")
        } catch {}
        XCTAssertEqual(wallet.balance, 100)
        let cached: Data? = cache.value(for: "failed")
        XCTAssertNil(cached)
        let result = try await coordinator.perform(key: "failed", serviceID: "1", personalKey: false, group: .whois, cache: cache) {
            Data("{}".utf8)
        }
        XCTAssertEqual(result, Data("{}".utf8))
        XCTAssertEqual(wallet.balance, 40)
    }

    func testFailedPreflightDoesNotChargeOrCacheAndCanBeRetried() async throws {
        let wallet = try await wallet(credits: 100)
        let coordinator = PaidLookupCoordinator()
        let cache = TimedCache(expiresIn: 600)
        var checks = 0
        var requests = 0
        let preflight = {
            checks += 1
            if checks == 1 { throw DataFeedError.lowBalance(balance: 0) }
        }
        let operation = {
            requests += 1
            return Data("{}".utf8)
        }
        do {
            _ = try await coordinator.perform(key: "preflight", serviceID: "1", personalKey: false, group: .whois,
                                              cache: cache, preflight: preflight, operation: operation)
            XCTFail("Expected preflight failure")
        } catch {}
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(wallet.balance, 100)
        let cached: Data? = cache.value(for: "preflight")
        XCTAssertNil(cached)
        for _ in 0 ..< 2 {
            let result = try await coordinator.perform(key: "preflight", serviceID: "1", personalKey: false, group: .whois,
                                                       cache: cache, preflight: preflight, operation: operation)
            XCTAssertEqual(result, Data("{}".utf8))
        }
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(wallet.balance, 40)
    }

    func testInsufficientCreditsPreventProviderRequest() async throws {
        _ = try await wallet(credits: 50)
        var requested = false
        do {
            _ = try await PaidLookupCoordinator().perform(key: "blocked", serviceID: "1", personalKey: false, group: .whois) {
                requested = true
                return Data()
            }
            XCTFail("Expected insufficient balance")
        } catch {
            XCTAssertEqual(error as? CreditError, .insufficientBalance(required: 60, available: 50))
        }
        XCTAssertFalse(requested)
    }

    func testPersonalKeyUsesNoNetUtilsCredits() async throws {
        let wallet = try await wallet(credits: 0)
        _ = try await PaidLookupCoordinator().perform(key: "own-key", serviceID: "1", personalKey: true, group: .whois) {
            Data("{}".utf8)
        }
        XCTAssertEqual(wallet.balance, 0)
    }

    func testRoundedToolsRequireAndDeductTheirFullCharge() async throws {
        let prices = [("20", 780), ("29", 80), ("21", 50), ("26", 20), ("8", 10), ("webRisk", 10),
                      ("whoisxml-ip-netblocks", 20), ("whoisxml-ssl-certificates", 40),
                      ("whoisxml-threat-intelligence", 60), ("whoisxml-vpn-proxy-detection", 10), ("whoisxml-techrecon", 20)]
        for (serviceID, charge) in prices {
            let group: PurchaseGroup = serviceID == "webRisk" ? .webRisk : .whois
            let insufficient = try await wallet(credits: charge - 1)
            let coordinator = PaidLookupCoordinator()
            do {
                _ = try await coordinator.perform(key: "insufficient", serviceID: serviceID, personalKey: false, group: group) {
                    XCTFail("An underfunded lookup must not dispatch: \(serviceID)")
                    return Data("{}".utf8)
                }
                XCTFail("Expected insufficient balance: \(serviceID)")
            } catch {
                XCTAssertEqual(error as? CreditError, .insufficientBalance(required: charge, available: charge - 1))
            }
            XCTAssertEqual(insufficient.balance, charge - 1)

            let funded = try await wallet(credits: charge)
            var requests = 0
            _ = try await coordinator.perform(key: "funded", serviceID: serviceID, personalKey: false, group: group) {
                requests += 1
                return Data("{}".utf8)
            }
            XCTAssertEqual(requests, 1)
            XCTAssertEqual(funded.balance, 0)
            let history = try await funded.spendingHistory()
            XCTAssertEqual(history.count, 1)
            XCTAssertEqual(history.first?.amount, charge)
            XCTAssertEqual(history.first?.serviceID, serviceID)
        }
    }

    func testHistoryExcludesPersonalKeysFailuresAndCacheHits() async throws {
        let wallet = try await wallet(credits: 1000)
        let coordinator = PaidLookupCoordinator()
        let cache = TimedCache(expiresIn: 600)
        _ = try await coordinator.perform(key: "personal-history", serviceID: "1", personalKey: true, group: .whois) {
            Data("{}".utf8)
        }
        do {
            _ = try await coordinator.perform(key: "failed-history", serviceID: "1", personalKey: false, group: .whois) { throw DataFeedError.parse }
        } catch {}
        for _ in 0 ..< 2 {
            _ = try await coordinator.perform(key: "cached-history", serviceID: "1", personalKey: false, group: .whois, cache: cache) {
                Data("{}".utf8)
            }
        }
        let history = try await wallet.spendingHistory()
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.amount, 60)
        XCTAssertEqual(history.first?.serviceID, "1")
    }

    func testUnknownHostedServiceFailsClosed() async throws {
        _ = try await wallet(credits: 100)
        do {
            _ = try await PaidLookupCoordinator().perform(key: "unknown", serviceID: "unpriced", personalKey: false, group: .whois) { Data() }
            XCTFail("An unpriced hosted service must not be free")
        } catch { XCTAssertEqual(error as? CreditError, .unknownService) }
    }
}

@MainActor
private final class PaidLookupGate {
    let started: XCTestExpectation
    private var continuation: CheckedContinuation<Void, Never>?
    init(started: XCTestExpectation) { self.started = started }

    func wait() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            started.fulfill()
        }
    }

    func open() {
        continuation?.resume()
        continuation = nil
    }
}

private final class ObservedPaidLookupCache: TimedCache {
    private var misses: [XCTestExpectation]
    init(misses: [XCTestExpectation]) {
        self.misses = misses
        super.init(expiresIn: 600)
    }

    override func value<T>(for key: String) -> T? {
        let result: T? = super.value(for: key)
        if result == nil, !misses.isEmpty { misses.removeFirst().fulfill() }
        return result
    }
}

private actor DeferredReservationStorage: CreditLedgerStorage {
    nonisolated let started: XCTestExpectation
    private let ledger = MemoryCreditLedgerStorage()
    private var continuation: CheckedContinuation<Void, Never>?
    init(started: XCTestExpectation) { self.started = started }
    func accountToken() async throws -> UUID { await ledger.accountToken() }
    func snapshot() async throws -> CreditBalanceSnapshot { await ledger.snapshot() }

    func apply(_ mutation: CreditLedgerMutation) async throws -> CreditLedgerResult {
        let result = try await ledger.apply(mutation)
        if case .reserve = mutation {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                started.fulfill()
            }
        }
        return result
    }

    func confirmReservation() {
        continuation?.resume()
        continuation = nil
    }
}
