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
}

@MainActor
private final class HostToolLookupSpy: LocalDnsModel {
    var queryCount = 0

    override func query(url: URL? = nil) async throws -> Data {
        queryCount += 1
        latestQueriedUrl = url
        latestQueryDate = .now
        return try configure(addresses: ["127.0.0.1"])
    }
}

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
    private func waitForPrices(in store: StoreKitModel, currency: String) async {
        let updated = expectation(description: "StoreKit delivered prices in \(currency)")
        let observer = store.$products
            .first { products in
                Set(products.keys) == PurchaseGroup.allProductIDs &&
                    products.values.allSatisfy { $0.priceFormatStyle.currencyCode == currency }
            }
            .sink { _ in updated.fulfill() }
        defer { observer.cancel() }
        await fulfillment(of: [updated], timeout: 10)
    }

    @MainActor
    func testStorefrontChangesRefreshDisplayedPrices() async throws {
        let store = StoreKitModel()
        session.storefront = "USA"
        store.start()
        await waitForPrices(in: store, currency: "USD")

        let id = "whois.yearly.auto"
        for (storefront, currency) in [("GBR", "GBP"), ("USA", "USD")] {
            session.storefront = storefront
            await waitForPrices(in: store, currency: currency)
            let available = try await Product.products(for: [id])
            let expected = try XCTUnwrap(available.first)
            let displayed = try XCTUnwrap(store.products[id])
            XCTAssertEqual(displayed.displayPrice, expected.displayPrice)
            XCTAssertTrue(displayed.purchaseTitle.contains(expected.displayPrice))
        }
    }

    @MainActor
    func testRestoreReportsMissingSelectedFeedDespiteUnrelatedPurchase() async throws {
        let store = StoreKitModel.shared
        await store.loadProducts()
        let product = try XCTUnwrap(store.products["googlewebrisk.onetime"])
        _ = try await store.purchase(product)

        let whois = DataFeedSubscriptionTableViewController(subscriber: WhoisXml.current)
        let whoisMessage = try await whois.restorePurchases()
        XCTAssertEqual(whoisMessage, "No active purchases were found for this data feed.")
        XCTAssertFalse(store.owns(.whois))

        let webRisk = DataFeedSubscriptionTableViewController(subscriber: GoogleWebRisk.current)
        let webRiskMessage = try await webRisk.restorePurchases()
        XCTAssertNil(webRiskMessage)
        XCTAssertTrue(store.owns(.webRisk))

        let allFeeds = DataFeedsTableViewController(style: .grouped)
        let allFeedsMessage = try await allFeeds.restorePurchases()
        XCTAssertNil(allFeedsMessage)
    }

    @MainActor
    func testRestoreReportsNoPurchasesForSelectedFeedAndAllFeeds() async throws {
        let feed = DataFeedSubscriptionTableViewController(subscriber: WhoisXml.current)
        let feedMessage = try await feed.restorePurchases()
        XCTAssertEqual(feedMessage, "No active purchases were found for this data feed.")

        let allFeeds = DataFeedsTableViewController(style: .grouped)
        let allFeedsMessage = try await allFeeds.restorePurchases()
        XCTAssertEqual(allFeedsMessage, "No active purchases were found.")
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
