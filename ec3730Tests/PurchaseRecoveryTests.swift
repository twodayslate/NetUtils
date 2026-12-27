import CloudKit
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

// MARK: - Delivery decisions

extension PurchaseRecoveryTests {
    func testFirstGrantWaitsForItsDueDateAndRetriesWithoutRestore() async throws {
        let ledger = MemoryCreditLedgerStorage()
        let session = try XCTUnwrap(session)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        var clock: Date?
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults, pendingStore: device,
                                  currentDate: { clock ?? .now }, purchaseProduct: { product, options in
                                      let receipt = try await session.buyProduct(identifier: product.id, options: options)
                                      try await AppStore.sync()
                                      clock = receipt.purchaseDate.addingTimeInterval(-1)
                                      return .success(.verified(receipt))
                                  })
        await store.loadProducts()
        let plan = try XCTUnwrap(store.products["credits.monthly"])
        let result = try await store.purchase(plan)
        XCTAssertEqual(result, .pending)
        XCTAssertEqual(store.creditBalance, 0)
        XCTAssertFalse(store.canPurchase(plan))
        let queued = await Transaction.unfinished.first { $0.unsafePayloadValue.productID == plan.id }
        let receipt = try XCTUnwrap(queued).payloadValue
        let claims = await ledger.purchaseRequests(.read)
        XCTAssertEqual(claims.values.first?.verificationID, receipt.id)

