import CloudKit
import Combine
import StoreKit
import StoreKitTest
import XCTest
@testable import ec3730

class StoreKitCreditTestCase: XCTestCase {
    var session: SKTestSession!
    let service = UUID().uuidString
    lazy var device = PendingPurchaseStore(service: service)

    override func setUpWithError() throws {
        let bundle = Bundle(for: Self.self)
        let catalogURL = try XCTUnwrap(bundle.url(forResource: "Store", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: catalogURL)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.timeRate = .realTime
    }

    override func tearDown() async throws {
        session.clearTransactions()
        session.resetToDefaultState()
        try await device.save([:])
    }

    @MainActor
    func makeStore(storage: (any CreditLedgerStorage)? = nil, defaults: UserDefaults? = nil,
                   pendingStore: PendingPurchaseStore? = nil) throws -> StoreKitModel {
        let session = try XCTUnwrap(session)
        let defaults = try XCTUnwrap(defaults ?? UserDefaults(suiteName: UUID().uuidString))
        // Create Xcode transactions through StoreKitTest while retaining the
        // model's purchase processing and account-token options.
        return StoreKitModel(wallet: CreditWallet(storage: storage ?? MemoryCreditLedgerStorage()),
                             defaults: defaults, pendingStore: pendingStore ?? device,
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
    func waitForFinish(_ transaction: Transaction) async throws {
        // StoreKitTest can return a stale queue snapshot just after finish().
        let deadline = ContinuousClock.now + .seconds(3)
        while await Transaction.unfinished.first(where: { $0.unsafePayloadValue.id == transaction.id }) != nil {
            guard ContinuousClock.now < deadline else {
                XCTFail("StoreKit still reports the transaction as unfinished")
                return
            }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    @MainActor
    func requestPurchase(_ id: String, ledger: MemoryCreditLedgerStorage,
                         pollDelay: StoreKitModel.PollDelay? = nil) async throws -> StoreKitModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults,
                                  pendingStore: device, pollDelay: pollDelay)
        await store.loadProducts()
        await store.refreshEntitlements()
        session.askToBuyEnabled = true
        let product = try XCTUnwrap(store.products[id])
        let outcome = try await store.purchase(product)
        XCTAssertEqual(outcome, .pending)
        XCTAssertTrue(store.isPurchasePending(id))
        XCTAssertFalse(store.canPurchase(product))
        XCTAssertEqual(store.creditBalance, 0)
        XCTAssertEqual(session.allTransactions().filter(\.pendingAskToBuyConfirmation).count, 1)
        return store
    }
}

final class StoreKitCreditRegressionTests: StoreKitCreditTestCase {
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
        let observation = reopened.$purchaseState.first(where: { $0.hasHistory != nil }).sink { _ in
            XCTAssertFalse(reopened.owns(.credits))
            XCTAssertNil(reopened.hasPurchaseHistory)
            scanning.fulfill()
        }
        let loading = reopened.wallet.$isRefreshing.first(where: { $0 }).sink { _ in
            XCTAssertEqual(reopened.historyForOffers, true, "History should be available before the iCloud balance")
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
        let store = StoreKitModel(wallet: CreditWallet(storage: storage), defaults: defaults, pendingStore: device,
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
        let store = StoreKitModel(wallet: CreditWallet(storage: storage), defaults: defaults, pendingStore: device,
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
        XCTAssertTrue(reset.isPurchasePending(pack.id))
        XCTAssertFalse(reset.canPurchase(pack))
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
        let stored = try await device.load()
        XCTAssertTrue(stored.isEmpty)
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
        let original = StoreKitModel(wallet: CreditWallet(storage: storage), defaults: defaults, pendingStore: device,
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
        XCTAssertFalse(reopened.hasLegacyAccessAwaitingConversion(.credits), "Credit subscriptions must not bypass charges for Treg tools")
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
        let ledger = MemoryCreditLedgerStorage()
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults, pendingStore: device,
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
        _ = await store.$isProcessing.values.first { !$0 }
        XCTAssertFalse(store.isProcessing)
        let requests = await ledger.purchaseRequests(.read)
        XCTAssertTrue(requests.isEmpty)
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
        try await waitForFinish(transaction)
    }
}

private actor FailingGrantCreditStorage: CreditLedgerStorage {
    private let storage = MemoryCreditLedgerStorage()
    private var grantsAllowed = false

    func allowGrants() {
        grantsAllowed = true
    }

    func purchaseRequests(_ update: PurchaseRequestUpdate) async -> WalletPurchaseRequests {
        await storage.purchaseRequests(update)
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

// MARK: - Ask to Buy delivery

extension StoreKitCreditRegressionTests {
    @MainActor
    func testPackFinishedOnAnotherDeviceClearsRequestAndRestoresHistory() async throws {
        try await checkFinishedElsewhere("credits.tier1", amount: 500, subscription: false)
    }

    @MainActor
    func testSubscriptionFinishedOnAnotherDeviceIsOwnedOnFirstRefresh() async throws {
        try await checkFinishedElsewhere("credits.monthly", amount: 11000, subscription: true)
    }

    @MainActor
    func testDeclinedSubscriptionDoesNotFundEitherDeviceAfterRequestExpires() async throws {
        let id = "credits.monthly"
        let ledger = MemoryCreditLedgerStorage()
        let account = await ledger.accountToken()
        _ = try await requestPurchase(id, ledger: ledger)
        let request = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
        try session.declineAskToBuyTransaction(identifier: request.identifier)
        try await AppStore.sync()
        await ledger.expirePurchaseRequests()
        try await device.save([account.uuidString + "." + id: Date.now.addingTimeInterval(-86401)])

        for storage in [device, PendingPurchaseStore(service: UUID().uuidString)] {
            let store = try makeStore(storage: ledger, pendingStore: storage)
            await store.refreshEntitlements()
            XCTAssertFalse(store.hasPendingPurchase)
            XCTAssertFalse(store.owns(.credits))
            XCTAssertEqual(store.creditBalance, 0)
        }
    }

    @MainActor
    private func checkFinishedElsewhere(_ id: String, amount: Int, subscription: Bool) async throws {
        let ledger = MemoryCreditLedgerStorage()
        // The second device has the same wallet but no local record of this request.
        let other = try makeStore(storage: ledger, pendingStore: PendingPurchaseStore(service: UUID().uuidString))
        await other.refreshEntitlements()
        let original = try await requestPurchase(id, ledger: ledger)
        let request = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
        let product = try XCTUnwrap(original.products[id])
        // A stale screen can still show an enabled Buy button. The checkout
        // must check the wallet before opening StoreKit on the second device.
        XCTAssertTrue(other.canPurchase(product))
        let retry = try await other.purchase(product)
        XCTAssertEqual(retry, .pending)
        await other.refreshEntitlements()
        XCTAssertFalse(other.canPurchase(product))
        XCTAssertTrue(other.isPurchasePending(id))
        XCTAssertEqual(session.allTransactions().filter(\.pendingAskToBuyConfirmation).count, 1)
        XCTAssertFalse(other.owns(.credits))
        XCTAssertEqual(other.creditBalance, 0)
        if subscription { XCTAssertEqual(other.hasPurchaseHistory, false) }

        try session.approveAskToBuyTransaction(identifier: request.identifier)
        try await AppStore.sync()
        let queued = await Transaction.unfinished.first { $0.unsafePayloadValue.productID == id }
        let approval = try XCTUnwrap(queued).payloadValue
        XCTAssertEqual(approval.environment, .xcode)

        await other.refreshEntitlements()
        XCTAssertEqual(other.creditBalance, amount)
        XCTAssertFalse(other.hasPendingPurchase)
        XCTAssertEqual(other.owns(.credits), subscription)
        try await waitForFinish(approval)
        XCTAssertTrue(original.hasPendingPurchase)

        let returning = try makeStore(storage: ledger)
        await returning.refreshEntitlements()
        XCTAssertEqual(returning.creditBalance, amount)
        XCTAssertFalse(returning.hasPendingPurchase)
        XCTAssertEqual(returning.hasPurchaseHistory, true)
        XCTAssertEqual(returning.owns(.credits), subscription)
        XCTAssertEqual(returning.purchasedIdentifiers.contains(id), subscription)
        let markers = try await device.load()
        XCTAssertTrue(markers.isEmpty)

        try await returning.restore()
        XCTAssertEqual(returning.creditBalance, amount)
        XCTAssertFalse(returning.hasPendingPurchase)
        XCTAssertEqual(returning.hasPurchaseHistory, true)
        XCTAssertEqual(returning.owns(.credits), subscription)
    }

    @MainActor
    func testMissedUpdateAfterAnotherDeviceFinishesWhileForegrounded() async throws {
        try await checkMissedUpdate(released: true)
    }

    @MainActor
    func testMissedUpdateAfterOlderDeviceFinishesWithoutReleasingRequest() async throws {
        try await checkMissedUpdate(released: false)
    }

    @MainActor
    private func checkMissedUpdate(released: Bool) async throws {
        let ledger = MemoryCreditLedgerStorage()
        let id = "credits.tier1"
        // Let the other device finish first even if StoreKitTest takes longer
        // than the first poll interval. The real timer has its own coverage.
        let ticks = AsyncStream<Void>.makeStream()
        defer { ticks.continuation.finish() }
        let original = try await requestPurchase(id, ledger: ledger, pollDelay: { _ in
            for await _ in ticks.stream {
                return
            }
            throw CancellationError()
        })
        let updates = AsyncStream<VerificationResult<Transaction>>.makeStream()
        defer { updates.continuation.finish() }
        original.start(observing: updates.stream)
        await original.refreshEntitlements()
        let request = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
        try session.approveAskToBuyTransaction(identifier: request.identifier)
        try await AppStore.sync()
        let queued = await Transaction.unfinished.first { $0.unsafePayloadValue.productID == id }
        let approval = try XCTUnwrap(queued).payloadValue
        if released {
            let other = try makeStore(storage: ledger, pendingStore: PendingPurchaseStore(service: UUID().uuidString))
            await other.refreshEntitlements()
            XCTAssertEqual(other.creditBalance, 500)
        } else {
            // Older builds only record the receipt and finish the transaction.
            _ = try await ledger.apply(.grant(id: "purchase:\(approval.id)", amount: 500, revoked: false, date: approval.purchaseDate))
            await approval.finish()
        }
        try await waitForFinish(approval)
        XCTAssertTrue(original.hasPendingPurchase)
        XCTAssertEqual(original.creditBalance, 0)
        // Trigger one poll without a Restore, manual refresh, or transaction update.
        ticks.continuation.yield(())
        let deadline = ContinuousClock.now + .seconds(8)
        while original.hasPendingPurchase, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(original.hasPendingPurchase)
        XCTAssertEqual(original.creditBalance, 500)
        let product = try XCTUnwrap(original.products[id])
        XCTAssertTrue(original.canPurchase(product))
        let remaining = await ledger.purchaseRequests(.read)
        XCTAssertTrue(remaining.isEmpty)
    }

    @MainActor
    func testRefundAfterApprovalClearsRequestWithoutFundingWallet() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let id = "credits.tier1"
        let original = try await requestPurchase(id, ledger: ledger)
        let product = try XCTUnwrap(original.products[id])
        let request = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
        try session.approveAskToBuyTransaction(identifier: request.identifier)
        try await AppStore.sync()
        let approved = try XCTUnwrap(session.allTransactions().first { !$0.pendingAskToBuyConfirmation })
        try session.refundTransaction(identifier: approved.identifier)
        try await AppStore.sync()

        let returning = try makeStore(storage: ledger)
        await returning.refreshEntitlements()
        XCTAssertEqual(returning.creditBalance, 0)
        XCTAssertFalse(returning.hasPendingPurchase)
        XCTAssertTrue(returning.canPurchase(product))
        let local = try await device.load()
        let shared = await ledger.purchaseRequests(.read)
        XCTAssertTrue(local.isEmpty)
        XCTAssertTrue(shared.isEmpty)
        try await returning.restore()
        XCTAssertFalse(returning.hasPendingPurchase)
        XCTAssertEqual(returning.creditBalance, 0)
    }

    @MainActor
    func testResubscriptionRecoversUnfinishedMonthlyPeriod() async throws {
        try await checkResubscription(next: "credits.monthly", expected: 22000)
    }

    @MainActor
    func testWeeklyResubscriptionRecoversUnfinishedMonthlyPeriod() async throws {
        try await checkResubscription(next: "credits.weekly", expected: 11800)
    }

    @MainActor
    private func checkResubscription(next: String, expected: Int) async throws {
        let ledger = MemoryCreditLedgerStorage()
        let account = await ledger.accountToken()
        let first = try await session.buyProduct(identifier: "credits.monthly", options: [.appAccountToken(account)])
        try await AppStore.sync()
        try session.expireSubscription(productIdentifier: first.productID)
        try await AppStore.sync()
        let second = try await session.buyProduct(identifier: next, options: [.appAccountToken(account)])
        try await AppStore.sync()
        XCTAssertEqual(second.originalID, first.originalID)
        XCTAssertEqual(second.reason, .purchase)
        let returning = try makeStore(storage: ledger)
        await returning.refreshEntitlements()
        XCTAssertEqual(returning.creditBalance, expected)
        XCTAssertEqual(returning.purchasedIdentifiers, [next])
        try await returning.restore()
        XCTAssertEqual(returning.creditBalance, expected)
    }

    @MainActor
    func testApprovalFollowedByRenewalBeforeFirstRefresh() async throws {
        try await checkDelayedApproval(renewed: true, expiredRequest: false)
    }

    @MainActor
    func testApprovalAndRenewalAfterRequestDeadline() async throws {
        try await checkDelayedApproval(renewed: true, expiredRequest: true)
    }

    @MainActor
    func testApprovedPeriodStillFundsWalletAfterExpiration() async throws {
        try await checkDelayedApproval(renewed: false, expiredRequest: true)
    }

    @MainActor
    private func checkDelayedApproval(renewed: Bool, expiredRequest: Bool) async throws {
        let id = "credits.monthly"
        let ledger = MemoryCreditLedgerStorage()
        let account = await ledger.accountToken()
        _ = try await requestPurchase(id, ledger: ledger)
        let request = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
        try session.approveAskToBuyTransaction(identifier: request.identifier)
        try await AppStore.sync()
        let queued = await Transaction.unfinished.first { $0.unsafePayloadValue.productID == id }
        let approval = try XCTUnwrap(queued).payloadValue
        XCTAssertEqual(approval.appAccountToken, account)

        // No observer has processed the approval when the next period starts or the plan ends.
        session.askToBuyEnabled = false
        if renewed {
            try session.forceRenewalOfSubscription(productIdentifier: id)
        } else {
            try session.expireSubscription(productIdentifier: id)
        }
        try await AppStore.sync()
        if expiredRequest {
            await ledger.expirePurchaseRequests()
            try await device.save([account.uuidString + "." + id: Date.now.addingTimeInterval(-86401)])
        }
        let store = try makeStore(storage: ledger)
        await store.refreshEntitlements()
        let expected = renewed ? 22000 : 11000
        XCTAssertEqual(store.creditBalance, expected)
        XCTAssertEqual(store.owns(.credits), renewed)
        XCTAssertFalse(store.hasPendingPurchase)
        let markers = try await device.load()
        XCTAssertTrue(markers.isEmpty)
        try await waitForFinish(approval)
        try await store.restore()
        XCTAssertEqual(store.creditBalance, expected)
        XCTAssertFalse(store.hasPendingPurchase)
    }

    @MainActor
    func testPendingCheckoutRecoversAfterFirstCloudKitUpdateFails() async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults,
                                  pendingStore: device, purchaseProduct: { _, _ in
                                      await database.failNextSave()
                                      return .pending
                                  })
        await store.loadProducts()
        let product = try XCTUnwrap(store.products["credits.tier1"])
        let result = try await store.purchase(product)
        XCTAssertEqual(result, .pending)
        let other = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let requests = try await other.purchaseRequests(.read)
        let request = try XCTUnwrap(requests.values.first)
        XCTAssertEqual(request.phase, .awaitingApproval)
        XCTAssertEqual(request.deadline.timeIntervalSince(request.start), 86400, accuracy: 0.001)
        XCTAssertEqual(store.creditBalance, 0)
    }

    @MainActor
    func testFreshPreferencesCannotSubmitDuplicateRequest() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let original = try await requestPurchase("credits.tier1", ledger: ledger)
        let pack = try XCTUnwrap(original.products["credits.tier1"])
        let reset = try StoreKitModel(wallet: CreditWallet(storage: ledger),
                                      defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                                      pendingStore: PendingPurchaseStore(service: service))
        // Even a direct purchase before the initial refresh checks the device record.
        let retry = try await reset.purchase(pack)
        XCTAssertEqual(retry, .pending)
        await reset.refreshEntitlements()
        XCTAssertFalse(reset.canPurchase(pack))
        XCTAssertTrue(reset.hasPendingPurchase)
        XCTAssertEqual(session.allTransactions().filter(\.pendingAskToBuyConfirmation).count, 1)
        XCTAssertEqual(reset.creditBalance, 0)
    }

    @MainActor
    func testLegacyPendingRequestMigratesWithoutRestartingTimeout() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let token = await ledger.accountToken()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let start = Date.now.addingTimeInterval(-3600)
        let claimKey = token.uuidString + ".credits.tier1"
        defaults.set([claimKey: start], forKey: "credits.pendingRequests")
        let upgraded = try makeStore(storage: ledger, defaults: defaults)
        await upgraded.refreshEntitlements()
        let reopened = try makeStore(storage: ledger, pendingStore: PendingPurchaseStore(service: service))
        await reopened.refreshEntitlements()
        XCTAssertTrue(reopened.isPurchasePending("credits.tier1"))
        XCTAssertFalse(reopened.isPurchasePending("credits.tier1", at: start.addingTimeInterval(86401)))
        XCTAssertFalse(reopened.isPurchasePending("credits.tier2"))
    }

    @MainActor
    func testApprovalBeforePendingResultReturnsPurchased() async throws {
        try await checkEarlyApproval("credits.tier1", amount: 500)
    }

    @MainActor
    func testSubscriptionApprovedBeforePendingResultReturnsPurchased() async throws {
        try await checkEarlyApproval("credits.monthly", amount: 11000)
    }

    @MainActor
    func testSignedPurchaseWaitsForSubscriptionConfirmation() async throws {
        let session = try XCTUnwrap(session)
        let ledger = MemoryCreditLedgerStorage()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults,
                                  pendingStore: device, purchaseProduct: { product, options in
                                      let transaction = try await session.buyProduct(identifier: product.id, options: options)
                                      try await AppStore.sync()
                                      try await session.setSimulatedError(.generic(.unknown), forAPI: .subscriptionStatus)
                                      return .success(.verified(transaction))
                                  })
        await store.loadProducts()
        let product = try XCTUnwrap(store.products["credits.monthly"])
        let outcome = try await store.purchase(product)
        XCTAssertEqual(outcome, .pending)
        XCTAssertEqual(store.creditBalance, 0)
        XCTAssertFalse(store.owns(.credits))
        XCTAssertFalse(store.canPurchase(product))

        XCTAssertEqual(store.pendingMessage(for: product.id), String(localized: "Checking your purchase with the App Store."))
        let remote = await ledger.purchaseRequests(.read)
        XCTAssertEqual(remote.values.first?.phase, .verifying)
        try await session.setSimulatedError(nil, forAPI: .subscriptionStatus)
        try await store.restore()
        XCTAssertEqual(store.creditBalance, 11000)
        XCTAssertTrue(store.owns(.credits))
        XCTAssertFalse(store.hasPendingPurchase)
    }

    @MainActor
    private func checkEarlyApproval(_ productID: String, amount: Int) async throws {
        let session = try XCTUnwrap(session)
        session.askToBuyEnabled = true
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = StoreKitModel(wallet: CreditWallet(storage: MemoryCreditLedgerStorage()), defaults: defaults,
                                  pendingStore: device, purchaseProduct: { product, options in
                                      let result = try await product.purchase(options: options)
                                      guard case .pending = result else {
                                          XCTFail("Expected an Ask to Buy request")
                                          return result
                                      }
                                      let request = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
                                      try session.approveAskToBuyTransaction(identifier: request.identifier)
                                      try await AppStore.sync()
                                      return result
                                  })
        await store.loadProducts()
        let product = try XCTUnwrap(store.products[productID])
        let outcome = try await store.purchase(product)
        XCTAssertEqual(outcome, .purchased)
        XCTAssertEqual(store.creditBalance, amount)
        XCTAssertFalse(store.hasPendingPurchase)
    }

    @MainActor
    func testVerifiedUpdateDeliversWithoutPolling() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults, pendingStore: device,
                                  purchaseProduct: { _, _ in .pending })
        await store.loadProducts()
        let pack = try XCTUnwrap(store.products["credits.tier1"])
        let outcome = try await store.purchase(pack)
        XCTAssertEqual(outcome, .pending)

        // Run only the production listener. No startup refresh or poller can
        // recover the transaction if the listener discards its input.
        let token = await ledger.accountToken()
        let approval = try await session.buyProduct(identifier: pack.id, options: [.appAccountToken(token)])
        XCTAssertEqual(approval.environment, .xcode)
        let updates = AsyncStream<VerificationResult<Transaction>> { continuation in
            continuation.yield(.verified(approval))
            continuation.finish()
        }
        await store.transactionListener(for: updates).value
        XCTAssertEqual(store.creditBalance, 500)
        XCTAssertFalse(store.hasPendingPurchase)
        try await waitForFinish(approval)
    }

