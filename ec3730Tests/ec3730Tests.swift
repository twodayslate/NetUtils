import Combine
import CoreLocation
import SimpleCommon
import StoreKit
import StoreKitTest
import XCTest
@testable import ec3730

final class HostToolVisibilityTests: XCTestCase {
    @MainActor
    func testMovingVisibleToolsSkipsHiddenToolsAndPreservesResultsAndOrder() throws {
        let suite = "HostToolVisibilityTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([FreeWhois.lookupService.name], forKey: HostViewModel.disabledToolsKey)
        let model = HostViewModel(defaults: defaults)
        let lookup = HostToolLookupSpy()
        _ = try lookup.configure(addresses: ["127.0.0.1"])
        model.sections[0] = HostViewSection(model: model, sectionModel: lookup)
        let originalOrder = model.sections.map(\.sectionModel.service.name)
        model.setToolVisibility("WHOIS", isVisible: false)
        model.setToolVisibility("DNS", isVisible: false)

        model.moveVisibleTool("Simple IP Lookup", by: 1)
        XCTAssertEqual(Array(model.visibleSections.prefix(2).map(\.sectionModel.service.name)), ["Reputation", "Simple IP Lookup"])
        XCTAssertEqual(model.sections[1].sectionModel.service.name, "WHOIS")
        XCTAssertEqual(model.sections[2].sectionModel.service.name, "DNS")
        XCTAssertTrue(model.sections[3].sectionModel === lookup)
        XCTAssertEqual(lookup.dataToCopy, "[\"127.0.0.1\"]")

        let restored = HostViewModel(defaults: defaults)
        XCTAssertEqual(restored.sections.map(\.sectionModel.service.name), model.sections.map(\.sectionModel.service.name))
        XCTAssertEqual(restored.hiddenTools, ["WHOIS", "DNS"])
        XCTAssertEqual(Array(restored.visibleSections.prefix(2).map(\.sectionModel.service.name)), ["Reputation", "Simple IP Lookup"])

        model.moveVisibleTool("Simple IP Lookup", by: -1)
        XCTAssertEqual(model.sections.map(\.sectionModel.service.name), originalOrder)
        XCTAssertTrue(model.sections.first?.sectionModel === lookup)
        XCTAssertEqual(lookup.dataToCopy, "[\"127.0.0.1\"]")
    }

    @MainActor
    func testVisibleToolMovesStopAtFilteredBoundaries() throws {
        let suite = "HostToolVisibilityTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: defaults)
        let originalOrder = model.sections.map(\.sectionModel.service.name)
        model.hiddenTools = originalOrder.filter { !["WHOIS", "Reputation"].contains($0) }

        model.moveVisibleTool("WHOIS", by: -1)
        model.moveVisibleTool("Reputation", by: 1)
        model.moveVisibleTool("DNS", by: 1)
        XCTAssertEqual(model.sections.map(\.sectionModel.service.name), originalOrder)

        model.setToolVisibility("Reputation", isVisible: false)
        model.moveVisibleTool("WHOIS", by: -1)
        model.moveVisibleTool("WHOIS", by: 1)
        XCTAssertEqual(model.sections.map(\.sectionModel.service.name), originalOrder)
    }

    @MainActor
    func testHiddenToolStillRunsAndKeepsResultsWhileDisabledToolDoesNotRun() async throws {
        let suite = "HostToolVisibilityTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: defaults)
        let lookup = HostToolLookupSpy()
        let name = lookup.service.name
        model.disabledTools += model.sections.map(\.sectionModel.service.name).filter { $0 != name }
        model.sections = [HostViewSection(model: model, sectionModel: lookup)]
        model.setToolVisibility(name, isVisible: false)
        XCTAssertTrue(model.visibleSections.isEmpty)
        XCTAssertTrue(model.sections.first?.sectionModel === lookup)

        await model.query(url: URL(string: "https://127.0.0.1"))
        XCTAssertEqual(lookup.queryCount, 1)
        XCTAssertFalse(lookup.content.isEmpty)
        XCTAssertEqual(model.sections.first?.sectionModel.dataToCopy, "[\"127.0.0.1\"]")
        model.setToolVisibility(name, isVisible: true)
        XCTAssertTrue(model.visibleSections.first?.sectionModel === lookup)
        XCTAssertFalse(lookup.content.isEmpty)

        model.setToolEnabled(name, isEnabled: false)
        XCTAssertTrue(model.sections.isEmpty)
        await model.query(url: URL(string: "https://127.0.0.1"))
        XCTAssertEqual(lookup.queryCount, 1)
    }

