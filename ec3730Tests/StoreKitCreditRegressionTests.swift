import StoreKit
import StoreKitTest
import XCTest
@testable import ec3730

final class StoreKitCreditRegressionTests: XCTestCase {
    private var session: SKTestSession!

    override func setUpWithError() throws {
        let bundle = Bundle(for: Self.self)
        let catalogURL = try XCTUnwrap(bundle.url(forResource: "Store", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: catalogURL)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.timeRate = .realTime
    }

    override func tearDown() {
        session.clearTransactions()
        session.resetToDefaultState()
    }

    @MainActor
    private func makeStore() -> StoreKitModel {
        StoreKitModel(wallet: CreditWallet(storage: MemoryCreditLedgerStorage()),
                      defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    @MainActor
    func testSubscriptionDurationChangesGrantNewPlanOnlyAtRenewal() async throws {
        for current in CreditCatalog.subscriptions {
            for next in CreditCatalog.subscriptions where next.id != current.id {
                session.clearTransactions()
                let store = try StoreKitModel(wallet: CreditWallet(storage: MemoryCreditLedgerStorage()),
                                              defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
                await store.loadProducts()
                _ = try await store.purchase(XCTUnwrap(store.products[current.id]))
                XCTAssertEqual(store.creditBalance, current.creditsPerGrant)

                let product = try XCTUnwrap(store.products[next.id])
                let outcome = try await store.purchase(product)
                XCTAssertEqual(outcome, .purchased, "\(current.id) to \(next.id)")
                XCTAssertEqual(store.creditBalance, current.creditsPerGrant)
                XCTAssertEqual(store.purchasedIdentifiers, [current.id])
                let subscription = try XCTUnwrap(product.subscription)
                let statuses = try await subscription.status
                let preferences = try statuses.map { try $0.renewalInfo.payloadValue.autoRenewPreference }
                XCTAssertTrue(preferences.contains(next.id))

                try session.forceRenewalOfSubscription(productIdentifier: current.id)
                // Sync the forced renewal before reading StoreKit's updated history.
                try await store.restore()
                XCTAssertEqual(store.creditBalance, current.creditsPerGrant + next.creditsPerGrant)
                XCTAssertEqual(store.purchasedIdentifiers, [next.id])
                try await store.restore()
                XCTAssertEqual(store.creditBalance, current.creditsPerGrant + next.creditsPerGrant)
            }
        }
    }

    @MainActor
    func testRestoreIgnoresReceiptsBoundToAnotherWallet() async throws {
        let first = makeStore()
        await first.loadProducts()
        _ = try await first.purchase(XCTUnwrap(first.products["credits.tier1"]))
        let second = try StoreKitModel(wallet: CreditWallet(storage: MemoryCreditLedgerStorage()),
                                       defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
        await second.loadProducts()
        _ = try await second.purchase(XCTUnwrap(second.products["credits.tier2"]))

        for _ in 0 ..< 2 {
            try await second.restore()
            XCTAssertEqual(second.creditBalance, 10000)
            XCTAssertNil(second.creditError)
            XCTAssertNil(second.wallet.message)
            try await first.restore()
            XCTAssertEqual(first.creditBalance, 500)
            XCTAssertNil(first.creditError)
        }
    }

    @MainActor
    func testRestoreWithOnlyForeignReceiptsDoesNotGrantOrReportAccountChange() async throws {
        let first = makeStore()
        await first.loadProducts()
        _ = try await first.purchase(XCTUnwrap(first.products["credits.tier1"]))
        let other = try StoreKitModel(wallet: CreditWallet(storage: MemoryCreditLedgerStorage()),
                                      defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))

        try await other.restore()

        XCTAssertEqual(other.creditBalance, 0)
        XCTAssertNil(other.creditError)
        XCTAssertNil(other.wallet.message)
        XCTAssertEqual(first.creditBalance, 500)
    }

    @MainActor
    func testForeignUnfinishedPurchaseRemainsRecoverableByOriginalWallet() async throws {
        let storage = FailingGrantCreditStorage()
        let original = try StoreKitModel(wallet: CreditWallet(storage: storage),
                                         defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
        await original.loadProducts()
        do {
            _ = try await original.purchase(XCTUnwrap(original.products["credits.tier1"]))
            XCTFail("The failed grant must leave the purchase unfinished")
        } catch { XCTAssertEqual(error as? CreditError, .unavailable) }
        let pending = await Transaction.unfinished.first { _ in true }
        let transaction = try XCTUnwrap(pending).payloadValue
        let other = try StoreKitModel(wallet: CreditWallet(storage: MemoryCreditLedgerStorage()),
                                      defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))

        try await other.restore()
        XCTAssertEqual(other.creditBalance, 0)
        let stillPending = await Transaction.unfinished.first { _ in true }
        XCTAssertEqual(try XCTUnwrap(stillPending).payloadValue.id, transaction.id)
        await storage.allowGrants()
        try await original.restore()
        XCTAssertEqual(original.creditBalance, 500)
        let remaining = await Transaction.unfinished.first { _ in true }
        XCTAssertNil(remaining)
    }
}

private actor FailingGrantCreditStorage: CreditLedgerStorage {
    private let storage = MemoryCreditLedgerStorage()
    private var grantsAllowed = false

    func allowGrants() {
        grantsAllowed = true
    }

    func accountToken() async -> UUID {
        await storage.accountToken()
    }

    func snapshot() async -> CreditBalanceSnapshot {
        await storage.snapshot()
    }

    func apply(_ mutation: CreditLedgerMutation) async throws -> CreditLedgerResult {
        guard grantsAllowed else { throw CreditError.unavailable }
        return try await storage.apply(mutation)
    }
}