        // Only the scheduled retry can deliver this purchase. There is no
        // listener, polling loop, manual refresh or AppStore.sync() here.
        clock = receipt.purchaseDate
        try await waitForFinish(receipt)
        let deadline = ContinuousClock.now + .seconds(3)
        while store.hasPendingPurchase, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(store.hasPendingPurchase)
        XCTAssertEqual(store.creditBalance, 11000)
        let cleared = await ledger.purchaseRequests(.read)
        XCTAssertTrue(cleared.isEmpty)
        await store.refreshEntitlements()
        XCTAssertEqual(store.creditBalance, 11000)
    }

    func testVerificationReadFailureKeepsClaimUntilDeliveryOnAnotherClient() async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let session = try XCTUnwrap(session)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults, pendingStore: device,
                                  purchaseProduct: { product, options in
                                      let receipt = try await session.buyProduct(identifier: product.id, options: options)
                                      try await AppStore.sync()
                                      try await session.setSimulatedError(.generic(.unknown), forAPI: .subscriptionStatus)
                                      await database.setBeforeRead { name in
                                          if name.hasPrefix("subscription:") { throw URLError(.networkConnectionLost) }
                                      }
                                      return .success(.verified(receipt))
                                  })
        await store.loadProducts()
        let plan = try XCTUnwrap(store.products["credits.monthly"])
        do {
            _ = try await store.purchase(plan)
            XCTFail("Expected the failed verification read")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost)
        }
        await database.setBeforeRead(nil)
        let journal = try await device.readJournal()
        let remote = try await ledger.purchaseRequests(.read)
        XCTAssertEqual(remote, journal.pending)
        XCTAssertEqual(remote.values.first?.phase, .verifying)
        XCTAssertTrue(journal.releases.isEmpty)
        let other = try makeStore(storage: CloudKitCreditLedgerStorage(environment: "Xcode", database: database),
                                  pendingStore: PendingPurchaseStore(service: UUID().uuidString))
        await other.refreshEntitlements()
        XCTAssertFalse(other.canPurchase(plan))
        let blocked = try await other.purchase(plan)
        XCTAssertEqual(blocked, .pending)
        XCTAssertEqual(session.allTransactions().count, 1)
        XCTAssertEqual(other.creditBalance, 0)

        try await session.setSimulatedError(nil, forAPI: .subscriptionStatus)
        await other.refreshEntitlements()
        XCTAssertEqual(other.creditBalance, 11000)
        await store.refreshEntitlements()
        XCTAssertFalse(store.hasPendingPurchase)
        XCTAssertEqual(store.creditBalance, 11000)
        let cleared = try await ledger.purchaseRequests(.read)
        XCTAssertTrue(cleared.isEmpty)
    }

    func testMigratedMarkerCannotClearDifferentSharedVerification() async throws {
        try await checkConflictingMarkers(localVerification: false)
    }

    func testSharedApprovalCannotClearDifferentLocalVerification() async throws {
        try await checkConflictingMarkers(localVerification: true)
    }

    func testNewerDateCannotReplaceAStoredVerificationDuringMigration() {
        var verification = WalletPurchaseRequest()
        verification.waitForDelivery(verificationID: 42)
        var journal = PurchaseRequestJournal()
        journal.pending["plan"] = verification
        journal.migrate(["plan": verification.start.addingTimeInterval(3)])
        XCTAssertEqual(journal.pending["plan"], verification)
        XCTAssertTrue(journal.unpublished.isEmpty)
        let delayed = PurchaseRequestUpdate.pending("plan", verification.id, verificationID: 43)
        XCTAssertEqual(delayed.applying(to: journal.pending), journal.pending)
    }

    private func checkConflictingMarkers(localVerification: Bool) async throws {
        let ledger = MemoryCreditLedgerStorage()
        let token = await ledger.accountToken()
        let receipt = try await session.buyProduct(identifier: "credits.monthly", options: [.appAccountToken(token)])
        try await AppStore.sync()
        let claimKey = token.uuidString + "." + receipt.productID
        var verification = WalletPurchaseRequest(start: receipt.purchaseDate.addingTimeInterval(-4))
        verification.waitForDelivery(verificationID: receipt.id + 1)
        var approval = WalletPurchaseRequest(start: receipt.purchaseDate.addingTimeInterval(-2))
        approval.waitForDelivery()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        if localVerification {
            var journal = PurchaseRequestJournal()
            journal.pending[claimKey] = verification
            try await device.writeJournal(journal)
        } else {
            defaults.set([claimKey: approval.start], forKey: "credits.pendingRequests")
        }
        _ = await ledger.purchaseRequests(.claim(claimKey, localVerification ? approval : verification))
        let store = try makeStore(storage: ledger, defaults: defaults)
        try await store.restore()
        let shared = await ledger.purchaseRequests(.read)
        let local = try await device.readJournal()
        XCTAssertEqual(local.pending[claimKey], localVerification ? verification : nil)
        XCTAssertEqual(shared[claimKey], localVerification ? nil : verification)
        XCTAssertTrue(store.isPurchasePending(receipt.productID))
        XCTAssertEqual(store.creditBalance, 11000)
    }

    func testStatusAndGrantOutageCannotMakeASubscriberEligibleForOffers() async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let store = try makeStore(storage: ledger)
        await store.loadProducts()
        _ = try await store.purchase(XCTUnwrap(store.products["credits.monthly"]))
        let latest = await Transaction.latest(for: "credits.monthly")
        try await waitForFinish(XCTUnwrap(latest).payloadValue)
        await store.refreshEntitlements()
        XCTAssertEqual(store.hasPurchaseHistory, true)
        try await session.setSimulatedError(.generic(.unknown), forAPI: .subscriptionStatus)
        await database.setBeforeRead { name in
            if name.hasPrefix("subscription:") { throw URLError(.networkConnectionLost) }
        }
        let reopened = try makeStore(storage: ledger)
        for client in [store, reopened] {
            await client.refreshEntitlements()
            XCTAssertTrue(client.hasCheckedEntitlements)
            XCTAssertEqual(client.purchaseState.history, .unresolved)
            XCTAssertNil(client.historyForOffers)
            XCTAssertEqual(client.creditBalance, 11000)
            XCTAssertEqual(client.owns(.credits), client === store)
        }
        await database.setBeforeRead(nil)
        await reopened.refreshEntitlements()
        XCTAssertEqual(reopened.hasPurchaseHistory, true)
        XCTAssertTrue(reopened.owns(.credits))
        try await session.setSimulatedError(nil, forAPI: .subscriptionStatus)
    }

    func testOffersWaitForSharedRequestsOnFirstLaunch() async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let claimKey = try await ledger.accountToken().uuidString + ".credits.tier1"
        var approval = WalletPurchaseRequest()
        approval.waitForDelivery()
        _ = try await ledger.purchaseRequests(.claim(claimKey, approval))
        let started = expectation(description: "Reading shared requests")
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        await database.setBeforeRead { name in
            guard name == "purchaseRequests" else { return }
            started.fulfill()
            for await _ in gate.stream { break }
        }
        let store = try makeStore(storage: ledger)
        let updates = AsyncStream<VerificationResult<Transaction>>.makeStream()
        defer { updates.continuation.finish() }
        store.start(observing: updates.stream)
        await fulfillment(of: [started], timeout: 5)
        XCTAssertNil(store.historyForOffers)
        gate.continuation.finish()
        await store.waitForPurchaseHistory()
        XCTAssertTrue(store.hasPendingPurchase)
        XCTAssertEqual(store.hasPurchaseHistory, false)
    }

    func testFailedRequestReadSuppressesOffersUntilRetry() async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        await database.setBeforeRead { name in
            if name == "purchaseRequests" { throw URLError(.networkConnectionLost) }
        }
        let store = try makeStore(storage: ledger)
        await store.refreshEntitlements()
        await store.waitForPurchaseHistory()
        XCTAssertNil(store.historyForOffers)
        await database.setBeforeRead(nil)
        await store.refreshEntitlements()
        XCTAssertEqual(store.historyForOffers, false)
    }

    func testTemporaryWalletFailureDoesNotLookLikeSignOut() async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let store = try makeStore(storage: ledger)
        await database.setBeforeRead { _ in throw CKError(.notAuthenticated) }
        await store.refreshEntitlements()
        XCTAssertEqual(store.historyForOffers, false)
        await database.setBeforeRead { _ in throw CKError(.networkFailure) }
        await store.refreshEntitlements()
        XCTAssertNil(store.historyForOffers)
        await database.setBeforeRead(nil)
        await store.refreshEntitlements()
        XCTAssertEqual(store.historyForOffers, false)
    }
}