    @MainActor
    func testLegacyDisabledToolsStaySeparateFromPersistentVisibilityFilter() throws {
        let suite = "HostToolVisibilityTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["WHOIS"], forKey: "hostviewmodel.hidden")
        let model = HostViewModel(defaults: defaults)
        XCTAssertTrue(model.disabledTools.contains("WHOIS"))
        XCTAssertFalse(model.sections.contains { $0.sectionModel.service.name == "WHOIS" })
        model.sections.reverse()
        let order = model.sections.map(\.sectionModel.service.name)
        model.setToolVisibility("Simple IP Lookup", isVisible: false)
        XCTAssertEqual(model.sections.map(\.sectionModel.service.name), order)

        let restored = HostViewModel(defaults: defaults)
        XCTAssertEqual(restored.disabledTools, model.disabledTools)
        XCTAssertEqual(restored.hiddenTools, ["Simple IP Lookup"])
        XCTAssertEqual(restored.sections.map(\.sectionModel.service.name), order)
        XCTAssertFalse(restored.visibleSections.contains { $0.sectionModel.service.name == "Simple IP Lookup" })
        restored.setToolEnabled("WHOIS", isEnabled: true)
        XCTAssertTrue(restored.visibleSections.contains { $0.sectionModel.service.name == "WHOIS" })
        XCTAssertEqual(restored.hiddenTools, ["Simple IP Lookup"])
    }

    @MainActor
    func testExecutedLookupWithToolErrorReportsCompletion() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: defaults)
        let lookup = HostToolLookupSpy()
        lookup.failure = DataFeedError.parse
        model.sections = [HostViewSection(model: model, sectionModel: lookup)]
        var result: HostViewModel.QueryOutcome?

        await model.query(url: URL(string: "https://example.com")) { result = $0 }

        guard case let .completed(errors)? = result else {
            return XCTFail("A tool failure after execution must remain a completed lookup")
        }
        XCTAssertEqual(lookup.queryCount, 1)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors.first?.localizedDescription, DataFeedError.parse.localizedDescription)
    }
}

@MainActor
final class HostToolLookupSpy: LocalDnsModel {
    var queryCount = 0
    var cost = 0
    var failure: Error?

    override func creditCost(configuration: HostToolConfiguration?) -> Int {
        configuration?.isEnabled == false ? 0 : cost
    }

    override func query(url: URL? = nil) async throws -> Data {
        queryCount += 1
        latestQueriedUrl = url
        latestQueryDate = .now
        if let failure { throw failure }
        return try configure(addresses: ["127.0.0.1"])
    }
}

