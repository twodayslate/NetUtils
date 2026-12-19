import Combine
import StoreKit
import StoreKitTest
import XCTest
@testable import ec3730

final class StoreKitModelTests: XCTestCase {
    private var session: SKTestSession!

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Store", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.timeRate = .realTime
    }

    override func tearDown() {
        session?.clearTransactions()
        session?.resetToDefaultState()
    }

    @MainActor
    private func waitForEntitlements(_ identifiers: Set<String>) async {
        let updated = expectation(description: "StoreKit delivered the updated entitlements")
        let observer = StoreKitModel.shared.$purchasedIdentifiers
            .first { $0 == identifiers }
            .sink { _ in updated.fulfill() }
        defer { observer.cancel() }
        await fulfillment(of: [updated], timeout: 5)
    }

    @MainActor
    func testCatalogMatchesConfiguredFeeds() async {
        let store = StoreKitModel()
        await store.loadProducts()
        XCTAssertEqual(store.products(for: .whois).map(\.id), ["whois.monthly.auto", "whois.yearly.auto", "whois.onetime"])
        XCTAssertEqual(store.products(for: .webRisk).map(\.id), ["googlewebrisk.onetime"])
        XCTAssertEqual(Set(store.products.keys), PurchaseGroup.allProductIDs)
        XCTAssertEqual(store.products(for: .whois).map(\.purchaseOption), ["Monthly", "Yearly", "One-Time Purchase"])
    }

    @MainActor
    func testOneTimePurchaseRestoreAndRefundWithoutLoadingProducts() async throws {
        let store = StoreKitModel.shared
        await store.loadProducts()
        store.start()
        let product = try XCTUnwrap(store.products["googlewebrisk.onetime"])
        let outcome = try await store.purchase(product)
        XCTAssertEqual(outcome, .purchased)
        XCTAssertTrue(store.owns(.webRisk))
        XCTAssertFalse(store.owns(.whois))
        XCTAssertFalse(store.owns(.monapi))

        let restored = StoreKitModel()
        try await restored.restore()
        XCTAssertEqual(restored.purchasedIdentifiers, [product.id])
        XCTAssertTrue(restored.products.isEmpty)

        let transaction = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        await waitForEntitlements([])
        await restored.refreshEntitlements()
        XCTAssertFalse(restored.owns(.webRisk))
    }

    @MainActor
    func testExpiredSubscriptionLocksWhoisUnlessPurchasedPermanently() async throws {
        let store = StoreKitModel()
        await store.loadProducts()
        let subscription = try XCTUnwrap(store.products["whois.monthly.auto"])
        _ = try await store.purchase(subscription)
        XCTAssertTrue(store.owns(.whois))
        XCTAssertFalse(store.owns(.webRisk))

        try session.expireSubscription(productIdentifier: subscription.id)
        try await store.restore()
        XCTAssertFalse(store.owns(.whois))

        let lifetime = try XCTUnwrap(store.products["whois.onetime"])
        _ = try await store.purchase(lifetime)
        XCTAssertEqual(store.purchasedIdentifiers, [lifetime.id])
        XCTAssertTrue(store.owns(.whois))
    }

    @MainActor
    func testAskToBuyUnlocksOnlyAfterApprovalViaTransactionUpdates() async throws {
        let store = StoreKitModel.shared
        await store.loadProducts()
        store.start()
        await store.refreshEntitlements()
        let product = try XCTUnwrap(store.products["whois.yearly.auto"])
        session.askToBuyEnabled = true
        let outcome = try await store.purchase(product)
        XCTAssertEqual(outcome, .pending)
        XCTAssertFalse(store.owns(.whois))

        let pending = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
        try session.approveAskToBuyTransaction(identifier: pending.identifier)
        await waitForEntitlements([product.id])
        // Wait for delivery and finishing before the test session clears its transactions.
        for _ in 0 ..< 50 {
            let unfinished = await Transaction.unfinished.first { _ in true }
            if unfinished == nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let remaining = await Transaction.unfinished.first { _ in true }
        XCTAssertNil(remaining)
        XCTAssertTrue(WhoisXml.current.paid)
        XCTAssertTrue(WhoisXmlDnsSectionModel().canQuery)
        XCTAssertTrue(WhoisXmlWhoisSectionModel().canQuery)
        XCTAssertFalse(GoogleWebRisk.current.paid)
    }

    @MainActor
    func testCancelledPurchaseLeavesFeedLocked() async throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Requires StoreKit error simulation.") }
        let store = StoreKitModel()
        await store.loadProducts()
        let product = try XCTUnwrap(store.products["googlewebrisk.onetime"])
        try await session.setSimulatedError(.generic(.userCancelled), forAPI: .purchase)
        let outcome = try await store.purchase(product)
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertFalse(store.owns(.webRisk))
        XCTAssertFalse(store.isProcessing)
    }

    @MainActor
    func testFailedRestorePreservesExistingAccess() async throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Requires StoreKit error simulation.") }
        let store = StoreKitModel()
        await store.loadProducts()
        let product = try XCTUnwrap(store.products["whois.onetime"])
        _ = try await store.purchase(product)
        try await session.setSimulatedError(.generic(.unknown), forAPI: .appStoreSync)
        do {
            try await store.restore()
            XCTFail("Restore should report a sync error")
        } catch is StoreKitError {}
        XCTAssertTrue(store.owns(.whois))
        XCTAssertFalse(store.isProcessing)
    }

    @MainActor
    func testFailedVerificationDoesNotGrantAccess() async throws {
        guard #available(iOS 17, *) else { throw XCTSkip("Requires StoreKit error simulation.") }
        let store = StoreKitModel()
        await store.loadProducts()
        let product = try XCTUnwrap(store.products["googlewebrisk.onetime"])
        try await session.setSimulatedError(.verification(.invalidSignature), forAPI: .verification)
        do {
            _ = try await store.purchase(product)
            XCTFail("An unverified purchase must fail")
        } catch is VerificationResult<Transaction>.VerificationError {}
        await store.refreshEntitlements()
        XCTAssertTrue(store.purchasedIdentifiers.isEmpty)
        XCTAssertFalse(store.isProcessing)
    }
}
