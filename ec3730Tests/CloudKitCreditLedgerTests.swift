import CloudKit
import XCTest
@testable import ec3730

final class CloudKitCreditLedgerTests: XCTestCase {
    func testReleaseSchemaContractCoversRecordsWrittenByTheApp() async throws {
        struct Contract: Decodable {
            let containerID: String
            let recordTypes: [String: [String: String]]
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "CloudKitCredits", withExtension: "json"))
        let contract = try JSONDecoder().decode(Contract.self, from: Data(contentsOf: url))
        XCTAssertEqual(CloudKitCreditDatabase().container.containerIdentifier, contract.containerID)

        let database = FakeCreditRecordDatabase()
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        _ = try await storage.accountToken()
        _ = try await storage.apply(.grant(id: "purchase:contract-test", amount: 100, revoked: false, date: .now))
        _ = try await storage.apply(.reserve(id: "lookup:contract-test", amount: 1, date: .now))
        _ = try await storage.purchaseRequests(.claim("test.credits.tier1", WalletPurchaseRequest()))
        let writtenSchema = try await database.storedSchema()
        XCTAssertEqual(writtenSchema, contract.recordTypes, "Update the release contract and deploy new fields before publishing")
    }

    func testConcurrentCheckoutsShareOneRequestWithoutChangingWalletOrHistory() async throws {
        let database = FakeCreditRecordDatabase()
        let first = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        let other = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        let claimKey = try await first.accountToken().uuidString + ".credits.tier1"
        let request = WalletPurchaseRequest()
        let competing = WalletPurchaseRequest()
        await database.conflictNextSave()
        async let left = first.purchaseRequests(.claim(claimKey, request))
        async let right = other.purchaseRequests(.claim(claimKey, competing))
        let (firstResult, otherResult) = try await (left, right)
        let winner = try XCTUnwrap(firstResult[claimKey])
        XCTAssertEqual(otherResult[claimKey], winner)
        XCTAssertTrue([request.id, competing.id].contains(winner.id))

        let pending = try await first.purchaseRequests(.pending(claimKey, winner.id))
        XCTAssertEqual(try XCTUnwrap(pending[claimKey]).phase, .awaitingApproval)
        let reopened = try await other.purchaseRequests(.claim(claimKey, WalletPurchaseRequest()))
        XCTAssertEqual(reopened, pending)
        let separate = try await other.purchaseRequests(.claim(claimKey + ".other", WalletPurchaseRequest()))
        XCTAssertEqual(separate.count, 2)
        _ = try await first.purchaseRequests(.release(claimKey, winner.id))

        let next = WalletPurchaseRequest()
        _ = try await other.purchaseRequests(.claim(claimKey, next))
        let stale = try await first.purchaseRequests(.release(claimKey, winner.id))
        XCTAssertEqual(stale[claimKey], next)
        let delayed = try await first.purchaseRequests(.pending(claimKey, winner.id))
        XCTAssertEqual(delayed[claimKey], next)
        let balance = try await first.snapshot()
        let history = try await first.spendingHistory()
        XCTAssertEqual(balance.balance, 0)
        XCTAssertEqual(balance.revision, 0)
        XCTAssertTrue(history.isEmpty)
    }

    func testCheckoutRequiresConfirmedSaveEvenIfTheResponseIsLost() async throws {
        let database = FakeCreditRecordDatabase()
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        let claimKey = try await storage.accountToken().uuidString + ".credits.monthly"
        let request = WalletPurchaseRequest()
        await database.failNextSave()
        do {
            _ = try await storage.purchaseRequests(.claim(claimKey, request))
            XCTFail("A failed write must not authorize a purchase")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .networkConnectionLost)
        }
        await database.dropNextResponse()
        let confirmed = try await storage.purchaseRequests(.claim(claimKey, request))
        XCTAssertEqual(confirmed[claimKey], request)
        await database.dropNextResponse()
        let released = try await storage.purchaseRequests(.release(claimKey, request.id))
        XCTAssertTrue(released.isEmpty)
    }

    func testCancelledAndExpiredClaimsCannotBeRevivedByLateApprovalCallbacks() {
        let request = WalletPurchaseRequest()
        let claimKey = "wallet.credits.monthly"
        let claim = PurchaseRequestUpdate.claim(claimKey, request).applying(to: [:])
        let pending = PurchaseRequestUpdate.pending(claimKey, request.id)
        let cancelled = PurchaseRequestUpdate.release(claimKey, request.id).applying(to: claim)
        XCTAssertTrue(pending.applying(to: cancelled).isEmpty)
        let approval = pending.applying(to: claim)
        let afterSheet = request.start.addingTimeInterval(601)
        XCTAssertTrue(PurchaseRequestUpdate.read.applying(to: claim, at: afterSheet).isEmpty)
        XCTAssertEqual(PurchaseRequestUpdate.read.applying(to: approval, at: afterSheet), approval)
        let deadline = request.start.addingTimeInterval(86400)
        XCTAssertTrue(PurchaseRequestUpdate.read.applying(to: approval, at: deadline).isEmpty)
        XCTAssertTrue(pending.applying(to: approval, at: deadline).isEmpty)
    }

    func testOnlyAnExistingUnrevokedGrantCanConfirmAnAnnualPurchase() async throws {
        let database = FakeCreditRecordDatabase()
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        let id = "subscription:42:0"
        let beforePurchase = try await storage.hasGrant(id: id)
        XCTAssertFalse(beforePurchase)
        let purchase = CreditLedgerMutation.grant(id: id, amount: 12000, revoked: false, date: .now)
        let grant = try await storage.apply(purchase)
        XCTAssertTrue(grant.changed)
        let reopened = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        let duplicate = try await reopened.apply(purchase)
        XCTAssertFalse(duplicate.changed)
        XCTAssertEqual(duplicate.revision, grant.revision)
        let afterPurchase = try await reopened.hasGrant(id: id)
        XCTAssertTrue(afterPurchase)
        _ = try await storage.apply(.grant(id: id, amount: 12000, revoked: true, date: .now))
        let afterRefund = try await reopened.hasGrant(id: id)
        XCTAssertFalse(afterRefund)
    }

    func testCloudKitDiagnosticsIncludeNestedCodesWithoutPrivateErrorDetails() {
        let error = CKError(.partialFailure, userInfo: [
            NSLocalizedDescriptionKey: "private account and purchase data",
            CKPartialErrorsByItemIDKey: [
                CKRecord.ID(recordName: "private-purchase-id"): CKError(.invalidArguments),
                CKRecord.ID(recordName: "private-wallet-id"): CKError(.batchRequestFailed),
            ],
        ])
        XCTAssertEqual(CreditError.diagnosticCodeSummary(for: error), "CKError codes: 2, 12, 22")
        XCTAssertEqual(CreditError.diagnosticCodeSummary(for: URLError(.networkConnectionLost)), "URLError code: -1005")
        XCTAssertEqual(CreditError.diagnosticCodeSummary(for: NSError(domain: "private-domain", code: 1)), "Unclassified error")
    }

    func testMissingRecordCanBeWrappedInPartialFailure() {
        let id = CKRecord.ID(recordName: "wallet")
        let missing = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [id: CKError(.unknownItem)]])
        XCTAssertTrue(CloudKitCreditDatabase.isMissingRecord(missing, id: id))
        XCTAssertTrue(CloudKitCreditDatabase.isMissingRecord(CKError(.unknownItem), id: id))

        let other = CKRecord.ID(recordName: "another-wallet")
        XCTAssertFalse(CloudKitCreditDatabase.isMissingRecord(missing, id: other))
        for code in [CKError.Code.invalidArguments, .permissionFailure, .zoneNotFound, .networkFailure] {
            let failure = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [id: CKError(code)]])
            XCTAssertFalse(CloudKitCreditDatabase.isMissingRecord(failure, id: id))
        }
        let mixed = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [
            id: CKError(.unknownItem), other: CKError(.permissionFailure),
        ]])
        XCTAssertFalse(CloudKitCreditDatabase.isMissingRecord(mixed, id: id))
    }

    func testPartialFailuresDescribeUnderlyingCauseWithoutBlamingICloudSignIn() {
        let wallet = CKRecord.ID(recordName: "wallet")
        let entry = CKRecord.ID(recordName: "purchase:1")
        let schemaFailure = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [
            wallet: CKError(.invalidArguments), entry: CKError(.batchRequestFailed),
        ]])
        let message = CreditError.message(for: schemaFailure)
        XCTAssertEqual(message, CreditError.message(for: CKError(.invalidArguments)))
        XCTAssertFalse(message.contains("CKErrorDomain"))
        XCTAssertFalse(message.contains("Sign in"))
        XCTAssertTrue(message.contains("don’t need to buy"))

        for code in [CKError.Code.notAuthenticated, .networkFailure, .accountTemporarilyUnavailable] {
            let nested = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [
                wallet: CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [wallet: CKError(code)]]),
                entry: CKError(.batchRequestFailed),
            ]])
            XCTAssertEqual(CreditError.message(for: nested), CreditError.message(for: CKError(code)))
            XCTAssertNotEqual(CreditError.message(for: nested), message)
        }
    }

    func testFullLookupCanReserveAllParallelToolsWithoutLocalContentionFailures() async throws {
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: FakeCreditRecordDatabase())
        _ = try await storage.apply(.grant(id: "purchase:1", amount: 10000, revoked: false, date: .now))
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (id, cost) in CreditCatalog.serviceCharges {
                group.addTask { _ = try await storage.apply(.reserve(id: "lookup:" + id, amount: cost, date: .now)) }
            }
            try await group.waitForAll()
        }
        let snapshot = try await storage.snapshot()
        XCTAssertEqual(snapshot.balance, 10000 - CreditCatalog.serviceCharges.values.reduce(0, +))
    }

    func testTwoDevicesCannotReserveTheSameCredits() async throws {
        let database = FakeCreditRecordDatabase()
        let first = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        let second = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        _ = try await first.apply(.grant(id: "purchase:1", amount: 100, revoked: false, date: .now))
        let successes = await withTaskGroup(of: Bool.self) { group in
            for (index, storage) in [first, second].enumerated() {
                group.addTask {
                    do {
                        _ = try await storage.apply(.reserve(id: "lookup:\(index)", amount: 60, date: .now))
                        return true
                    } catch { return false }
                }
            }
            var count = 0
            for await success in group where success { count += 1 }
            return count
        }
        XCTAssertEqual(successes, 1)
        let snapshot = try await second.snapshot()
        XCTAssertEqual(snapshot.balance, 40)
    }

    func testRetryAfterLostSaveResponseDoesNotGrantTwice() async throws {
        let database = FakeCreditRecordDatabase()
        let first = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        let second = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        await database.dropNextResponse()
        let mutation = CreditLedgerMutation.grant(id: "purchase:1", amount: 500, revoked: false, date: .now)
        do {
            _ = try await first.apply(mutation)
            XCTFail("The simulated response should be lost after the server commits")
        } catch let error as URLError { XCTAssertEqual(error.code, .networkConnectionLost) }
        let retried = try await second.apply(mutation)
        XCTAssertEqual(retried.balance, 500)
        XCTAssertEqual(retried.revision, 1)
    }

    @MainActor
    func testLostReservationResponseReleasesUnusedCredits() async throws {
        let database = FakeCreditRecordDatabase()
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        _ = try await storage.apply(.grant(id: "purchase:1", amount: 100, revoked: false, date: .now))
        let wallet = CreditWallet(storage: storage)
        await wallet.refresh()
        await database.dropNextResponse()
        var requested = false

        do {
            _ = try await wallet.perform(id: "lookup:1", cost: 60) {
                requested = true
                return Data("{}".utf8)
            }
            XCTFail("Expected the lost reservation confirmation to fail the lookup")
        } catch let error as URLError { XCTAssertEqual(error.code, .networkConnectionLost) }

        XCTAssertFalse(requested)
        let receipt = try await storage.apply(.release(id: "lookup:1"))
        XCTAssertEqual(receipt.entry.kind, .released)
        XCTAssertEqual(receipt.balance, 100)
        XCTAssertEqual(wallet.balance, 100)
    }

    @MainActor
    func testLostCommitResponseDeliversPaidResultWithoutChargingTwice() async throws {
        let database = FakeCreditRecordDatabase()
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        _ = try await storage.apply(.grant(id: "purchase:1", amount: 100, revoked: false, date: .now))
        let wallet = CreditWallet(storage: storage)
        await wallet.refresh()
        let expected = Data("valid provider result".utf8)
        var requests = 0

        let result = try await wallet.perform(id: "lookup:1", cost: 60) {
            requests += 1
            await database.dropNextResponse()
            return expected
        }

        XCTAssertEqual(result, expected)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(wallet.balance, 40)
        let retried = try await storage.apply(.commit(id: "lookup:1"))
        XCTAssertEqual(retried.entry.kind, .spent)
        XCTAssertEqual(retried.balance, 40)
        XCTAssertEqual(retried.revision, 3)
    }

    @MainActor
    func testFailedReservationBeforeSavingPreservesBalanceAndSkipsProvider() async throws {
        let database = FakeCreditRecordDatabase()
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        _ = try await storage.apply(.grant(id: "purchase:1", amount: 100, revoked: false, date: .now))
        let wallet = CreditWallet(storage: storage)
        await wallet.refresh()
        await database.failNextSave()
        var requested = false

        do {
            _ = try await wallet.perform(id: "lookup:1", cost: 60) {
                requested = true
                return Data("{}".utf8)
            }
            XCTFail("Expected the reservation save to fail")
        } catch let error as URLError { XCTAssertEqual(error.code, .networkConnectionLost) }

        XCTAssertFalse(requested)
        let snapshot = try await storage.snapshot()
        XCTAssertEqual(snapshot.balance, 100)
        XCTAssertEqual(wallet.balance, 100)
    }

    @MainActor
    func testFailedCommitBeforeSavingReleasesCreditsAndPropagatesError() async throws {
        let database = FakeCreditRecordDatabase()
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        _ = try await storage.apply(.grant(id: "purchase:1", amount: 100, revoked: false, date: .now))
        let wallet = CreditWallet(storage: storage)
        await wallet.refresh()
        var requests = 0

        do {
            _ = try await wallet.perform(id: "lookup:1", cost: 60) {
                requests += 1
                await database.failNextSave()
                return Data("valid provider result".utf8)
            }
            XCTFail("A result must not be delivered when its debit did not commit")
        } catch let error as URLError { XCTAssertEqual(error.code, .networkConnectionLost) }

        XCTAssertEqual(requests, 1)
        let receipt = try await storage.apply(.release(id: "lookup:1"))
        XCTAssertEqual(receipt.entry.kind, .released)
        XCTAssertEqual(receipt.balance, 100)
        XCTAssertEqual(wallet.balance, 100)
    }

    func testAtomicPartialConflictRetriesEvenWhenOtherRecordsHaveBatchFailures() async throws {
        let database = FakeCreditRecordDatabase()
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        _ = try await storage.apply(.grant(id: "purchase:1", amount: 500, revoked: false, date: .now))
        await database.conflictNextSave()
        let result = try await storage.apply(.reserve(id: "lookup:1", amount: 60, date: .now))
        XCTAssertEqual(result.balance, 440)
        XCTAssertEqual(result.revision, 2)
    }

    func testDevicesSharePurchaseTokenAndEnvironmentsHaveSeparateBalances() async throws {
        let database = FakeCreditRecordDatabase()
        let first = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        let second = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        let production = CloudKitCreditLedgerStorage(environment: "Production", database: database)
        async let firstToken = first.accountToken()
        async let secondToken = second.accountToken()
        let tokens = try await (firstToken, secondToken)
        XCTAssertEqual(tokens.0, tokens.1)
        _ = try await first.apply(.grant(id: "purchase:1", amount: 500, revoked: false, date: .now))
        let snapshot = try await production.snapshot()
        XCTAssertEqual(snapshot.balance, 0)
        let productionToken = try await production.accountToken()
        XCTAssertNotEqual(tokens.0, productionToken)
    }

    func testAccountChangeRejectsAnInFlightWallet() async throws {
        let database = FakeCreditRecordDatabase()
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        _ = try await storage.accountToken()
        await database.changeAccount()
        do {
            _ = try await storage.apply(.grant(id: "purchase:1", amount: 500, revoked: false, date: .now))
            XCTFail("An old wallet must not write into the new iCloud account")
        } catch { XCTAssertEqual(error as? CreditError, .accountChanged) }
    }

    func testAbandonedReservationIsReturnedAndCannotBeCommittedLater() async throws {
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: FakeCreditRecordDatabase())
        _ = try await storage.apply(.grant(id: "purchase:1", amount: 500, revoked: false, date: .now))
        _ = try await storage.apply(.reserve(id: "lookup:1", amount: 60, date: Date().addingTimeInterval(-1300)))
        let snapshot = try await storage.snapshot()
        XCTAssertEqual(snapshot.balance, 500)
        do {
            _ = try await storage.apply(.commit(id: "lookup:1"))
            XCTFail("An abandoned lookup cannot spend returned credits")
        } catch { XCTAssertEqual(error as? CreditError, .operationClosed) }
    }
}