final class StoreKitModelTests: XCTestCase {
    private var session: SKTestSession!
    private var ledger: MemoryCreditLedgerStorage!
    private var previousStore: StoreKitModel!

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Store", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.timeRate = .realTime
        ledger = MemoryCreditLedgerStorage()
    }

    override func tearDown() async throws {
        session?.clearTransactions()
        session?.resetToDefaultState()
        await MainActor.run {
            if let previousStore { StoreKitModel.shared = previousStore }
        }
    }

    @MainActor
    private func makeStore(shared: Bool = false) -> StoreKitModel {
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        if shared {
            previousStore = StoreKitModel.shared
            StoreKitModel.shared = store
        }
        return store
    }

    @MainActor
    private func waitForBalance(_ amount: Int, in store: StoreKitModel) async {
        let updated = expectation(description: "StoreKit granted the expected credits")
        let observer = store.wallet.$balance.first { $0 == amount }.sink { _ in updated.fulfill() }
        defer { observer.cancel() }
        await fulfillment(of: [updated], timeout: 10)
    }

    @MainActor
    private func waitForPrices(in store: StoreKitModel, currency: String) async {
        let updated = expectation(description: "StoreKit delivered prices in \(currency)")
        let observer = store.$products.first { products in
            Set(products.keys) == PurchaseGroup.allProductIDs && products.values.allSatisfy { $0.priceFormatStyle.currencyCode == currency }
        }.sink { _ in updated.fulfill() }
        defer { observer.cancel() }
        await fulfillment(of: [updated], timeout: 10)
    }

    @MainActor
    func testStorefrontChangesRefreshDisplayedPrices() async throws {
        let store = makeStore()
        session.storefront = "USA"
        store.start()
        await waitForPrices(in: store, currency: "USD")
        for (storefront, currency) in [("GBR", "GBP"), ("USA", "USD")] {
            session.storefront = storefront
            await waitForPrices(in: store, currency: currency)
            let products = try await Product.products(for: ["credits.tier2"])
            let expected = try XCTUnwrap(products.first)
            XCTAssertEqual(store.products[expected.id]?.displayPrice, expected.displayPrice)
        }
    }

    @MainActor
    func testCatalogOffersSharedPacksAndSubscriptions() async {
        let store = makeStore()
        await store.loadProducts()
        XCTAssertEqual(store.products(for: .credits).map(\.id), CreditCatalog.activeProductIDs)
        XCTAssertEqual(Set(store.products.keys), PurchaseGroup.allProductIDs)
        XCTAssertEqual(store.products["credits.tier2"]?.type, .consumable)
        XCTAssertEqual(store.products["credits.weekly"]?.purchaseOption, "Weekly")
        XCTAssertEqual(store.products["credits.yearly"]?.price, Decimal(string: "99.99"))
    }

    @MainActor
    func testConsumablesCanBeBoughtRepeatedlyAndRestoreDoesNotReplenishSpentCredits() async throws {
        let store = makeStore(shared: true)
        await store.loadProducts()
        let pack = try XCTUnwrap(store.products["credits.tier1"])
        _ = try await store.purchase(pack)
        _ = try await store.purchase(pack)
        XCTAssertEqual(store.creditBalance, 1000)
        _ = try await store.wallet.apply(.reserve(id: "lookup:restore", amount: 60, date: .now))
        _ = try await store.wallet.apply(.commit(id: "lookup:restore"))
        let restored = makeStore()
        try await restored.restore()
        XCTAssertEqual(restored.creditBalance, 940)
        XCTAssertFalse(restored.owns(.credits)) // Consumables are balances, not permanent entitlements.
    }

    @MainActor
    func testFullySpentConsumablesAreFoundOnRestoreAfterRelaunch() async throws {
        let store = makeStore(shared: true)
        await store.loadProducts()
        _ = try await store.purchase(XCTUnwrap(store.products["credits.tier1"]))
        _ = try await store.wallet.perform(cost: 500) { Data("result".utf8) }
        let restored = makeStore()
        StoreKitModel.shared = restored
        let controller = DataFeedSubscriptionTableViewController()

        for _ in 0 ..< 2 {
            let message = try await controller.restorePurchases()
            XCTAssertNil(message)
            XCTAssertEqual(restored.hasPurchaseHistory, true)
            XCTAssertEqual(restored.creditBalance, 0)
            XCTAssertTrue(restored.purchasedIdentifiers.isEmpty)
        }
    }

    @MainActor
    func testRestoreReportsNoPurchasesForEmptyVerifiedHistory() async throws {
        let store = makeStore(shared: true)
        let controller = DataFeedSubscriptionTableViewController()

        let message = try await controller.restorePurchases()

        XCTAssertEqual(message, String(localized: "No previous purchases were found."))
        XCTAssertEqual(store.hasPurchaseHistory, false)
        XCTAssertEqual(store.creditBalance, 0)
    }

    @MainActor
    func testCreditPreflightRejectionPreservesPreviousResultsAndReportsBlocked() async throws {
        let store = makeStore(shared: true)
        _ = try await ledger.apply(.grant(id: "fixture", amount: 100, revoked: false, date: .now))
        await store.refreshEntitlements()
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: defaults)
        let lookup = HostToolLookupSpy()
        lookup.cost = 60
        let previousData = try lookup.configure(addresses: ["192.0.2.1"])
        let previousURL = try XCTUnwrap(URL(string: "https://previous.example"))
        lookup.latestQueriedUrl = previousURL
        model.sections = [HostViewSection(model: model, sectionModel: lookup)]
        XCTAssertEqual(model.estimatedCreditCost, 60)
        XCTAssertEqual(store.creditBalance, 100)
        // Simulate another device spending after the query bar showed sufficient funds.
        _ = try await ledger.apply(.reserve(id: "other-device", amount: 60, date: .now))
        _ = try await ledger.apply(.commit(id: "other-device"))
        var result: HostViewModel.QueryOutcome?

        await model.query(url: URL(string: "https://next.example")) { result = $0 }

        guard case let .blocked(error)? = result else {
            return XCTFail("Preflight rejection must not report a completed lookup for history")
        }
        XCTAssertEqual(error as? CreditError, .insufficientBalance(required: 60, available: 40))
        XCTAssertEqual(result?.errors.count, 1)
        XCTAssertEqual(lookup.queryCount, 0)
        XCTAssertEqual(lookup.latestQueriedUrl, previousURL)
        XCTAssertEqual(lookup.latestData, previousData)
        XCTAssertFalse(model.isQuerying)
    }

    @MainActor
    func testUnavailableCreditPreflightReportsBlockedWithoutReplacingResults() async throws {
        let store = StoreKitModel(wallet: CreditWallet(storage: UnavailableCreditStorage()), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        previousStore = StoreKitModel.shared
        StoreKitModel.shared = store
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: defaults)
        let lookup = HostToolLookupSpy()
        lookup.cost = 60
        let previousData = try lookup.configure(addresses: ["192.0.2.1"])
        model.sections = [HostViewSection(model: model, sectionModel: lookup)]
        XCTAssertEqual(model.estimatedCreditCost, 60)
        var result: HostViewModel.QueryOutcome?

        await model.query(url: URL(string: "https://next.example")) { result = $0 }

        guard case let .blocked(error)? = result else {
            return XCTFail("An unavailable wallet must prevent lookup execution and history saving")
        }
        XCTAssertEqual(error as? CreditError, .unavailable)
        XCTAssertEqual(lookup.queryCount, 0)
        XCTAssertEqual(lookup.latestData, previousData)
        XCTAssertFalse(model.isQuerying)
    }

    @MainActor
    func testAllLegacyLifetimeProductsConvertOnceAndShareOneBalance() async throws {
        let store = makeStore(shared: true)
        for product in ["whois.onetime", "googlewebrisk.onetime", "monapi.onetime"] {
            _ = try await session.buyProduct(identifier: product)
        }
        try await AppStore.sync()
        await store.refreshEntitlements()
        XCTAssertEqual(store.creditBalance, 685_000)
        XCTAssertEqual(store.convertedLegacyProducts, Set(CreditCatalog.lifetimeGrants.keys))
        XCTAssertFalse(store.hasLegacyAccessAwaitingConversion(.whois))
        XCTAssertTrue(GoogleWebRiskSectionModel().canQuery)
        let restored = makeStore()
        try await restored.restore()
        XCTAssertEqual(restored.creditBalance, 685_000)
    }

    @MainActor
    func testRefundReversesConsumableGrantAndRetainsSpentDebt() async throws {
        let store = makeStore(shared: true)
        store.start()
        await store.loadProducts()
        _ = try await store.purchase(XCTUnwrap(store.products["credits.tier1"]))
        _ = try await store.wallet.apply(.reserve(id: "lookup:refund", amount: 60, date: .now))
        _ = try await store.wallet.apply(.commit(id: "lookup:refund"))
        let transaction = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        try await AppStore.sync()
        await store.refreshEntitlements()
        await waitForBalance(-60, in: store)
        XCTAssertEqual(store.creditBalance, -60)
        XCTAssertFalse(WhoisXmlDnsSectionModel().canQuery)
    }

    @MainActor
    func testCancellationAndExpirationDoNotRemoveGrantedCredits() async throws {
        let store = makeStore()
        await store.loadProducts()
        _ = try await store.purchase(XCTUnwrap(store.products["credits.monthly"]))
        XCTAssertEqual(store.creditBalance, 11000)
        try session.expireSubscription(productIdentifier: "credits.monthly")
        try await store.restore()
        XCTAssertEqual(store.creditBalance, 11000)
        XCTAssertFalse(store.owns(.credits))
    }

    @MainActor
    func testLegacySubscriptionUsesAffordableConversionAllowance() async throws {
        let store = makeStore()
        _ = try await session.buyProduct(identifier: "whois.monthly.auto")
        try await AppStore.sync()
        await store.refreshEntitlements()
        XCTAssertEqual(store.creditBalance, 1100)
        XCTAssertTrue(store.convertedLegacyProducts.contains("whois.monthly.auto"))
    }

    @MainActor
    func testMissedSubscriptionRenewalIsGrantedOnceFromHistory() async throws {
        let store = makeStore()
        await store.loadProducts()
        _ = try await store.purchase(XCTUnwrap(store.products["credits.monthly"]))
        XCTAssertEqual(store.creditBalance, 11000)
        try session.forceRenewalOfSubscription(productIdentifier: "credits.monthly")
        // No update listener is running: a later launch/restore must catch up.
        let restored = makeStore()
        try await restored.restore()
        XCTAssertEqual(restored.creditBalance, 22000)
        try await restored.restore()
        XCTAssertEqual(restored.creditBalance, 22000)
    }

    @MainActor
    func testAskToBuyGrantsOnlyAfterApprovalThroughUpdates() async throws {
        let store = makeStore(shared: true)
        await store.loadProducts()
        store.start()
        await store.refreshEntitlements()
        session.askToBuyEnabled = true
        let pack = try XCTUnwrap(store.products["credits.tier1"])
        let outcome = try await store.purchase(pack)
        XCTAssertEqual(outcome, .pending)
        await store.refreshEntitlements()
        XCTAssertTrue(store.hasPendingPurchase)
        XCTAssertFalse(store.canPurchase(pack))
        let retry = try await store.purchase(pack)
        XCTAssertEqual(retry, .pending)
        XCTAssertEqual(session.allTransactions().filter(\.pendingAskToBuyConfirmation).count, 1)
        XCTAssertEqual(store.creditBalance, 0)
        let pending = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
        try session.approveAskToBuyTransaction(identifier: pending.identifier)
        // Publish the StoreKitTest approval before simulating a foreground refresh.
        try await AppStore.sync()
        await store.refreshEntitlements()
        await waitForBalance(500, in: store)
        await store.refreshEntitlements()
        XCTAssertEqual(store.creditBalance, 500)
        XCTAssertFalse(store.hasPendingPurchase)
        XCTAssertTrue(store.canPurchase(pack))
    }

    @MainActor
    func testCancelledPurchaseAndFailedVerificationGrantNothing() async throws {
        let store = makeStore()
        await store.loadProducts()
        let product = try XCTUnwrap(store.products["credits.tier1"])
        try await session.setSimulatedError(.generic(.userCancelled), forAPI: .purchase)
        let outcome = try await store.purchase(product)
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(store.creditBalance, 0)
        try await session.setSimulatedError(nil, forAPI: .purchase)
        try await session.setSimulatedError(.verification(.invalidSignature), forAPI: .verification)
        do {
            _ = try await store.purchase(product)
            XCTFail("Unverified purchases must not grant credits")
        } catch is VerificationResult<Transaction>.VerificationError {}
        XCTAssertEqual(store.creditBalance, 0)
    }

    @MainActor
    func testICloudUnavailablePreventsPurchaseAndPreservesLegacyAccessUntilMigrationCompletes() async throws {
        let storage = UnavailableCreditStorage()
        let store = try StoreKitModel(wallet: CreditWallet(storage: storage), defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
        previousStore = StoreKitModel.shared
        StoreKitModel.shared = store
        await store.loadProducts()
        do {
            _ = try await store.purchase(XCTUnwrap(store.products["credits.tier1"]))
            XCTFail("Purchases require an available iCloud ledger")
        } catch { XCTAssertEqual(error as? CreditError, .unavailable) }
        XCTAssertTrue(session.allTransactions().isEmpty)
        _ = try await session.buyProduct(identifier: "whois.onetime")
        try await AppStore.sync()
        await store.refreshEntitlements()
        XCTAssertTrue(store.hasLegacyAccessAwaitingConversion(.whois))
        XCTAssertTrue(WhoisXmlWhoisSectionModel().canQuery)
        XCTAssertTrue(store.convertedLegacyProducts.isEmpty)
        await storage.setAvailable()
        try await store.restore()
        XCTAssertEqual(store.creditBalance, 300_000)
        XCTAssertFalse(store.hasLegacyAccessAwaitingConversion(.whois))
    }

    @MainActor
    func testSharedCreditRestoreWorksFromEitherProviderScreen() async throws {
        let store = makeStore(shared: true)
        _ = try await session.buyProduct(identifier: "googlewebrisk.onetime")
        try await AppStore.sync()
        await store.refreshEntitlements()
        let whois = DataFeedSubscriptionTableViewController(subscriber: WhoisXml.current)
        let message = try await whois.restorePurchases()
        XCTAssertNil(message)
        XCTAssertEqual(store.creditBalance, 10000)
    }
}

