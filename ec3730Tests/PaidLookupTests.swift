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

    func testUnknownHostedServiceFailsClosed() async throws {
        _ = try await wallet(credits: 100)
        do {
            _ = try await PaidLookupCoordinator().perform(key: "unknown", serviceID: "unpriced", personalKey: false, group: .whois) { Data() }
            XCTFail("An unpriced hosted service must not be free")
        } catch { XCTAssertEqual(error as? CreditError, .unknownService) }
    }
}
