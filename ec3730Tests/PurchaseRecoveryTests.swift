import Combine
import StoreKit
import StoreKitTest
import XCTest
@testable import ec3730

@MainActor
final class PurchaseRecoveryTests: StoreKitCreditTestCase {
    func testWaitingImmediatelyAfterStartObservesInitialHistory() async throws {
        let store = try makeStore()
        let updates = AsyncStream<VerificationResult<Transaction>>.makeStream()
        defer { updates.continuation.finish() }
        store.start(observing: updates.stream)
        await store.waitForPurchaseHistory()
        XCTAssertEqual(store.historyForOffers, false)
        await store.refreshEntitlements()
        XCTAssertEqual(store.hasPurchaseHistory, false)
    }

    func testPaidPeriodRemainsBoundToOriginalWalletAfterResubscription() async throws {
        let original = MemoryCreditLedgerStorage()
        let other = MemoryCreditLedgerStorage()
        let firstToken = await original.accountToken()
        let secondToken = await other.accountToken()
        let first = try await session.buyProduct(identifier: "credits.monthly", options: [.appAccountToken(firstToken)])
        try await AppStore.sync()
        try session.expireSubscription(productIdentifier: first.productID)
        try await AppStore.sync()
        let next = try await session.buyProduct(identifier: "credits.weekly", options: [.appAccountToken(secondToken)])
        try await AppStore.sync()
        XCTAssertEqual(first.originalID, next.originalID)
        XCTAssertEqual(next.appAccountToken, secondToken)

        let second = try makeStore(storage: other, pendingStore: PendingPurchaseStore(service: UUID().uuidString))
        try await second.restore()
        XCTAssertEqual(second.creditBalance, 800)
        let queued = await Transaction.unfinished.first { $0.unsafePayloadValue.id == first.id }
        let expired = try XCTUnwrap(queued).payloadValue
        XCTAssertEqual(expired.appAccountToken, firstToken)
        XCTAssertLessThanOrEqual(try XCTUnwrap(expired.expirationDate), next.purchaseDate)

        let returning = try makeStore(storage: original)
        for _ in 0 ..< 2 {
            try await returning.restore()
            XCTAssertEqual(returning.creditBalance, 11000)
            XCTAssertFalse(returning.purchasedIdentifiers.contains(first.productID))
        }
        try await waitForFinish(expired)
        try await second.restore()
        XCTAssertEqual(second.creditBalance, 800)
    }

    func testObserverSeesCompletedPackAndHistoryInOnePublication() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let first = try await requestPurchase("credits.tier1", ledger: ledger)
        let second = try makeStore(storage: ledger, pendingStore: PendingPurchaseStore(service: UUID().uuidString))
        await second.refreshEntitlements()
        XCTAssertTrue(second.hasPendingPurchase)

        let request = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
        try session.approveAskToBuyTransaction(identifier: request.identifier)
        try await AppStore.sync()
        let queued = await Transaction.unfinished.first { $0.unsafePayloadValue.productID == "credits.tier1" }
        let receipt = try XCTUnwrap(queued).payloadValue
        await first.refreshEntitlements()
        try await waitForFinish(receipt)
        XCTAssertEqual(first.creditBalance, 500)