final class PagesGridGeometryTests: XCTestCase {
    func testSharedGridKeepsAsymmetricFoldWidthsAndRecommendedMargins() {
        let viewport = CGSize(width: 760, height: 600)
        let division = CGRect(x: 320, y: -50, width: 60, height: 800)
        for accessibility in [false, true] {
            let result = SimplePageGridGeometry().frames(itemHeights: [108, 108, 108, 108],
                                                         viewport: viewport, reservedRegions: [division],
                                                         accessibilitySize: accessibility)
            XCTAssertEqual(result.items[0].minX, 16)
            XCTAssertEqual(result.items[0].maxX, division.minX)
            XCTAssertEqual(result.items[1].minX, division.maxX)
            XCTAssertEqual(result.items[1].maxX, viewport.width - 16)
            XCTAssertTrue(result.items.allSatisfy { !$0.intersects(division) })
        }
    }

    func testSharedGridAvoidsHorizontalAndEdgeOcclusions() {
        let viewport = CGSize(width: 760, height: 600)
        for region in [CGRect(x: 0, y: 280, width: 760, height: 40),
                       CGRect(x: -10, y: 0, width: 40, height: 600)] {
            let result = SimplePageGridGeometry().frames(itemHeights: Array(repeating: 108, count: 8),
                                                         viewport: viewport, reservedRegions: [region])
            XCTAssertEqual(result.items.count, 8)
            XCTAssertTrue(result.items.allSatisfy { !$0.intersects(region) })
        }
    }
}

