import CloudKit
import Combine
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
    private func makeStore(storage: (any CreditLedgerStorage)? = nil, defaults: UserDefaults? = nil) throws -> StoreKitModel {
        let session = try XCTUnwrap(session)
        let defaults = try XCTUnwrap(defaults ?? UserDefaults(suiteName: UUID().uuidString))
        // Create Xcode transactions through StoreKitTest while retaining the
        // model's purchase processing and account-token options.
        return StoreKitModel(wallet: CreditWallet(storage: storage ?? MemoryCreditLedgerStorage()), defaults: defaults,
                             purchaseProduct: { product, options in
                                 let transaction = try await session.buyProduct(identifier: product.id, options: options)
                                 XCTAssertEqual(transaction.environment, .xcode)
                                 // Publish the test transaction to StoreKit 2's history
                                 // before the model reads entitlements after purchase.
                                 try await AppStore.sync()
                                 return .success(.verified(transaction))
                             })
    }

    @MainActor
    func testPurchaseHistoryStaysUnknownUntilConsumablePacksHaveBeenChecked() async throws {
        let first = try makeStore()
        await first.refreshEntitlements()
        XCTAssertEqual(first.hasPurchaseHistory, false)
        _ = try await session.buyProduct(identifier: "credits.tier1")
        try await AppStore.sync()

        let reopened = try makeStore()
        XCTAssertNil(reopened.hasPurchaseHistory)
        let scanning = expectation(description: "Consumable history is checked after current entitlements")
        let observation = reopened.$hasCheckedEntitlements.first(where: { $0 }).sink { _ in
            XCTAssertFalse(reopened.owns(.credits))
            XCTAssertNil(reopened.hasPurchaseHistory)
            scanning.fulfill()
        }
        let loading = reopened.wallet.$isRefreshing.first(where: { $0 }).sink { _ in
            XCTAssertEqual(reopened.hasPurchaseHistory, true, "History should be available before the iCloud balance")
        }
        defer {
            observation.cancel()
            loading.cancel()
        }
        let refresh = Task { await reopened.refreshEntitlements() }
        await fulfillment(of: [scanning], timeout: 5)
        await reopened.waitForPurchaseHistory()
        XCTAssertEqual(reopened.hasPurchaseHistory, true)
        await refresh.value
        XCTAssertEqual(reopened.creditBalance, 500)
    }

    @MainActor
    func testPendingPackSurvivesRelaunchOnlyForTheSameWalletAndProduct() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = MemoryCreditLedgerStorage()
        let store = StoreKitModel(wallet: CreditWallet(storage: storage), defaults: defaults,
                                  purchaseProduct: { _, _ in .pending })
        await store.loadProducts()
        let pack = try XCTUnwrap(store.products["credits.tier1"])
        let other = try XCTUnwrap(store.products["credits.tier2"])
        let outcome = try await store.purchase(pack)
        XCTAssertEqual(outcome, .pending)

        let offline = try makeStore(storage: UnavailableCreditStorage(), defaults: defaults)
        await offline.refreshEntitlements()
        XCTAssertNil(offline.wallet.accountToken)
        XCTAssertEqual(offline.hasPurchaseHistory, false)
        XCTAssertTrue(offline.hasPendingPurchase, "Keep automatic offers paused until the wallet is known")
        XCTAssertFalse(offline.isPurchasePending(pack.id), "Product status requires a matching wallet")

        let reopened = try makeStore(storage: storage, defaults: defaults)
        await reopened.refreshEntitlements()
        XCTAssertTrue(reopened.hasPendingPurchase)
        XCTAssertFalse(reopened.canPurchase(pack))
        XCTAssertTrue(reopened.canPurchase(other))
        let retry = try await reopened.purchase(pack)
        XCTAssertEqual(retry, .pending)
        XCTAssertTrue(session.allTransactions().isEmpty)
        XCTAssertFalse(reopened.isPurchasePending(pack.id, at: Date.now.addingTimeInterval(24 * 60 * 60)))

        let switched = try makeStore(defaults: defaults)
        await switched.refreshEntitlements()
        XCTAssertFalse(switched.hasPendingPurchase)
        XCTAssertTrue(switched.canPurchase(pack))
    }

    @MainActor
    func testHistoryAloneCannotApproveAPendingPack() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let storage = MemoryCreditLedgerStorage()
        let session = try XCTUnwrap(session)
        // Simulate a signed entry appearing in history before approval is delivered.
        // Deliberately leave the update listener stopped for this part of the test.
        let store = StoreKitModel(wallet: CreditWallet(storage: storage), defaults: defaults,
                                  purchaseProduct: { product, options in
                                      let history = try await session.buyProduct(identifier: product.id, options: options)
                                      await history.finish()
                                      try await AppStore.sync()
                                      return .pending
                                  })
        await store.loadProducts()
        let pack = try XCTUnwrap(store.products["credits.tier1"])
        let outcome = try await store.purchase(pack)
        XCTAssertEqual(outcome, .pending)
        let reopened = try makeStore(storage: storage, defaults: defaults)
        await reopened.refreshEntitlements()
        XCTAssertEqual(reopened.creditBalance, 0)
        XCTAssertTrue(reopened.hasPendingPurchase)
        XCTAssertFalse(reopened.canPurchase(pack))
        let retry = try await reopened.purchase(pack)
        XCTAssertEqual(retry, .pending)
        XCTAssertEqual(session.allTransactions().count, 1)
        let history = await Transaction.all.first { $0.unsafePayloadValue.productID == pack.id }
        XCTAssertNotNil(try XCTUnwrap(history).payloadValue)

        // Losing device preferences must not turn history into a grant.
        let reset = try makeStore(storage: storage)
        await reset.refreshEntitlements()
        XCTAssertEqual(reset.creditBalance, 0)
    }

    @MainActor
    func testHistoryCannotGrantAfterPendingRequestExpires() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let storage = MemoryCreditLedgerStorage()
        let token = await storage.accountToken()
        let id = "credits.tier1"
        defaults.set([token.uuidString + "." + id: Date.now.addingTimeInterval(-86401)],
                     forKey: "credits.pendingRequests")
        // A tokenless history entry also cannot use the cold wallet's missing
        // account token to bypass the delivery requirement.
        let receipt = try await session.buyProduct(identifier: id)
        await receipt.finish()
        try await AppStore.sync()
        let restored = try makeStore(storage: storage, defaults: defaults)
        await restored.refreshEntitlements()
        XCTAssertFalse(restored.hasPendingPurchase)
        await restored.refreshEntitlements()
        XCTAssertEqual(restored.creditBalance, 0)
    }

    @MainActor
    func testApprovedPackRecoversWithoutObserverOnce() async throws {
        try await checkApprovalOnRelaunch(productID: "credits.tier1", credits: 500, subscription: false)
    }

    @MainActor
    func testApprovedSubscriptionIsActiveOnFirstRefresh() async throws {
        try await checkApprovalOnRelaunch(productID: "credits.monthly", credits: 11000, subscription: true)
    }

    @MainActor
    private func checkApprovalOnRelaunch(productID: String, credits: Int, subscription: Bool) async throws {
        let storage = MemoryCreditLedgerStorage()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let original = StoreKitModel(wallet: CreditWallet(storage: storage), defaults: defaults,
                                     purchaseProduct: { _, _ in .pending })
        await original.loadProducts()
        let product = try XCTUnwrap(original.products[productID])
        let outcome = try await original.purchase(product)
        XCTAssertEqual(outcome, .pending)
        XCTAssertTrue(original.isPurchasePending(productID))
        XCTAssertFalse(original.owns(.credits))
        XCTAssertEqual(original.creditBalance, 0)
        // Use StoreKitTest directly to put the approved purchase in the queue.
        // Neither store has an update listener to finish it before the cold refresh.
        let token = await storage.accountToken()
        let approval = try await session.buyProduct(identifier: productID, options: [.appAccountToken(token)])
        XCTAssertEqual(approval.environment, .xcode)
        try await AppStore.sync()
        let reopened = try makeStore(storage: storage, defaults: defaults)
        await reopened.refreshEntitlements()
        XCTAssertEqual(reopened.creditBalance, credits)
        XCTAssertFalse(reopened.hasPendingPurchase)
        XCTAssertEqual(reopened.owns(.credits), subscription)
        XCTAssertEqual(reopened.purchasedIdentifiers.contains(productID), subscription)
        await reopened.refreshEntitlements()
        XCTAssertEqual(reopened.creditBalance, credits)
    }

    @MainActor
    func testExpiredRequestDoesNotSuppressOffersWhileWalletIsUnavailable() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let request = UUID().uuidString + ".credits.tier1"
        defaults.set([request: Date.now.addingTimeInterval(-86401)], forKey: "credits.pendingRequests")
        let store = try makeStore(storage: UnavailableCreditStorage(), defaults: defaults)
        XCTAssertNil(store.wallet.accountToken)
        XCTAssertFalse(store.hasPendingPurchase)
    }

    @MainActor
    func testOnboardingPlansFlagPacksAgainstTheDisplayedEstimate() async throws {
        let store = try makeStore()
        let previous = StoreKitModel.shared
        StoreKitModel.shared = store
        defer { StoreKitModel.shared = previous }
        await store.loadProducts()
        await store.refreshEntitlements()
        let controller = DataFeedSubscriptionTableViewController(lookupCost: 4160)
        controller.loadViewIfNeeded()
        let table = try XCTUnwrap(controller.tableView)
        let first = controller.tableView(table, cellForRowAt: IndexPath(row: 0, section: 1))
        let second = controller.tableView(table, cellForRowAt: IndexPath(row: 1, section: 1))
        XCTAssertEqual(first.accessibilityIdentifier, "credits.tier1")
        XCTAssertTrue(first.detailTextLabel?.text?.contains("Not enough for this lookup") == true)
        XCTAssertEqual(second.accessibilityIdentifier, "credits.tier2")
        XCTAssertTrue(second.detailTextLabel?.text?.contains("Covers this lookup") == true)
    }

    @MainActor
    func testOnboardingPurchaseFundsASingleCheckAndPreservesBasicTools() async throws {
        let store = try makeStore()
        let previous = StoreKitModel.shared
        StoreKitModel.shared = store
        defer { StoreKitModel.shared = previous }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let model = HostViewModel(defaults: defaults)
        model.applyToolPreset(freeOnly: true)
        let disabled = model.disabledTools
        let host = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
        XCTAssertFalse(model.hasPaidTools())
        await store.loadProducts()
        let product = try XCTUnwrap(store.products["credits.tier1"])
        let purchased = expectation(description: "Purchase confirmation follows the grant")
        let controller = DataFeedSubscriptionTableViewController(onPurchase: {
            XCTAssertEqual(store.creditBalance, 500)
            purchased.fulfill()
        })
        controller.buy(product)
        await fulfillment(of: [purchased], timeout: 15)
        XCTAssertFalse(model.hasPaidTools())
        XCTAssertEqual(model.disabledTools, disabled)
        XCTAssertEqual(model.estimatedCreditCost(for: host), 0)
        XCTAssertTrue(WhoisXMLLookupSectionModel(api: .sslCertificates).canQuery(url: host))
        XCTAssertFalse(model.hasStartedLookup)
    }

    @MainActor
    func testCancelledOnboardingPurchaseKeepsFreeTools() async throws {
        let attempted = expectation(description: "Local purchase is cancelled")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = StoreKitModel(wallet: CreditWallet(storage: MemoryCreditLedgerStorage()), defaults: defaults,
                                  purchaseProduct: { _, _ in
                                      attempted.fulfill()
                                      return .userCancelled
                                  })
        let previous = StoreKitModel.shared
        StoreKitModel.shared = store
        defer { StoreKitModel.shared = previous }
        let model = HostViewModel(defaults: defaults)
        model.applyToolPreset(freeOnly: true)
        await store.loadProducts()
        let product = try XCTUnwrap(store.products["credits.tier1"])
        let controller = DataFeedSubscriptionTableViewController(onPurchase: {
            XCTFail("A cancelled purchase must not report a grant")
        })
        controller.buy(product)
        await fulfillment(of: [attempted], timeout: 15)
        XCTAssertFalse(store.isProcessing)
        XCTAssertFalse(model.hasPaidTools())
        XCTAssertFalse(model.hasStartedLookup)
    }

    @MainActor
    func testWebRiskUnlockSurvivesCloudKitFailureAndConvertsOnceAfterRecovery() async throws {
        let id = CKRecord.ID(recordName: "wallet")
        let failure = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [id: CKError(.invalidArguments)]])
        let storage = UnavailableCreditStorage(error: failure)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = try makeStore(storage: storage, defaults: defaults)
        let previous = StoreKitModel.shared
        StoreKitModel.shared = store
        defer { StoreKitModel.shared = previous }
        _ = try await session.buyProduct(identifier: "googlewebrisk.onetime")

        do {
            try await store.restore()
            XCTFail("Restore must report the storage failure while retaining the verified unlock")
        } catch {
            XCTAssertEqual(error.localizedDescription, CreditError.message(for: failure))
        }
        XCTAssertEqual(store.creditError, CreditError.message(for: failure))
        XCTAssertEqual(store.wallet.message, store.creditError)
        XCTAssertNil(store.creditBalance)
        XCTAssertTrue(store.owns(.webRisk))
        XCTAssertTrue(store.hasLegacyAccessAwaitingConversion(.webRisk))
        XCTAssertTrue(GoogleWebRiskSectionModel().canQuery)
        XCTAssertEqual(GoogleWebRiskSectionModel().creditCost, 0)
        XCTAssertTrue(store.convertedLegacyProducts.isEmpty)

        await storage.setAvailable()
        for _ in 0 ..< 2 {
            try await store.restore()
            XCTAssertEqual(store.creditBalance, 10000)
            XCTAssertNil(store.creditError)
            XCTAssertEqual(store.convertedLegacyProducts, ["googlewebrisk.onetime"])
            XCTAssertFalse(store.hasLegacyAccessAwaitingConversion(.webRisk))
        }
        let relaunched = try makeStore(storage: storage, defaults: defaults)
        try await relaunched.restore()
        XCTAssertEqual(relaunched.creditBalance, 10000)
    }

    @MainActor
    func testRestoreReportsWalletFailureEvenWithoutStoreKitHistory() async throws {
        let failure = CKError(.networkFailure)
        let store = try makeStore(storage: UnavailableCreditStorage(error: failure))
        do {
            try await store.restore()
            XCTFail("An unavailable wallet must not be reported as a successful empty restore")
        } catch {
            XCTAssertEqual(error.localizedDescription, CreditError.message(for: failure))
        }
        XCTAssertEqual(store.hasPurchaseHistory, false)
        XCTAssertEqual(store.creditError, store.wallet.message)
        XCTAssertNil(store.creditBalance)
    }

    @MainActor
    func testSubscriptionDurationChangesGrantNewPlanOnlyAtRenewal() async throws {
        for current in CreditCatalog.subscriptions {
            for next in CreditCatalog.subscriptions where next.id != current.id {
                session.clearTransactions()
                let store = try makeStore()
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
        let first = try makeStore()
        await first.loadProducts()
        _ = try await first.purchase(XCTUnwrap(first.products["credits.tier1"]))
        let second = try makeStore()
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
        let first = try makeStore()
        await first.loadProducts()
        _ = try await first.purchase(XCTUnwrap(first.products["credits.tier1"]))
        let other = try makeStore()

        try await other.restore()

        XCTAssertEqual(other.creditBalance, 0)
        XCTAssertNil(other.creditError)
        XCTAssertNil(other.wallet.message)
        XCTAssertEqual(first.creditBalance, 500)
    }

    @MainActor
    func testForeignUnfinishedPurchaseRemainsRecoverableByOriginalWallet() async throws {
        let storage = FailingGrantCreditStorage()
        let original = try makeStore(storage: storage)
        await original.loadProducts()
        do {
            _ = try await original.purchase(XCTUnwrap(original.products["credits.tier1"]))
            XCTFail("The failed grant must leave the purchase unfinished")
        } catch { XCTAssertEqual(error as? CreditError, .unavailable) }
        let pending = await Transaction.unfinished.first { _ in true }
        let transaction = try XCTUnwrap(pending).payloadValue
        let other = try makeStore()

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
