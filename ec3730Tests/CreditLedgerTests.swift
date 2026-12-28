import XCTest
@testable import ec3730

final class CreditLedgerTests: XCTestCase {
    @MainActor
    func testCatalogPricesEveryPaidTool() throws {
        let services = WhoisXml.current.services.compactMap { $0 as? WhoisXMLService }.map(\.id) + ["webRisk"] + TregHostAPI.allCases.map(\.serviceID)
        XCTAssertEqual(Set(services), Set(CreditCatalog.serviceCharges.keys))
        let completeLookup = try services.reduce(0) { try $0 + XCTUnwrap(CreditCatalog.serviceCharges[$1]) }
        XCTAssertEqual(completeLookup, 4250)
        XCTAssertLessThan(try XCTUnwrap(CreditCatalog.pack(for: "credits.tier1")).credits, completeLookup)
    }

    func testEveryPaidToolCoversWorstPublishedProviderUnitCost() throws {
        // Paid pricing retrieved from https://drs.whoisxmlapi.com/get-pricing on
        // December 24, 2026. Subscriptions assume their entire allowance is used.
        // DRS uses the owner's $30 / 1,000 rate, above the published $29 rate.
        // Web Risk uses Google's paid Lookup API rate, without its free allowance.
        let quotes: [(serviceID: String, priceCents: Int, providerUnits: Int, unitsPerLookup: Int)] = [
            ("1", 5000, 2000, 1),
            ("26", 1400, 2000, 1),
            ("20", 3900, 100, 1),
            ("29", 7900, 2000, 1),
            ("21", 2500, 1000, 1),
            ("8", 4900, 100_000, 1),
            ("webRisk", 50, 1000, 1),
            ("treg-crawl4ai.domains.mail.security", 45, 1000, 1),
            ("treg-moz.web.url.metrics", 100, 150, 1),
            ("treg-dataforseo.web.backlinks.summary", 24036, 10000, 1),
            ("treg-spyfu.google.domain.overview", 50, 1000, 1),
            ("whoisxml-domain-availability", 5000, 2000, 1),
            ("whoisxml-reverse-ip", 3000, 1000, 5),
            ("whoisxml-reverse-mx", 3000, 1000, 5),
            ("whoisxml-reverse-ns", 3000, 1000, 5),
            ("whoisxml-reverse-dns", 3000, 1000, 5),
            ("whoisxml-reverse-whois", 3000, 1000, 1),
            ("whoisxml-subdomains", 3000, 1000, 10),
            ("whoisxml-domains-subdomains-discovery", 3000, 1000, 11),
            ("whoisxml-ip-netblocks", 6900, 10000, 1),
            ("whoisxml-ssl-certificates", 1700, 1000, 1),
            ("whoisxml-threat-intelligence", 12900, 5000, 1),
            ("whoisxml-website-screenshot", 3000, 1000, 1),
            ("whoisxml-domain-info", 3000, 1000, 5),
            ("whoisxml-vpn-proxy-detection", 10000, 1_000_000, 1),
            ("whoisxml-techrecon", 6900, 10000, 1),
            ("whoisxml-bulk-registration-risk", 3000, 1000, 1),
        ]
        XCTAssertEqual(Set(quotes.map(\.serviceID)), Set(CreditCatalog.serviceCharges.keys))
        for quote in quotes {
            let charge = try XCTUnwrap(CreditCatalog.serviceCharges[quote.serviceID])
            XCTAssertGreaterThanOrEqual(charge, 10, quote.serviceID)
            XCTAssertEqual(charge % 10, 0, quote.serviceID)
            // Compare in microdollars without rounding fractional provider unit costs.
            XCTAssertGreaterThanOrEqual(charge * 500 * quote.providerUnits,
                                        quote.priceCents * 10000 * quote.unitsPerLookup, quote.serviceID)
        }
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
    private var requests = WalletPurchaseRequests()

    func purchaseRequests(_ update: PurchaseRequestUpdate) async -> WalletPurchaseRequests {
        requests = update.applying(to: requests)
        return requests
    }

    func expirePurchaseRequests() {
        requests = PurchaseRequestUpdate.read.applying(to: requests, at: .distantFuture)
    }

    private var available = 0
    private var revision = 0
    private var entries = [String: CreditLedgerEntry]()

    func snapshot() -> CreditBalanceSnapshot {
        CreditBalanceSnapshot(balance: available, revision: revision)
    }

    func hasGrant(id: String) -> Bool {
        entries[id]?.kind == .grant && entries[id]?.revoked == false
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
        return CreditLedgerResult(balance: balance, entry: new, revision: revision, changed: new != old)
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