final class PageLayoutTests: XCTestCase {
    func testExistingTabChoicesArePreservedWhenScannerIsAdded() {
        let layout = PageLayout(rawValue: "host,connectivity,ping,device,-viewSource,pages,-settings|host,connectivity,ping,device,viewSource")
        XCTAssertEqual(layout.tabs, [.host, .connectivity, .ping, .device, .pages])
        XCTAssertFalse(layout.isVisible(.scanner))
        XCTAssertTrue(layout.tiles.contains(.scanner))
        XCTAssertEqual(PageLayout(rawValue: layout.rawValue), layout)
    }

    func testGridVisibilityPersistsIndependentlyFromTabVisibility() {
        var layout = PageLayout()
        let tabs = layout.tabs
        let order = layout.order
        layout.shared.setGridVisible(false, for: .host)
        let restored = PageLayout(rawValue: layout.rawValue)
        XCTAssertEqual(restored, layout)
        XCTAssertEqual(restored.tabs, tabs)
        XCTAssertEqual(restored.order, order)
        XCTAssertFalse(restored.tiles.contains(.host))
        XCTAssertTrue(restored.isVisible(.host))
        layout.setVisible(true, for: .viewSource)
        XCTAssertFalse(layout.tiles.contains(.host))
        XCTAssertTrue(layout.tiles.contains(.viewSource))
    }