extension CloudKitCreditLedgerTests {
    func testSpendingHistorySharesCommittedChargesAcrossDevicesAndKeepsLegacyAttributionUnknown() async throws {
        let database = FakeCreditRecordDatabase()
        let first = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        let second = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        _ = try await first.apply(.grant(id: "grant", amount: 1000, revoked: false, date: .now))
        _ = try await first.apply(.reserve(id: "paid", amount: 60, date: .now, serviceID: "1"))
        _ = try await first.apply(.commit(id: "paid"))
        _ = try await first.apply(.reserve(id: "released", amount: 60, date: .now, serviceID: "1"))
        _ = try await first.apply(.release(id: "released"))
        _ = try await first.apply(.reserve(id: "pending", amount: 60, date: .now, serviceID: "1"))
        let history = try await second.spendingHistory()
        XCTAssertEqual(history.map(\.id), ["paid"])
        XCTAssertEqual(history.first?.serviceID, "1")
        _ = try await first.apply(.commit(id: "paid"))
        _ = try await first.apply(.reserve(id: "legacy", amount: 7, date: .now))
        _ = try await first.apply(.commit(id: "legacy"))
        let updated = try await second.spendingHistory()
        XCTAssertEqual(updated.count, 2)
        XCTAssertEqual(updated.reduce(0) { $0 + $1.amount }, 67)
        XCTAssertNil(updated.first { $0.id == "legacy" }?.serviceID)
    }

