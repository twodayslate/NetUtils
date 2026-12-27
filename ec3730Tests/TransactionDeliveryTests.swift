import CloudKit
import StoreKit
import StoreKitTest
import XCTest
@testable import ec3730

// MARK: - Purchase callbacks racing earlier deliveries

extension PurchaseRecoveryTests {
    func testSignedCallbackKeepsEarlierDeliveryDuringWalletOutage() async throws {
        try await checkEarlierDelivery(.outage)
    }

    func testSignedCallbackKeepsEarlierDeliveryAfterOneVerificationFailure() async throws {
        try await checkEarlierDelivery(.failedVerification)
    }

    func testSignedCallbackObservesRefundAfterEarlierGrant() async throws {
        try await checkEarlierDelivery(.refund)
    }

    private enum CallbackCondition {
        case outage, failedVerification, refund
    }

    private func checkEarlierDelivery(_ condition: CallbackCondition) async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let session = try XCTUnwrap(session)
        weak var client: StoreKitModel?
        let purchase: StoreKitModel.Purchase = { product, options in
            let receipt = try await session.buyProduct(identifier: product.id, options: options)
            try await AppStore.sync()
            // Foreground reconciliation sees the unfinished purchase before the sheet returns.
            let store = try XCTUnwrap(client)
            await store.refreshEntitlements()
            try await self.waitForFinish(receipt)
            XCTAssertEqual(store.creditBalance, 500)
            let claims = try await ledger.purchaseRequests(.read)
            XCTAssertTrue(claims.isEmpty)

            switch condition {
            case .outage:
                await database.setBeforeRead { name in
                    if name == "wallet" { throw CKError(.networkFailure) }
                }
            case .failedVerification:
                await database.setBeforeRead { name in
                    guard name == "purchaseRequests" else { return }
                    await database.setBeforeRead { lookup in
                        guard lookup == "wallet" else { return }
                        await database.setBeforeRead(nil)
                        throw CKError(.networkFailure)
                    }
                }
            case .refund:
                let paid = try XCTUnwrap(session.allTransactions().first)
                try session.refundTransaction(identifier: paid.identifier)
                try await AppStore.sync()
            }
            return .success(.verified(receipt))
        }
        let store = try StoreKitModel(wallet: CreditWallet(storage: ledger),
                                      defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                                      pendingStore: device, purchaseProduct: purchase)
        client = store
        await store.loadProducts()
        let result = try await store.purchase(XCTUnwrap(store.products["credits.tier1"]))
        await database.setBeforeRead(nil)
        XCTAssertEqual(result, condition == .refund ? .cancelled : .purchased)
        XCTAssertFalse(store.hasPendingPurchase)
        XCTAssertNil(store.creditError)
        XCTAssertEqual(store.creditBalance, condition == .refund ? 0 : 500)
        await store.refreshEntitlements()
        XCTAssertEqual(store.creditBalance, condition == .refund ? 0 : 500)
    }

    func testRefundBeforeAskToBuyReturnsCancelsCheckout() async throws {
        let session = try XCTUnwrap(session)
        session.askToBuyEnabled = true
        let ledger = MemoryCreditLedgerStorage()
        let purchase: StoreKitModel.Purchase = { product, options in
            let result = try await product.purchase(options: options)
            guard case .pending = result else {
                XCTFail("Expected an approval request")
                return result
            }
            let request = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
            try session.approveAskToBuyTransaction(identifier: request.identifier)
            try await AppStore.sync()
            let paid = try XCTUnwrap(session.allTransactions().first { !$0.pendingAskToBuyConfirmation })
            try session.refundTransaction(identifier: paid.identifier)
            try await AppStore.sync()
            return result
        }
        let store = try StoreKitModel(wallet: CreditWallet(storage: ledger),
                                      defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                                      pendingStore: device, purchaseProduct: purchase)
        await store.loadProducts()
        let result = try await store.purchase(XCTUnwrap(store.products["credits.tier1"]))
        XCTAssertEqual(result, .cancelled)
        XCTAssertEqual(store.creditBalance, 0)
        XCTAssertFalse(store.hasPendingPurchase)
        let claims = await ledger.purchaseRequests(.read)
        XCTAssertTrue(claims.isEmpty)
    }
}

// MARK: - Deliveries on another device

extension PurchaseRecoveryTests {
    private func requestPack(_ ledger: CloudKitCreditLedgerStorage) async throws -> StoreKitModel {
        let store = try StoreKitModel(wallet: CreditWallet(storage: ledger),
                                      defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                                      pendingStore: device)
        await store.loadProducts()
        session.askToBuyEnabled = true
        let result = try await store.purchase(XCTUnwrap(store.products["credits.tier1"]))
        XCTAssertEqual(result, .pending)
        XCTAssertEqual(store.creditBalance, 0)
        return store
    }