    func testSharedCompactSettingsMovesPreserveNavigationAndRejectStaleRows() throws {
        var layout = PageLayout()
        layout.setVisible(true, for: .viewSource)
        let rows = layout.shared.presentation(tabLimit: 5)
        XCTAssertTrue(rows.tabs.prefix(4).contains(.pages))
        let pagesIndex = try XCTUnwrap(rows.pages.firstIndex(of: .pages))
        XCTAssertFalse(layout.shared.moveTabs(from: IndexSet(integer: pagesIndex), to: rows.pages.count, in: rows))
        let tiles = layout.tiles
        XCTAssertTrue(layout.shared.moveTabs(from: [1], to: 0, in: rows))
        XCTAssertEqual(layout.tiles, tiles)
        XCTAssertEqual(layout.tabs.first, .connectivity)
        XCTAssertFalse(layout.shared.moveTabs(from: [1], to: 0, in: rows))
        XCTAssertEqual(PageLayout(rawValue: layout.rawValue), layout)
    }

    func testDefaultTabsShowPagesWithoutOverflow() {
        let layout = PageLayout()
        XCTAssertEqual(layout.tabs, [.host, .connectivity, .ping, .scanner, .pages])
        XCTAssertEqual(layout.hiddenPages, [.device, .viewSource, .settings])
        XCTAssertEqual(layout.tiles, ScreenId.featurePages)
    }

    func testLayoutRestoresVisibilityAndIndependentTileOrder() {
        var layout = PageLayout()
        layout.setVisible(false, for: .device)
        layout.setVisible(true, for: .viewSource)
        layout.moveTabs(from: IndexSet(integer: 2), to: 0)
        let tabs = layout.tabs
        layout.moveTile(.viewSource, to: .host)

        let restored = PageLayout(rawValue: layout.rawValue)
        XCTAssertEqual(restored, layout)
        XCTAssertEqual(restored.tabs, tabs)
        XCTAssertEqual(restored.tiles.first, .viewSource)
        XCTAssertFalse(restored.isVisible(.device))
        XCTAssertTrue(restored.isVisible(.viewSource))
    }

    func testRestoringPartialLayoutIgnoresUnknownAndDuplicatePages() {
        let layout = PageLayout(rawValue: "ping,ping,-pages,-settings,unknown|viewSource,viewSource,unknown")
        XCTAssertEqual(Set(layout.order), Set(ScreenId.allPages))
        XCTAssertEqual(layout.order.count, ScreenId.allPages.count)
        XCTAssertEqual(layout.order.first, .ping)
        // A known page omitted from an explicit grid section is intentionally hidden.
        XCTAssertEqual(Set(layout.tiles), Set(ScreenId.featurePages.filter { $0 != .ping }))
        XCTAssertEqual(layout.tiles.count, ScreenId.featurePages.count - 1)
        XCTAssertEqual(layout.tiles.first, .viewSource)
        XCTAssertTrue(layout.isVisible(.pages))
    }

    func testPagesAndSettingsCannotBothBeHidden() {
        var layout = PageLayout()
        layout.setVisible(false, for: .pages)
        XCTAssertTrue(layout.isVisible(.pages))

        layout.setVisible(true, for: .settings)
        layout.setVisible(false, for: .pages)
        layout.setVisible(false, for: .settings)
        XCTAssertFalse(layout.isVisible(.pages))
        XCTAssertTrue(layout.isVisible(.settings))
        XCTAssertEqual(layout.navigationPage, .settings)
    }

    func testSidebarEditsKeepAReachableLauncher() {
        var layout = PageLayout()
        layout.setTabs([.ping, .viewSource])
        XCTAssertEqual(layout.tabs, [.ping, .viewSource, .pages])
        layout.setTabs([])
        XCTAssertEqual(layout.tabs, [.pages])
    }

    func testOverflowKeepsLauncherInFirstFourTabs() {
        var layout = PageLayout()
        layout.setVisible(true, for: .viewSource)
        XCTAssertEqual(layout.tabs.count, 6)
        XCTAssertTrue(layout.tabs(limit: 5).prefix(4).contains(.pages))

        layout.setVisible(true, for: .settings)
        layout.setVisible(false, for: .pages)
        XCTAssertEqual(layout.tabs.count, 6)
        XCTAssertTrue(layout.tabs(limit: 5).prefix(4).contains(.settings))
    }

    func testRegularCapacityPreservesSavedOrderWithoutOverflow() {
        var layout = PageLayout()
        layout.setVisible(true, for: .device)
        layout.setVisible(true, for: .viewSource)
        layout.setVisible(true, for: .settings)
        let saved = layout.rawValue
        XCTAssertEqual(layout.tabs(limit: 8), ScreenId.allPages)
        XCTAssertEqual(layout.overflowPages(limit: 8), [])
        XCTAssertEqual(layout.overflowPages(limit: 5), [.device, .viewSource, .scanner, .settings])
        XCTAssertTrue(layout.tabs(limit: 5).prefix(4).contains(.pages))
        XCTAssertEqual(layout.tabs(limit: 8), ScreenId.allPages)
        XCTAssertEqual(layout.rawValue, saved, "Capacity changes must not rewrite the saved order")
    }

