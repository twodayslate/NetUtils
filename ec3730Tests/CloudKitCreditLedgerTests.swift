import CloudKit
import XCTest
@testable import ec3730

final class CloudKitCreditLedgerTests: XCTestCase {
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
        XCTAssertEqual(snapshot.balance, 8036)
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
private actor FakeCreditRecordDatabase: CreditRecordDatabase {
    private var records = [CKRecord.ID: CKRecord]()
    private var versions = [CKRecord.ID: Int]()
    private var readVersions = [ObjectIdentifier: Int]()
    private var account = CKRecord.ID(recordName: "first-account")
    private var shouldDropResponse = false
    private var shouldFailSave = false
    private var shouldConflict = false
    private var historyError: CKError?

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
    func failNextSave() { shouldFailSave = true }
    func conflictNextSave() { shouldConflict = true }

    func record(_ id: CKRecord.ID) async throws -> CKRecord? {
        guard let saved = records[id] else { return nil }
        let copy = clone(saved)
        readVersions[ObjectIdentifier(copy)] = versions[id]
        return copy
    }

    func saveAtomically(_ batch: [CKRecord]) async throws {
        if shouldFailSave {
            shouldFailSave = false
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