    private func approvePack() async throws -> Transaction {
        let request = try XCTUnwrap(session.allTransactions().first(where: \.pendingAskToBuyConfirmation))
        try session.approveAskToBuyTransaction(identifier: request.identifier)
        try await AppStore.sync()
        session.askToBuyEnabled = false
        let queued = await Transaction.unfinished.first { $0.unsafePayloadValue.productID == "credits.tier1" }
        return try XCTUnwrap(queued).payloadValue
    }

    private func otherDevice(sharing database: FakeCreditRecordDatabase) throws -> StoreKitModel {
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        return try makeStore(storage: ledger, pendingStore: PendingPurchaseStore(service: UUID().uuidString))
    }

    func testNewDeviceFindsSharedClaimAfterOneFailedReadBeforeNextPurchase() async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        _ = try await requestPack(ledger)
        let receipt = try await approvePack()
        let other = try otherDevice(sharing: database)
        await database.setBeforeRead { name in
            guard name == "purchaseRequests" else { return }
            await database.setBeforeRead(nil)
            throw CKError(.networkFailure)
        }
        await other.refreshEntitlements()
        try await waitForFinish(receipt)
        XCTAssertEqual(other.creditBalance, 500)
        let claims = try await ledger.purchaseRequests(.read)
        XCTAssertTrue(claims.isEmpty)
        await other.loadProducts()
        let pack = try XCTUnwrap(other.products[receipt.productID])
        XCTAssertTrue(other.canPurchase(pack))
        let result = try await other.purchase(pack)
        XCTAssertEqual(result, .purchased)
        XCTAssertEqual(other.creditBalance, 1000)
        let latest = await Transaction.latest(for: pack.id)
        try await waitForFinish(XCTUnwrap(latest).payloadValue)
    }

    func testNewDevicePollsForUnknownClaimAfterDeliveryDuringOutage() async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        _ = try await requestPack(ledger)
        let receipt = try await approvePack()
        let other = try otherDevice(sharing: database)
        let updates = AsyncStream<VerificationResult<Transaction>>.makeStream()
        defer { updates.continuation.finish() }
        await database.setBeforeRead { name in
            if name == "purchaseRequests" { throw CKError(.networkFailure) }
        }
        other.start(observing: updates.stream)
        await other.refreshEntitlements()
        try await waitForFinish(receipt)
        XCTAssertEqual(other.creditBalance, 500)
        XCTAssertFalse(other.purchaseState.requestsChecked)
        await database.setBeforeRead(nil)
        // No local request, transaction update, unfinished delivery or manual refresh.
        let deadline = ContinuousClock.now + .seconds(6)
        while !other.purchaseState.requestsChecked, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertTrue(other.purchaseState.requestsChecked)
        let claims = try await ledger.purchaseRequests(.read)
        XCTAssertTrue(claims.isEmpty)
        XCTAssertEqual(other.creditBalance, 500)
    }

    func testObserverRechecksBalanceWhenAnotherDeviceFinishesDuringRefresh() async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let source = try await requestPack(ledger)
        let observer = try otherDevice(sharing: database)
        await observer.refreshEntitlements()
        XCTAssertTrue(observer.hasPendingPurchase)
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        let reading = expectation(description: "The observer already read its balance")
        await database.setBeforeRead { name in
            guard name == "purchaseRequests" else { return }
            await database.setBeforeRead(nil)
            reading.fulfill()
            for await _ in gate.stream { break }
        }
        var published = [PurchaseState]()
        let observation = observer.$purchaseState.dropFirst().sink { published.append($0) }
        defer { observation.cancel() }
        let refresh = Task { await observer.refreshEntitlements() }
        await fulfillment(of: [reading], timeout: 5)
        let receipt = try await approvePack()
        await source.refreshEntitlements()
        try await waitForFinish(receipt)
        XCTAssertEqual(source.creditBalance, 500)
        gate.continuation.finish()
        await refresh.value
        XCTAssertEqual(observer.creditBalance, 500)
        XCTAssertEqual(published.count, 1)
        XCTAssertEqual(published.first?.hasHistory, true)
        XCTAssertFalse(observer.hasPendingPurchase)
    }
}

// MARK: - Reversals and checkout writes

extension PurchaseRecoveryTests {
    func testPendingResultCancelsAndRetriesFailedRefundAutomatically() async throws {
        try await checkRefundRetry(askToBuy: true)
    }