    func testOverflowBeginsOnlyAfterCapacityIsExceeded() {
        var layout = PageLayout()
        XCTAssertTrue(layout.overflowPages(limit: 5).isEmpty)
        layout.setVisible(true, for: .viewSource)
        XCTAssertEqual(layout.overflowPages(limit: 5), [.viewSource, .scanner])
        XCTAssertTrue(layout.overflowPages(limit: 6).isEmpty)
        XCTAssertEqual(layout.tabs(limit: 6), layout.tabs)
    }
}

class WiFiPermissionTests: XCTestCase {
    func testExplanationMatchesAccessNeededForWiFiDetails() {
        XCTAssertEqual(explanation(for: .notDetermined), .request)
        XCTAssertEqual(explanation(for: .denied), .denied)
        XCTAssertEqual(explanation(for: .restricted), .restricted)
        XCTAssertNil(explanation(for: .authorizedWhenInUse))
        XCTAssertNil(explanation(for: .authorizedAlways))
        XCTAssertEqual(explanation(for: .authorizedWhenInUse, accuracy: .reducedAccuracy), .preciseLocation)
        XCTAssertEqual(explanation(for: .authorizedAlways, accuracy: .reducedAccuracy), .preciseLocation)
    }

    @MainActor func testInitializationAndRefreshNeverRequestPermission() {
        let manager = PermissionLocationManager()
        let model = ReachabilityModel(locationManager: manager)
        model.reload()
        XCTAssertEqual(manager.requestCount, 0)
        XCTAssertEqual(model.permissionExplanation, .request)
        XCTAssertTrue(manager.delegate === model)
    }

    @MainActor func testExplicitRequestAsksForWhenInUseAccess() {
        let manager = PermissionLocationManager()
        let model = ReachabilityModel(locationManager: manager)
        model.requestWiFiInformationAccess()
        XCTAssertEqual(manager.requestCount, 1)
    }

    @MainActor func testExplicitRequestDoesNotAskAgainAfterDecision() {
        let manager = PermissionLocationManager()
        let model = ReachabilityModel(locationManager: manager)
        for status: CLAuthorizationStatus in [.denied, .restricted, .authorizedWhenInUse, .authorizedAlways] {
            manager.status = status
            model.requestWiFiInformationAccess()
        }
        XCTAssertEqual(manager.requestCount, 0)
    }

    @MainActor func testRefreshReflectsSettingsChanges() {
        let manager = PermissionLocationManager()
        manager.status = .denied
        let model = ReachabilityModel(locationManager: manager)
        XCTAssertEqual(model.permissionExplanation, .denied)

        manager.status = .authorizedWhenInUse
        model.reload()
        XCTAssertNil(model.permissionExplanation)

        manager.accuracy = .reducedAccuracy
        model.reload()
        XCTAssertEqual(model.permissionExplanation, .preciseLocation)
        XCTAssertNil(model.ssid)
        XCTAssertNil(model.wifiInterfaceInfo)
        XCTAssertEqual(manager.requestCount, 0)
    }

    private func explanation(
        for authorization: CLAuthorizationStatus,
        accuracy: CLAccuracyAuthorization = .fullAccuracy
    ) -> WiFiPermissionExplanation? {
        WiFiPermissionExplanation(authorization: authorization, accuracy: accuracy)
    }
}

final class WiFiInformationTests: XCTestCase {
    private let network = WiFiNetworkInfo(interface: "en0", ssid: "Test Wi-Fi", bssid: "02:00:00:00:00:01")

    @MainActor func testFetchedNetworkUpdatesConnectivityAndInterfaceDetails() throws {
        let manager = PermissionLocationManager()
        manager.status = .authorizedWhenInUse
        let request = WiFiInformationRequestStub()
        let model = ReachabilityModel(
            locationManager: manager, currentConnection: { .wifi }, fetchWiFiInformation: request.fetch
        )
        XCTAssertNil(model.ssid)

        try XCTUnwrap(request.completions.last)(network)

        XCTAssertEqual(model.ssid, network.ssid)
        XCTAssertEqual(model.wifiInterface, "en0")
        XCTAssertEqual(model.wifiInterfaceInfo?["SSID"] as? String, network.ssid)
        XCTAssertEqual(model.wifiInterfaceInfo?["BSSID"] as? String, network.bssid)
        XCTAssertEqual(manager.requestCount, 0)

        model.reload()
        try XCTUnwrap(request.completions.last)(nil)
        XCTAssertNil(model.ssid)
        XCTAssertNil(model.wifiInterface)
        XCTAssertNil(model.wifiInterfaceInfo)
    }