        var updates = [PurchaseState]()
        let observation = second.$purchaseState.dropFirst().sink { updates.append($0) }
        defer { observation.cancel() }
        try await second.restore()
        XCTAssertEqual(updates.count, 1)
        let result = try XCTUnwrap(updates.first)
        XCTAssertEqual(result.hasHistory, true)
        XCTAssertFalse(result.pending.hasPending)
        XCTAssertTrue(result.owned.isEmpty)
        XCTAssertEqual(second.creditBalance, 500)
        try await second.restore()
        XCTAssertEqual(updates.count, 1)
    }

    func testFundedMonthlyPlanRetainsHistoryWhenStatusIsUnavailable() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let store = try makeStore(storage: ledger)
        await store.loadProducts()
        let monthly = try XCTUnwrap(store.products["credits.monthly"])
        _ = try await store.purchase(monthly)
        let result = await Transaction.latest(for: monthly.id)
        try await waitForFinish(XCTUnwrap(result).payloadValue)
        try await session.setSimulatedError(.generic(.unknown), forAPI: .subscriptionStatus)
        let reopened = try makeStore(storage: ledger)
        await reopened.refreshEntitlements()
        XCTAssertEqual(reopened.hasPurchaseHistory, true)
        XCTAssertTrue(reopened.owns(.credits))
        XCTAssertFalse(reopened.hasPendingPurchase)
        XCTAssertEqual(reopened.creditBalance, 11000)
        try await session.setSimulatedError(nil, forAPI: .subscriptionStatus)
        try await reopened.restore()
        XCTAssertEqual(reopened.creditBalance, 11000)
    }

    func testUnrelatedBalanceCannotConfirmSubscriptionDuringStatusOutage() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let token = await ledger.accountToken()
        _ = try await ledger.apply(.grant(id: "purchase:unrelated", amount: 11000, revoked: false, date: .now))
        let receipt = try await session.buyProduct(identifier: "credits.monthly", options: [.appAccountToken(token)])
        try await AppStore.sync()
        try await session.setSimulatedError(.generic(.unknown), forAPI: .subscriptionStatus)
        let store = try makeStore(storage: ledger)
        await store.refreshEntitlements()
        XCTAssertFalse(store.owns(.credits))
        XCTAssertEqual(store.hasPurchaseHistory, false)
        XCTAssertEqual(store.creditBalance, 11000)
        let queued = await Transaction.unfinished.first { $0.unsafePayloadValue.id == receipt.id }
        XCTAssertNotNil(queued)
        try await session.setSimulatedError(nil, forAPI: .subscriptionStatus)
        try await store.restore()
        XCTAssertTrue(store.owns(.credits))
        XCTAssertEqual(store.creditBalance, 22000)
        try await waitForFinish(receipt)
    }

    func testVerificationIDMatchesDespiteDeviceClockSkew() async throws {
        try await checkVerificationID(matches: true)
    }

    func testNewerTransactionCannotClearAnotherVerificationID() async throws {
        try await checkVerificationID(matches: false)
    }

    private func checkVerificationID(matches: Bool) async throws {
        let ledger = MemoryCreditLedgerStorage()
        let token = await ledger.accountToken()
        let receipt = try await session.buyProduct(identifier: "credits.monthly", options: [.appAccountToken(token)])
        try await AppStore.sync()
        let claimKey = token.uuidString + "." + receipt.productID
        let start = receipt.purchaseDate.addingTimeInterval(matches ? 2 : -2)
        var request = WalletPurchaseRequest(start: start)
        request.waitForDelivery(verificationID: matches ? receipt.id : receipt.id + 1)
        var journal = PurchaseRequestJournal()
        journal.pending[claimKey] = request
        try await device.writeJournal(journal)
        _ = await ledger.purchaseRequests(.claim(claimKey, request))
        let store = try makeStore(storage: ledger)
        try await store.restore()
        let local = try await device.readJournal()
        let remote = await ledger.purchaseRequests(.read)
        XCTAssertEqual(local.pending[claimKey], matches ? nil : request)
        XCTAssertEqual(remote[claimKey], matches ? nil : request)
        XCTAssertEqual(store.hasPendingPurchase, !matches)
        XCTAssertTrue(store.owns(.credits))
        XCTAssertEqual(store.creditBalance, 11000)
    }

    func testRefundOfLaterPurchasePreservesUnfinishedPaidPeriod() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let token = await ledger.accountToken()
        let first = try await session.buyProduct(identifier: "credits.monthly", options: [.appAccountToken(token)])
        try await AppStore.sync()
        try session.expireSubscription(productIdentifier: first.productID)
        try await AppStore.sync()
        let later = try await session.buyProduct(identifier: "credits.weekly", options: [.appAccountToken(token)])
        try await AppStore.sync()
        XCTAssertEqual(first.originalID, later.originalID)
        let weekly = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == later.productID })
        try session.refundTransaction(identifier: weekly.identifier)
        try await AppStore.sync()

        let store = try makeStore(storage: ledger)
        await store.refreshEntitlements()
        XCTAssertEqual(store.creditBalance, 11000)
        XCTAssertFalse(store.owns(.credits))
        try await store.restore()
        XCTAssertEqual(store.creditBalance, 11000)
        let queued = await Transaction.unfinished.first { $0.unsafePayloadValue.id == first.id }
        XCTAssertNil(queued)
    }

    func testDeferredPlanChangeDoesNotRequestApprovalWhenStatusIsOffline() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let current = try makeStore(storage: ledger)
        await current.loadProducts()
        let monthly = try XCTUnwrap(current.products["credits.monthly"])
        let weekly = try XCTUnwrap(current.products["credits.weekly"])
        _ = try await current.purchase(monthly)
        XCTAssertEqual(current.creditBalance, 11000)

        let session = try XCTUnwrap(session)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults, pendingStore: device,
                                  purchaseProduct: { product, options in
                                      let receipt = try await session.buyProduct(identifier: product.id, options: options)
                                      try await AppStore.sync()
                                      XCTAssertEqual(receipt.productID, monthly.id)
                                      try await session.setSimulatedError(.generic(.unknown), forAPI: .subscriptionStatus)
                                      return .success(.verified(receipt))
                                  })
        await store.refreshEntitlements()
        let result = try await store.purchase(weekly)
        XCTAssertEqual(result, .purchased)
        XCTAssertFalse(store.hasPendingPurchase)
        XCTAssertEqual(store.creditBalance, 11000)
        try await session.setSimulatedError(nil, forAPI: .subscriptionStatus)
        try await store.restore()
        XCTAssertFalse(store.hasPendingPurchase)
        XCTAssertEqual(store.purchasedIdentifiers, [monthly.id])
        try session.forceRenewalOfSubscription(productIdentifier: monthly.id)
        try await store.restore()
        let other = try makeStore(storage: ledger, pendingStore: PendingPurchaseStore(service: UUID().uuidString))
        await other.refreshEntitlements()
        for client in [store, other] {
            XCTAssertEqual(client.creditBalance, 11800)
            XCTAssertEqual(client.purchasedIdentifiers, [weekly.id])
            XCTAssertFalse(client.hasPendingPurchase)
        }
    }

    func testExistingAskToBuySurvivesUpgradeOnBothDevices() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let token = await ledger.accountToken()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let previous = try makeStore(storage: ledger)
        await previous.loadProducts()
        let pack = try XCTUnwrap(previous.products["credits.tier1"])
        let options = try await previous.wallet.purchaseOptions()
        session.askToBuyEnabled = true
        let start = Date.now
        guard case .pending = try await pack.purchase(options: options) else { return XCTFail("Expected approval request") }
        let claimKey = token.uuidString + "." + pack.id
        defaults.set([claimKey: start], forKey: "credits.pendingRequests")

        let upgraded = try makeStore(storage: ledger, defaults: defaults)
        await upgraded.refreshEntitlements()
        let claims = await ledger.purchaseRequests(.read)
        let migrated = try XCTUnwrap(claims[claimKey])
        XCTAssertEqual(migrated.start, start)
        XCTAssertEqual(migrated.phase, .awaitingApproval)

        let other = try StoreKitModel(wallet: CreditWallet(storage: ledger),
                                      defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                                      pendingStore: PendingPurchaseStore(service: UUID().uuidString))
        await other.refreshEntitlements()
        XCTAssertFalse(other.canPurchase(pack))
        let retry = try await other.purchase(pack)
        XCTAssertEqual(retry, .pending)
        let requests = session.allTransactions().filter(\.pendingAskToBuyConfirmation)
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(other.creditBalance, 0)
        try session.approveAskToBuyTransaction(identifier: XCTUnwrap(requests.first).identifier)
        try await AppStore.sync()
        await other.refreshEntitlements()
        await upgraded.refreshEntitlements()
        XCTAssertEqual(upgraded.creditBalance, 500)
        XCTAssertFalse(upgraded.hasPendingPurchase)
        let cleared = await ledger.purchaseRequests(.read)
        XCTAssertTrue(cleared.isEmpty)
    }

    func testKeychainOnlyMigrationCannotReplaceANewerCheckout() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let token = await ledger.accountToken()
        let claimKey = token.uuidString + ".credits.tier1"
        let start = Date.now.addingTimeInterval(-3600)
        try await device.save([claimKey: start])
        let newer = WalletPurchaseRequest()
        _ = await ledger.purchaseRequests(.claim(claimKey, newer))
        let store = try makeStore(storage: ledger)
        await store.refreshEntitlements()
        let shared = await ledger.purchaseRequests(.read)
        XCTAssertEqual(shared[claimKey], newer)
    }

    func testRelaunchDoesNotRecreateAClaimCompletedOnAnotherDevice() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let token = await ledger.accountToken()
        let claimKey = token.uuidString + ".credits.tier1"
        let start = Date.now.addingTimeInterval(-3600)
        try await device.save([claimKey: start])
        let upgraded = try makeStore(storage: ledger)
        await upgraded.refreshEntitlements()
        let claims = await ledger.purchaseRequests(.read)
        let migrated = try XCTUnwrap(claims[claimKey])
        XCTAssertEqual(migrated.phase, .awaitingApproval)
        XCTAssertEqual(migrated.deadline.timeIntervalSince(start), 86400, accuracy: 0.001)

        // The other client's cloud write arrives before StoreKit history catches up.
        _ = await ledger.purchaseRequests(.release(claimKey, migrated.id))
        let reopened = try makeStore(storage: ledger)
        await reopened.refreshEntitlements()
        let shared = await ledger.purchaseRequests(.read)
        XCTAssertTrue(shared.isEmpty)
        XCTAssertEqual(reopened.creditBalance, 0)
    }

    func testQueuedCancellationCannotReleaseAReplacementAfterRelaunch() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let token = await ledger.accountToken()
        let claimKey = token.uuidString + ".credits.tier1"
        let replacement = WalletPurchaseRequest()
        _ = await ledger.purchaseRequests(.claim(claimKey, replacement))
        var journal = PurchaseRequestJournal()
        journal.releases[claimKey] = UUID()
        try await device.writeJournal(journal)

        let reopened = try makeStore(storage: ledger)
        await reopened.refreshEntitlements()
        let shared = await ledger.purchaseRequests(.read)
        XCTAssertEqual(shared[claimKey], replacement)
        let saved = try await device.readJournal()
        XCTAssertTrue(saved.releases.isEmpty)
    }

    func testLegacyCloudRecordPreservesApprovalAndStartTime() throws {
        let identifier = UUID()
        let data = Data(#"{"id":"\#(identifier.uuidString)","start":100,"awaitingApproval":true}"#.utf8)
        let request = try JSONDecoder().decode(WalletPurchaseRequest.self, from: data)
        XCTAssertEqual(request.id, identifier)
        XCTAssertEqual(request.phase, .awaitingApproval)
        XCTAssertEqual(request.start, Date(timeIntervalSinceReferenceDate: 100))
    }

    func testExpiredMarkerCannotCreateANewClaim() {
        let start = Date.now.addingTimeInterval(-WalletPurchaseRequest.approvalLifetime)
        var request = WalletPurchaseRequest(start: start)
        request.waitForDelivery()
        XCTAssertTrue(PurchaseRequestUpdate.claim("pack", request).applying(to: [:]).isEmpty)
    }

    func testCancellationRetriesFailedRelease() async throws {
        try await checkCancellation(failures: 1)
    }

    func testCancellationSurvivesNetworkOutageAndRelaunch() async throws {
        try await checkCancellation(failures: 2)
    }

    private func checkCancellation(failures: Int) async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults, pendingStore: device,
                                  purchaseProduct: { _, _ in
                                      await database.failNextSave(count: failures)
                                      return .userCancelled
                                  })
        await store.loadProducts()
        await store.refreshEntitlements()
        let pack = try XCTUnwrap(store.products["credits.tier1"])
        let result = try await store.purchase(pack)
        XCTAssertEqual(result, .cancelled)
        XCTAssertTrue(session.allTransactions().isEmpty)
        let journal = try await device.readJournal()
        XCTAssertEqual(journal.releases.count, failures == 1 ? 0 : 1)
        if failures == 1 { XCTAssertTrue(store.canPurchase(pack)) }

        let reopened = try makeStore(storage: ledger, pendingStore: PendingPurchaseStore(service: service))
        await reopened.refreshEntitlements()
        let other = try makeStore(storage: ledger, pendingStore: PendingPurchaseStore(service: UUID().uuidString))
        await other.refreshEntitlements()
        XCTAssertTrue(other.canPurchase(pack))
        XCTAssertTrue(reopened.canPurchase(pack))
        let shared = try await ledger.purchaseRequests(.read)
        XCTAssertTrue(shared.isEmpty)
        let saved = try await device.readJournal()
        XCTAssertTrue(saved.releases.isEmpty)
    }
}