    @MainActor
    func testUnfinishedQueueDeliversWithoutUpdate() async throws {
        let store = try await requestPurchase("credits.tier1", ledger: MemoryCreditLedgerStorage())
        let updates = AsyncStream<VerificationResult<Transaction>>.makeStream()
        defer { updates.continuation.finish() }
        // Start the poller before approval, with a silent update stream.
        store.start(observing: updates.stream)
        await store.refreshEntitlements()
        // The balance changes before the Keychain write and transaction.finish().
        // Wait for the committed result before resetting the test session.
        let resolved = expectation(description: "Delivery finishes and refreshes the wallet")
        let observation = store.$purchaseState.first { [weak store] state in
            !state.pending.hasPending && state.hasHistory == true && store?.creditBalance == 500
        }.sink { _ in resolved.fulfill() }
        defer { observation.cancel() }
        let request = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
        try session.approveAskToBuyTransaction(identifier: request.identifier)
        try await AppStore.sync()
        await fulfillment(of: [resolved], timeout: 10)
        XCTAssertFalse(store.hasPendingPurchase)
        XCTAssertEqual(store.creditBalance, 500)
        let unfinished = await Transaction.unfinished.first { $0.unsafePayloadValue.productID == "credits.tier1" }
        XCTAssertNil(unfinished)
    }
}
