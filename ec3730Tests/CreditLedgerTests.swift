import XCTest
@testable import ec3730

final class CreditLedgerTests: XCTestCase {
    @MainActor
    func testCatalogPricesEveryPaidToolAndBasePackCoversFiveCompleteLookups() throws {
        let services = WhoisXml.current.services.compactMap { $0 as? WhoisXMLService }.map(\.id) + ["webRisk"]
        XCTAssertEqual(Set(services), Set(CreditCatalog.serviceCharges.keys))
        let completeLookup = try services.reduce(0) { try $0 + XCTUnwrap(CreditCatalog.serviceCharges[$1]) }
        XCTAssertEqual(completeLookup, 1964)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(CreditCatalog.pack(for: "credits.tier2")).credits, completeLookup * 5)
        XCTAssertLessThan(try XCTUnwrap(CreditCatalog.pack(for: "credits.tier1")).credits, completeLookup)
    }

    func testRepeatedGrantRetainsPurchasedAmountAfterCatalogChange() async throws {
        let storage = MemoryCreditLedgerStorage()
        _ = try await storage.apply(.grant(id: "transaction:1", amount: 500, revoked: false, date: .now))
        let repeated = try await storage.apply(.grant(id: "transaction:1", amount: 1000, revoked: false, date: .now))
        XCTAssertEqual(repeated.balance, 500)
        XCTAssertEqual(repeated.entry.amount, 500)
    }

    func testConcurrentReservationsCannotSpendTheSameBalanceTwice() async throws {
        let storage = MemoryCreditLedgerStorage()
        _ = try await storage.apply(.grant(id: "transaction:1", amount: 100, revoked: false, date: .now))
        let successes = await withTaskGroup(of: Bool.self) { group in
            for id in 0 ..< 10 {
                group.addTask {
                    do {
                        _ = try await storage.apply(.reserve(id: "lookup:\(id)", amount: 60, date: .now))
                        return true
                    } catch { return false }
                }
            }
            var count = 0
            for await success in group where success { count += 1 }
            return count
        }
        XCTAssertEqual(successes, 1)
        let balance = await storage.snapshot().balance
        XCTAssertEqual(balance, 40)
    }

    func testReserveCommitAndRepeatedDeliveryOnlyChargeOnce() async throws {
        let storage = MemoryCreditLedgerStorage()
        _ = try await storage.apply(.grant(id: "transaction:1", amount: 100, revoked: false, date: .now))
        for _ in 0 ..< 3 {
            _ = try await storage.apply(.reserve(id: "lookup:1", amount: 60, date: .now))
            _ = try await storage.apply(.commit(id: "lookup:1"))
        }
        // A late error cannot release a successful lookup's charge.
        let lateFailure = try await storage.apply(.release(id: "lookup:1"))
        XCTAssertEqual(lateFailure.balance, 40)
        XCTAssertEqual(lateFailure.entry.kind, .spent)
    }

    func testFailedLookupReturnsReservationExactlyOnce() async throws {
        let storage = MemoryCreditLedgerStorage()
        _ = try await storage.apply(.grant(id: "transaction:1", amount: 100, revoked: false, date: .now))
        _ = try await storage.apply(.reserve(id: "lookup:1", amount: 60, date: .now))
        _ = try await storage.apply(.release(id: "lookup:1"))
        let repeated = try await storage.apply(.release(id: "lookup:1"))
        XCTAssertEqual(repeated.balance, 100)
        do {
            _ = try await storage.apply(.commit(id: "lookup:1"))
            XCTFail("A released lookup must not become a new charge")
        } catch {
            XCTAssertEqual(error as? CreditError, .operationClosed)
        }
    }

    func testRefundCreatesDebtAndStaleTransactionsCannotRegrantCredits() async throws {
        let storage = MemoryCreditLedgerStorage()
        _ = try await storage.apply(.grant(id: "transaction:1", amount: 100, revoked: false, date: .now))
        _ = try await storage.apply(.reserve(id: "lookup:1", amount: 60, date: .now))
        _ = try await storage.apply(.commit(id: "lookup:1"))
        let refund = try await storage.apply(.grant(id: "transaction:1", amount: 100, revoked: true, date: .now))
        XCTAssertEqual(refund.balance, -60)
        let stale = try await storage.apply(.grant(id: "transaction:1", amount: 100, revoked: false, date: .now))
        XCTAssertEqual(stale.balance, -60)
        let replenished = try await storage.apply(.grant(id: "transaction:2", amount: 100, revoked: false, date: .now))
        XCTAssertEqual(replenished.balance, 40)
    }

    func testOperationIDCannotBeReusedWithADifferentCharge() async throws {
        let storage = MemoryCreditLedgerStorage()
        _ = try await storage.apply(.grant(id: "transaction:1", amount: 100, revoked: false, date: .now))
        _ = try await storage.apply(.reserve(id: "lookup:1", amount: 60, date: .now))
        do {
            _ = try await storage.apply(.reserve(id: "lookup:1", amount: 1, date: .now))
            XCTFail("A duplicate operation must retain its original charge")
        } catch {
            XCTAssertEqual(error as? CreditError, .invalidOperation)
        }
        let balance = await storage.snapshot().balance
        XCTAssertEqual(balance, 40)
    }
}

actor MemoryCreditLedgerStorage: CreditLedgerStorage {
    private let token = UUID()
    private var available = 0
    private var revision = 0
    private var entries = [String: CreditLedgerEntry]()

    func snapshot() -> CreditBalanceSnapshot {
        CreditBalanceSnapshot(balance: available, revision: revision)
    }

    func accountToken() -> UUID {
        token
    }

    func spendingHistory() async throws -> [CreditLedgerEntry] {
        entries.values.filter { $0.kind == .spent }
    }

    func apply(_ mutation: CreditLedgerMutation) throws -> CreditLedgerResult {
        let old = entries[mutation.id]
        let new = try mutation.entry(replacing: old)
        let balance = try mutation.updatedBalance(available, old: old, new: new)
        available = balance
        entries[mutation.id] = new
        if old != new { revision += 1 }
        return CreditLedgerResult(balance: balance, entry: new, revision: revision)
    }
}

actor UnavailableCreditStorage: CreditLedgerStorage {
    private let storage = MemoryCreditLedgerStorage()
    private let error: Error
    private var available = false
    init(error: Error = CreditError.unavailable) { self.error = error }
    func setAvailable() { available = true }
    func accountToken() async throws -> UUID {
        guard available else { throw error }
        return await storage.accountToken()
    }

    func snapshot() async throws -> CreditBalanceSnapshot {
        guard available else { throw error }
        return await storage.snapshot()
    }

    func apply(_ mutation: CreditLedgerMutation) async throws -> CreditLedgerResult {
        guard available else { throw error }
        return try await storage.apply(mutation)
    }
}