    func testHistoryReadRecoversFromExpiredCursorButReportsOutagesAndAccountChanges() async throws {
        let database = FakeCreditRecordDatabase()
        let storage = CloudKitCreditLedgerStorage(environment: "Sandbox", database: database)
        await database.failNextHistory(CKError(.changeTokenExpired))
        let recovered = try await storage.spendingHistory()
        XCTAssertTrue(recovered.isEmpty)
        await database.failNextHistory(CKError(.networkUnavailable))
        do { _ = try await storage.spendingHistory(); XCTFail("A failed sync must not return an empty success") } catch {}
        await database.changeAccount()
        do { _ = try await storage.spendingHistory(); XCTFail("Never return another account's usage") } catch { XCTAssertEqual(error as? CreditError, .accountChanged) }
    }
}

/// Models atomic saves and optimistic concurrency without a live iCloud account.
actor FakeCreditRecordDatabase: CreditRecordDatabase {
    private var records = [CKRecord.ID: CKRecord]()
    private var versions = [CKRecord.ID: Int]()
    private var readVersions = [ObjectIdentifier: Int]()
    private var account = CKRecord.ID(recordName: "first-account")
    private var shouldDropResponse = false
    private var failedSavesRemaining = 0
    private var shouldConflict = false
    private var historyError: CKError?
    private var beforeRead: (@Sendable (String) async throws -> Void)?

    func setBeforeRead(_ hook: (@Sendable (String) async throws -> Void)?) {
        beforeRead = hook
    }

    func failNextHistory(_ error: CKError) {
        historyError = error
    }

    func changes(in zone: CKRecordZone.ID, since _: CKServerChangeToken?) async throws -> CreditRecordChanges {
        if let error = historyError { historyError = nil; throw error }
        return CreditRecordChanges(records: records.values.filter { $0.recordID.zoneID == zone }.map(clone), token: nil)
    }

    func accountID() async throws -> CKRecord.ID {
        account
    }

    func changeAccount() {
        account = CKRecord.ID(recordName: "second-account")
    }

    func ensureZone(_: CKRecordZone.ID) async throws {}
    func dropNextResponse() { shouldDropResponse = true }
    func failNextSave(count: Int = 1) { failedSavesRemaining = count }
    func conflictNextSave() { shouldConflict = true }

    func storedSchema() throws -> [String: [String: String]] {
        var schema = [String: [String: String]]()
        for record in records.values {
            for key in record.allKeys() {
                let type: String
                switch record[key] {
                case is String: type = "STRING"
                case is Data: type = "BYTES"
                case let number as NSNumber:
                    type = ["d", "f"].contains(String(cString: number.objCType)) ? "DOUBLE" : "INT64"
                default: throw CreditError.invalidOperation
                }
                schema[record.recordType, default: [:]][key] = type
            }
        }
        return schema
    }

    func record(_ id: CKRecord.ID) async throws -> CKRecord? {
        try await beforeRead?(id.recordName)
        guard let saved = records[id] else { return nil }
        let copy = clone(saved)
        readVersions[ObjectIdentifier(copy)] = versions[id]
        return copy
    }

    func saveAtomically(_ batch: [CKRecord]) async throws {
        if failedSavesRemaining > 0 {
            failedSavesRemaining -= 1
            throw URLError(.networkConnectionLost)
        }
        if shouldConflict {
            shouldConflict = false
            let failures = Dictionary(uniqueKeysWithValues: batch.enumerated().map { index, record in
                (record.recordID, Result<CKRecord, Error>.failure(CKError(index == 0 ? .serverRecordChanged : .batchRequestFailed)))
            })
            try CloudKitCreditDatabase.validateSaveResults(failures)
        }
        for record in batch {
            if records[record.recordID] != nil,
               readVersions[ObjectIdentifier(record)] != versions[record.recordID] {
                throw CKError(.serverRecordChanged)
            }
        }
        for record in batch {
            records[record.recordID] = clone(record)
            versions[record.recordID, default: 0] += 1
        }
        if shouldDropResponse {
            shouldDropResponse = false
            throw URLError(.networkConnectionLost)
        }
    }

    private func clone(_ record: CKRecord) -> CKRecord {
        let copy = CKRecord(recordType: record.recordType, recordID: record.recordID)
        for key in record.allKeys() { copy[key] = record[key] }
        return copy
    }
}