    func testSignedResultCancelsAndRetriesFailedRefundAutomatically() async throws {
        try await checkRefundRetry(askToBuy: false)
    }

    private func refundPack(_ receipt: Transaction) async throws {
        let paid = try XCTUnwrap(session.allTransactions().first { !$0.pendingAskToBuyConfirmation })
        try session.refundTransaction(identifier: paid.identifier)
        try await AppStore.sync()
        let latest = await Transaction.latest(for: receipt.productID)
        let refund = try XCTUnwrap(latest).payloadValue
        XCTAssertEqual(refund.id, receipt.id)
        XCTAssertNotNil(refund.revocationDate)
    }

    private func checkRefundRetry(askToBuy: Bool) async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let session = try XCTUnwrap(session)
        session.askToBuyEnabled = askToBuy
        weak var client: StoreKitModel?
        let purchase: StoreKitModel.Purchase = { product, options in
            let receipt: Transaction
            let result: Product.PurchaseResult
            if askToBuy {
                result = try await product.purchase(options: options)
                guard case .pending = result else {
                    XCTFail("Expected approval request")
                    return result
                }
                receipt = try await self.approvePack()
            } else {
                receipt = try await session.buyProduct(identifier: product.id, options: options)
                try await AppStore.sync()
                result = .success(.verified(receipt))
            }
            let store = try XCTUnwrap(client)
            await store.refreshEntitlements()
            try await self.waitForFinish(receipt)
            XCTAssertEqual(store.creditBalance, 500)
            XCTAssertFalse(store.hasPendingPurchase)

            try await self.refundPack(receipt)
            await database.failNextSave()
            return result
        }
        let store = try StoreKitModel(wallet: CreditWallet(storage: ledger),
                                      defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                                      pendingStore: device, purchaseProduct: purchase)
        client = store
        await store.loadProducts()
        let result = try await store.purchase(XCTUnwrap(store.products["credits.tier1"]))
        XCTAssertEqual(result, .cancelled)
        XCTAssertNotNil(store.creditError)
        XCTAssertNil(store.creditBalance)
        XCTAssertTrue(store.purchaseState.hasPendingReversal)

        // No update listener or manual refresh. The retry must survive a
        // temporary gap in StoreKit history after the first save fails.
        if askToBuy { session.clearTransactions() }
        let deadline = ContinuousClock.now + .seconds(6)
        while store.creditError != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertNil(store.creditError)
        XCTAssertEqual(store.creditBalance, 0)
        let wallet = try await ledger.snapshot()
        XCTAssertEqual(wallet.balance, 0)
        XCTAssertFalse(store.hasPendingPurchase)
    }

    func testLatePendingResultCannotRecreateCompletedClaimAfterGrantReadFailure() async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let other = try otherDevice(sharing: database)
        session.askToBuyEnabled = true
        let purchase: StoreKitModel.Purchase = { product, options in
            let result = try await product.purchase(options: options)
            guard case .pending = result else {
                XCTFail("Expected approval request")
                return result
            }
            let receipt = try await self.approvePack()
            await other.refreshEntitlements()
            try await self.waitForFinish(receipt)
            XCTAssertEqual(other.creditBalance, 500)
            let claims = try await ledger.purchaseRequests(.read)
            XCTAssertTrue(claims.isEmpty)
            await database.setBeforeRead { name in
                guard name.hasPrefix("purchase:") else { return }
                await database.setBeforeRead(nil)
                throw CKError(.networkFailure)
            }
            return result
        }
        let store = try StoreKitModel(wallet: CreditWallet(storage: ledger),
                                      defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                                      pendingStore: device, purchaseProduct: purchase)
        await store.loadProducts()
        let pack = try XCTUnwrap(store.products["credits.tier1"])
        _ = try await store.purchase(pack)
        let claims = try await ledger.purchaseRequests(.read)
        XCTAssertTrue(claims.isEmpty)
        let saved = try await device.readJournal()
        XCTAssertTrue(saved.unpublished.isEmpty)
        XCTAssertTrue(other.canPurchase(pack))
        let next = try await other.purchase(pack)
        XCTAssertEqual(next, .purchased)
        XCTAssertEqual(other.creditBalance, 1000)
        await store.refreshEntitlements()
        XCTAssertFalse(store.hasPendingPurchase)
        XCTAssertEqual(store.creditBalance, 1000)
    }

    func testUnsentPhaseUpdateAfterRelaunchCannotRecreateReleasedClaim() async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let store = try StoreKitModel(wallet: CreditWallet(storage: ledger),
                                      defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                                      pendingStore: device, purchaseProduct: { _, _ in
                                          await database.failNextSave(count: 2)
                                          return .pending
                                      })
        await store.loadProducts()
        let result = try await store.purchase(XCTUnwrap(store.products["credits.tier1"]))
        XCTAssertEqual(result, .pending)
        let journal = try await device.readJournal()
        let claimKey = try XCTUnwrap(journal.unpublished.first)
        let request = try XCTUnwrap(journal.pending[claimKey])
        XCTAssertNil(journal.firstClaims)
        _ = try await ledger.purchaseRequests(.release(claimKey, request.id))
        let reopened = try makeStore(storage: ledger, pendingStore: PendingPurchaseStore(service: service))
        await reopened.refreshEntitlements()
        let shared = try await ledger.purchaseRequests(.read)
        XCTAssertTrue(shared.isEmpty)
        let saved = try await device.readJournal()
        XCTAssertTrue(saved.unpublished.isEmpty)
        XCTAssertEqual(saved.pending[claimKey], request)
    }
}

