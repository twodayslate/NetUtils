import XCTest
@testable import ec3730

final class CreditGrantPlannerTests: XCTestCase {
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text + "T00:00:00Z")! }

    private func purchase(_ product: String, id: String = "1", start: String, end: String? = nil, revoked: Bool = false) -> CreditPurchase {
        CreditPurchase(id: id, originalID: "original", productID: product, purchasedAt: date(start),
                       expiresAt: end.map(date), revoked: revoked, upgraded: false)
    }

    func testAnnualPlanReconcilesMissedMonthlyInstallmentsWithoutFrontLoadingYear() async throws {
        let annual = purchase("credits.yearly", start: "2027-01-31", end: "2028-01-31")
        let storage = MemoryCreditLedgerStorage()
        let initial = CreditGrantPlanner.grants(for: annual, now: date("2027-01-31"))
        XCTAssertEqual(initial.count, 1)
        for mutation in initial { _ = try await storage.apply(mutation) }
        let afterGap = CreditGrantPlanner.grants(for: annual, now: date("2027-03-31"))
        XCTAssertEqual(afterGap.count, 3)
        for _ in 0 ..< 2 {
            for mutation in afterGap { _ = try await storage.apply(mutation) }
        }
        let balance = await storage.snapshot().balance
        XCTAssertEqual(balance, 36000)
        XCTAssertEqual(CreditGrantPlanner.grants(for: annual, now: date("2029-01-01")).count, 12)
    }

    func testIndividualRenewalIDsGrantSeparatelyEvenWithSameOriginalID() async throws {
        let storage = MemoryCreditLedgerStorage()
        for id in ["renewal1", "renewal2"] {
            let monthly = purchase("credits.monthly", id: id, start: "2027-02-01", end: "2027-03-01")
            for mutation in CreditGrantPlanner.grants(for: monthly, now: date("2027-03-01")) {
                _ = try await storage.apply(mutation)
            }
        }
        let balance = await storage.snapshot().balance
        XCTAssertEqual(balance, 22000)
    }

    func testWeeklyRenewalUsesWeeklyAllowance() async throws {
        let storage = MemoryCreditLedgerStorage()
        let weekly = purchase("credits.weekly", start: "2027-02-01", end: "2027-02-08")
        for mutation in CreditGrantPlanner.grants(for: weekly, now: date("2027-02-01")) {
            _ = try await storage.apply(mutation)
        }
        let balance = await storage.snapshot().balance
        XCTAssertEqual(balance, 800)
    }

    func testCutoverExcludesOldPeriodsAndHonorsCurrentAnnualMonth() async throws {
        let old = purchase("whois.monthly.auto", start: "2025-01-01", end: "2025-02-01")
        XCTAssertTrue(CreditGrantPlanner.grants(for: old, now: date("2027-01-01")).isEmpty)
        let current = purchase("whois.yearly.auto", start: "2026-06-01", end: "2027-06-01")
        let grants = CreditGrantPlanner.grants(for: current, now: date("2026-12-23"))
        XCTAssertEqual(grants.count, 1)
        let storage = MemoryCreditLedgerStorage()
        for mutation in grants { _ = try await storage.apply(mutation) }
        let balance = await storage.snapshot().balance
        XCTAssertEqual(balance, 1100)
    }

    func testFirstPaymentHasADeadlineOnlyWhenEligible() {
        let start = date("2027-01-31")
        for product in ["credits.weekly", "credits.monthly", "credits.yearly"] {
            let receipt = purchase(product, start: "2027-01-31", end: "2028-01-31")
            let early = CreditGrantPlanner.plan(for: receipt, at: start.addingTimeInterval(-2))
            XCTAssertTrue(early.mutations.isEmpty)
            XCTAssertEqual(early.nextDue, start)
            let current = CreditGrantPlanner.plan(for: receipt, at: start)
            XCTAssertEqual(current.mutations.count, 1)
            XCTAssertEqual(current.nextDue, product == "credits.yearly" ? date("2027-02-28") : nil)
        }
        let expired = purchase("whois.monthly.auto", start: "2025-01-01", end: "2025-02-01")
        XCTAssertNil(CreditGrantPlanner.plan(for: expired, at: start).nextDue)
        let annual = purchase("whois.yearly.auto", start: "2026-06-01", end: "2027-06-01")
        let beforeCutover = CreditGrantPlanner.plan(for: annual, at: date("2026-12-01"))
        XCTAssertTrue(beforeCutover.mutations.isEmpty)
        XCTAssertEqual(beforeCutover.nextDue, CreditCatalog.migrationCutover)
    }

    func testAnnualRefundRevokesIssuedInstallmentsAndPreventsFutureGrants() async throws {
        let storage = MemoryCreditLedgerStorage()
        let annual = purchase("credits.yearly", start: "2027-01-01", end: "2028-01-01")
        for mutation in CreditGrantPlanner.grants(for: annual, now: date("2027-03-01")) {
            _ = try await storage.apply(mutation)
        }
        let refunded = purchase("credits.yearly", start: "2027-01-01", end: "2028-01-01", revoked: true)
        for mutation in CreditGrantPlanner.grants(for: refunded, now: date("2027-03-01")) {
            _ = try await storage.apply(mutation)
        }
        // A stale history snapshot on another device cannot restore refunded installments.
        for mutation in CreditGrantPlanner.grants(for: annual, now: date("2027-12-01")) {
            _ = try await storage.apply(mutation)
        }
        let balance = await storage.snapshot().balance
        XCTAssertEqual(balance, 0)
    }

    func testConfiguredPaidProductsMeetMarginAndAnnualValueRequirements() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Store", withExtension: "storekit"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var products = try XCTUnwrap(json["products"] as? [[String: Any]])
        let groups = try XCTUnwrap(json["subscriptionGroups"] as? [[String: Any]])
        products += groups.flatMap { $0["subscriptions"] as? [[String: Any]] ?? [] }
        var prices = [String: Double]()
        for product in products {
            let id = try XCTUnwrap(product["productID"] as? String)
            let amount: Int
            if let pack = CreditCatalog.pack(for: id) { amount = pack.credits } else if let subscription = CreditCatalog.subscription(for: id) {
                amount = subscription.creditsPerGrant * (subscription.schedule == .annual ? 12 : 1)
            } else { continue } // Migration grants honor old lifetime purchases, not new sales.
            let price = try XCTUnwrap(try Double(XCTUnwrap(product["displayPrice"] as? String)))
            prices[id] = price
            let remaining = price * 0.85 - Double(amount) * 0.0005
            XCTAssertGreaterThanOrEqual(remaining / price, 0.10, id)
        }
        let annual = try XCTUnwrap(CreditCatalog.subscription(for: "credits.yearly"))
        let annualPrice = try XCTUnwrap(prices[annual.id])
        for pack in CreditCatalog.packs where prices[pack.id] == annualPrice {
            XCTAssertGreaterThan(annual.creditsPerGrant * 12, pack.credits, pack.id)
        }
    }
}