    @MainActor func testOlderFetchCannotOverwriteNewerNetwork() throws {
        let manager = PermissionLocationManager()
        manager.status = .authorizedWhenInUse
        let request = WiFiInformationRequestStub()
        let model = ReachabilityModel(
            locationManager: manager, currentConnection: { .wifi }, fetchWiFiInformation: request.fetch
        )
        let previous = try XCTUnwrap(request.completions.last)
        model.reload()
        try XCTUnwrap(request.completions.last)(network)

        previous(WiFiNetworkInfo(interface: "en0", ssid: "Old Wi-Fi", bssid: "02:00:00:00:00:02"))

        XCTAssertEqual(model.ssid, network.ssid)
        XCTAssertEqual(model.wifiInterfaceInfo?["BSSID"] as? String, network.bssid)
    }

    @MainActor func testPendingFetchCannotPublishAfterAccessOrConnectionChanges() throws {
        let manager = PermissionLocationManager()
        manager.status = .authorizedWhenInUse
        var onWiFi = true
        let request = WiFiInformationRequestStub()
        let model = ReachabilityModel(
            locationManager: manager,
            currentConnection: { onWiFi ? .wifi : .cellular },
            fetchWiFiInformation: request.fetch
        )
        let completion = try XCTUnwrap(request.completions.last)

        manager.status = .denied
        completion(network)
        XCTAssertNil(model.ssid)

        manager.status = .authorizedWhenInUse
        manager.accuracy = .reducedAccuracy
        completion(network)
        XCTAssertNil(model.ssid)

        manager.accuracy = .fullAccuracy
        onWiFi = false
        completion(network)
        XCTAssertNil(model.ssid)

        model.reload()
        XCTAssertEqual(model.connection, .cellular)
        XCTAssertNil(model.wifiInterfaceInfo)
    }

    @MainActor func testFetchRequiresWiFiAndPreciseLocationPermission() {
        let manager = PermissionLocationManager()
        let request = WiFiInformationRequestStub()
        let model = ReachabilityModel(
            locationManager: manager, currentConnection: { .wifi }, fetchWiFiInformation: request.fetch
        )
        for status: CLAuthorizationStatus in [.notDetermined, .denied, .restricted] {
            manager.status = status
            model.reload()
        }
        manager.status = .authorizedWhenInUse
        manager.accuracy = .reducedAccuracy
        model.reload()
        XCTAssertTrue(request.completions.isEmpty)

        manager.accuracy = .fullAccuracy
        let cellularModel = ReachabilityModel(
            locationManager: manager, currentConnection: { .cellular }, fetchWiFiInformation: request.fetch
        )
        cellularModel.reload()
        XCTAssertTrue(request.completions.isEmpty)
        XCTAssertEqual(manager.requestCount, 0)
    }
}

@MainActor
private class WiFiInformationRequestStub {
    var completions: [WiFi.InformationCompletion] = []

    func fetch(completion: @escaping WiFi.InformationCompletion) {
        completions.append(completion)
    }
}

private class PermissionLocationManager: CLLocationManager {
    var status: CLAuthorizationStatus = .notDetermined
    var accuracy: CLAccuracyAuthorization = .fullAccuracy
    var requestCount = 0

    override var authorizationStatus: CLAuthorizationStatus { status }
    override var accuracyAuthorization: CLAccuracyAuthorization { accuracy }

    override func requestWhenInUseAuthorization() {
        requestCount += 1
    }
}

final class SourcePanelSnapTests: XCTestCase {
    private func calculator(height: CGFloat = 800) -> SnapPointCalculator<NetUtilsSnapState> {
        SnapPointCalculator(snaps: [
            .init(state: .full, point: .fraction(1)),
            .init(state: .large, point: .fraction(0.75)),
            .init(state: .medium, point: .fraction(0.5)),
            .init(state: .tiny, point: .height(88)),
        ], height: height)
    }

    func testSmallDragsReturnToCurrentPosition() {
        let calculator = calculator()
        let current = calculator(state: .medium)
        XCTAssertEqual(calculator(current: current, translation: -20, predictedTranslation: -20).state, .medium)
        XCTAssertEqual(calculator(current: current, translation: 20, predictedTranslation: 20).state, .medium)
    }

    func testFlickMomentumCanAdvanceToNextPosition() {
        let calculator = calculator()
        let current = calculator(state: .medium)
        XCTAssertEqual(calculator(current: current, translation: -60, predictedTranslation: -260).state, .large)
        XCTAssertEqual(calculator(current: current, translation: 100, predictedTranslation: 300).state, .tiny)
    }

    func testDraggingPastBoundsSettlesAtEndPositions() {
        let calculator = calculator()
        let current = calculator(state: .large)
        XCTAssertEqual(calculator(current: current, translation: -2000, predictedTranslation: -3000).state, .full)
        XCTAssertEqual(calculator(current: current, translation: 2000, predictedTranslation: 3000).state, .tiny)
    }

    func testResizingPreservesSelectedPositionAndCompactControlsHeight() {
        for height: CGFloat in [400, 800, 1000] {
            let calculator = calculator(height: height)
            XCTAssertEqual(calculator(state: .medium).contentHeight, height * 0.5)
            XCTAssertEqual(calculator(state: .tiny).contentHeight, 88)
            XCTAssertEqual(calculator(state: .full).contentHeight, height)
        }
    }
}