// MARK: - Observing a different product while checking out

extension PurchaseRecoveryTests {
    func testCancellationReconcilesApprovalOfAnotherPack() async throws {
        try await checkRemoteApproval(during: .cancellation)
    }

    func testNewClaimReconcilesApprovalOfAnotherPack() async throws {
        try await checkRemoteApproval(during: .claim)
    }

    func testSignedCheckoutReleaseReconcilesApprovalOfAnotherPack() async throws {
        try await checkRemoteApproval(during: .settlement)
    }

    private enum CheckoutWrite {
        case claim, cancellation, settlement
    }

    private func secondPurchase(_ write: CheckoutWrite, database: FakeCreditRecordDatabase,
                                approve: @escaping @Sendable @MainActor () async throws -> Void)
        throws -> StoreKitModel.Purchase {
        let session = try XCTUnwrap(session)
        return { product, options in
            XCTAssertEqual(product.id, "credits.tier2")
            switch write {
            case .claim: return .userCancelled
            case .cancellation:
                try await approve()
                return .userCancelled
            case .settlement:
                session.askToBuyEnabled = false
                let receipt = try await session.buyProduct(identifier: product.id, options: options)
                try await AppStore.sync()
                // Wait until the wallet and shared requests have been read.
                // The next request access will release the second pack.
                await database.setBeforeRead { name in
                    guard name == "purchaseRequests" else { return }
                    await database.setBeforeRead { lookup in
                        guard lookup == "purchaseRequests" else { return }
                        await database.setBeforeRead(nil)
                        try await approve()
                    }
                }
                return .success(.verified(receipt))
            }
        }
    }

    private func checkRemoteApproval(during write: CheckoutWrite) async throws {
        let database = FakeCreditRecordDatabase()
        let ledger = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let source = try await requestPack(ledger)
        let approve: @Sendable @MainActor () async throws -> Void = {
            let receipt = try await self.approvePack()
            await source.refreshEntitlements()
            try await self.waitForFinish(receipt)
        }
        let purchase = try secondPurchase(write, database: database, approve: approve)
        let storage = CloudKitCreditLedgerStorage(environment: "Xcode", database: database)
        let observer = try StoreKitModel(wallet: CreditWallet(storage: storage),
                                         defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                                         pendingStore: PendingPurchaseStore(service: UUID().uuidString),
                                         purchaseProduct: purchase)
        await observer.loadProducts()
        await observer.refreshEntitlements()
        XCTAssertTrue(observer.isPurchasePending("credits.tier1"))
        let pack = try XCTUnwrap(observer.products["credits.tier2"])
        XCTAssertTrue(observer.canPurchase(pack))
        var completed = [(Int?, Bool?)]()
        let observation = observer.$purchaseState.dropFirst().sink { state in
            if state.pending.phase("credits.tier1") == nil {
                completed.append((observer.creditBalance, state.hasHistory))
            }
        }
        defer { observation.cancel() }
        if write == .claim {
            await database.setBeforeRead { name in
                guard name == "purchaseRequests" else { return }
                await database.setBeforeRead(nil)
                try await approve()
            }
        }
        let result = try await observer.purchase(pack)
        XCTAssertEqual(result, write == .settlement ? .purchased : .cancelled)
        let expected = write == .settlement ? 10500 : 500
        XCTAssertFalse(completed.isEmpty)
        for (balance, history) in completed {
            XCTAssertEqual(balance, expected)
            XCTAssertEqual(history, true)
        }
        XCTAssertEqual(observer.creditBalance, expected)
        XCTAssertFalse(observer.hasPendingPurchase)
        let shared = try await ledger.purchaseRequests(.read)
        XCTAssertTrue(shared.isEmpty)
    }
}