// MARK: - Transient reconciliation failures

extension PurchaseRecoveryTests {
    func testSignedPackRecoversFromFailedWalletReadBeforeMatchingCheckout() async throws {
        try await checkWalletReadFailure(outage: false)
    }

    func testSignedPackKeepsVerificationUntilWalletReturns() async throws {
        try await checkWalletReadFailure(outage: true)
    }

    private func checkWalletReadFailure(outage: Bool) async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let session = try XCTUnwrap(session)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let purchase: StoreKitModel.Purchase = { product, options in
            let receipt = try await session.buyProduct(identifier: product.id, options: options)
            try await AppStore.sync()
            await database.setBeforeRead { name in
                guard name == "wallet" else { return }
                if !outage { await database.setBeforeRead(nil) }
                throw CKError(.networkFailure)
            }
            return .success(.verified(receipt))
        }
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults,
                                  pendingStore: device, purchaseProduct: purchase)
        await store.loadProducts()
        let pack = try XCTUnwrap(store.products["credits.tier1"])
        if outage {
            do {
                _ = try await store.purchase(pack)
                XCTFail("Expected the wallet read to fail")
            } catch {
                XCTAssertEqual((error as? CKError)?.code, .networkFailure)
            }
            let queued = await Transaction.unfinished.first { $0.unsafePayloadValue.productID == pack.id }
            let receipt = try XCTUnwrap(queued).payloadValue
            let saved = try await device.readJournal()
            XCTAssertEqual(saved.pending.values.first?.verificationID, receipt.id)
            XCTAssertFalse(store.canPurchase(pack))
            await database.setBeforeRead(nil)
            let before = try await ledger.snapshot()
            XCTAssertEqual(before.balance, 0)
            await store.refreshEntitlements()
        } else {
            let result = try await store.purchase(pack)
            XCTAssertEqual(result, .purchased)
        }
        let latest = await Transaction.latest(for: pack.id)
        let receipt = try XCTUnwrap(latest).payloadValue
        try await waitForFinish(receipt)
        XCTAssertEqual(store.wallet.accountToken, receipt.appAccountToken)
        XCTAssertNil(store.creditError)
        XCTAssertEqual(store.creditBalance, 500)
        XCTAssertFalse(store.hasPendingPurchase)
        XCTAssertTrue(store.canPurchase(pack))
        let claims = try await ledger.purchaseRequests(.read)
        XCTAssertTrue(claims.isEmpty)
        let journal = try await device.readJournal()
        XCTAssertEqual(journal, PurchaseRequestJournal())
        await store.refreshEntitlements()
        XCTAssertEqual(store.creditBalance, 500)
    }

    func testDeliveredPackReleasesLocalIDAfterFailedSharedRead() async throws {
        try await checkSharedReadFailure(outage: false)
    }

    func testDeliveredPackRetriesReleaseAfterOutageAndRelaunch() async throws {
        try await checkSharedReadFailure(outage: true)
    }

    private func checkSharedReadFailure(outage: Bool) async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let token = try await ledger.accountToken()
        let claimKey = token.uuidString + ".credits.tier1"
        var request = WalletPurchaseRequest(start: Date.now.addingTimeInterval(-3))
        request.waitForDelivery()
        _ = try await ledger.purchaseRequests(.claim(claimKey, request))
        var journal = PurchaseRequestJournal()
        journal.pending[claimKey] = request
        try await device.writeJournal(journal)
        let receipt = try await session.buyProduct(identifier: "credits.tier1",
                                                   options: [.appAccountToken(token)])
        try await AppStore.sync()
        await database.setBeforeRead { name in
            guard name == "purchaseRequests" else { return }
            if !outage { await database.setBeforeRead(nil) }
            throw CKError(.networkFailure)
        }
        let store = try makeStore(storage: ledger)
        await store.refreshEntitlements()
        try await waitForFinish(receipt)
        XCTAssertEqual(store.creditBalance, 500)
        let saved = try await device.readJournal()
        XCTAssertTrue(saved.pending.isEmpty)
        await database.setBeforeRead(nil)
        if outage {
            XCTAssertEqual(saved.releases[claimKey], request.id)
            XCTAssertEqual(saved.releaseTransactions?[claimKey], receipt.id)
            let reopened = try makeStore(storage: ledger,
                                         pendingStore: PendingPurchaseStore(service: service))
            await reopened.refreshEntitlements()
            XCTAssertEqual(reopened.creditBalance, 500)
            XCTAssertFalse(reopened.hasPendingPurchase)
        }
        let claims = try await ledger.purchaseRequests(.read)
        XCTAssertTrue(claims.isEmpty)
        let cleared = try await device.readJournal()
        XCTAssertEqual(cleared, PurchaseRequestJournal())
        XCTAssertFalse(store.hasPendingPurchase)
    }

    func testDelayedReleaseRespectsNewerVerificationAndReplacement() {
        var request = WalletPurchaseRequest()
        let release = PurchaseRequestUpdate.release("pack", request.id, transactionID: 23)
        request.waitForDelivery(verificationID: 24)
        XCTAssertEqual(release.applying(to: ["pack": request])["pack"], request)
        let replacement = WalletPurchaseRequest()
        XCTAssertEqual(release.applying(to: ["pack": replacement])["pack"], replacement)
        let matched = PurchaseRequestUpdate.release("pack", request.id, transactionID: 24)
        XCTAssertTrue(matched.applying(to: ["pack": request]).isEmpty)
    }

    func testAnnualGrantReadFailureKeepsUpcomingInstallment() async throws {
        try await checkAnnualRetry(alreadyDue: false)
    }

    func testAnnualGrantReadFailureRetriesOverdueInstallment() async throws {
        try await checkAnnualRetry(alreadyDue: true)
    }

    private func checkAnnualRetry(alreadyDue: Bool) async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let token = try await ledger.accountToken()
        let receipt = try await session.buyProduct(identifier: "credits.yearly",
                                                   options: [.appAccountToken(token)])
        try await AppStore.sync()
        let plan = CreditGrantPlanner.plan(for: receipt.creditPurchase, at: receipt.purchaseDate)
        let deadline = try XCTUnwrap(plan.nextDue)
        var clock = deadline.addingTimeInterval(-1)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults,
                                  pendingStore: device, currentDate: { clock })
        await store.refreshEntitlements()
        try await waitForFinish(receipt)
        XCTAssertEqual(store.creditBalance, 12000)

        if alreadyDue { clock = deadline }
        await database.setBeforeRead { name in
            guard name.hasPrefix("subscription:") else { return }
            await database.setBeforeRead(nil)
            throw CKError(.networkFailure)
        }
        await store.refreshEntitlements()
        XCTAssertNotNil(store.creditError)
        XCTAssertEqual(store.creditBalance, 12000)
        clock = deadline
        // No listener, approval poll or manual refresh can deliver this installment.
        let timeout = ContinuousClock.now + .seconds(5)
        while store.creditError != nil, ContinuousClock.now < timeout {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(store.creditError)
        XCTAssertEqual(store.creditBalance, 24000)
        await store.refreshEntitlements()
        XCTAssertEqual(store.creditBalance, 24000)
    }
}
