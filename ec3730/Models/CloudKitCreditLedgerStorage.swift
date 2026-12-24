import CloudKit
import Foundation

struct CreditRecordChanges {
    var records: [CKRecord]
    var deletedIDs: [CKRecord.ID] = []
    var token: CKServerChangeToken?
    var moreComing = false
}

protocol CreditRecordDatabase {
    func accountID() async throws -> CKRecord.ID
    func ensureZone(_ id: CKRecordZone.ID) async throws
    func record(_ id: CKRecord.ID) async throws -> CKRecord?
    func saveAtomically(_ records: [CKRecord]) async throws
    func changes(in zone: CKRecordZone.ID, since token: CKServerChangeToken?) async throws -> CreditRecordChanges
}

extension CreditRecordDatabase {
    func changes(in _: CKRecordZone.ID, since _: CKServerChangeToken?) async throws -> CreditRecordChanges {
        throw CreditError.unavailable
    }
}

struct CloudKitCreditDatabase: CreditRecordDatabase {
    let container = CKContainer(identifier: "iCloud.com.twodayslate.netutils")

    func accountID() async throws -> CKRecord.ID {
        guard try await container.accountStatus() == .available else { throw CreditError.unavailable }
        return try await container.userRecordID()
    }

    func ensureZone(_ id: CKRecordZone.ID) async throws {
        _ = try await container.privateCloudDatabase.save(CKRecordZone(zoneID: id))
    }

    func record(_ id: CKRecord.ID) async throws -> CKRecord? {
        do { return try await container.privateCloudDatabase.record(for: id) } catch let error as CKError where error.code == .unknownItem { return nil }
    }

    func saveAtomically(_ records: [CKRecord]) async throws {
        let result = try await container.privateCloudDatabase.modifyRecords(saving: records, deleting: [],
                                                                            savePolicy: .ifServerRecordUnchanged, atomically: true)
        try Self.validateSaveResults(result.saveResults)
    }

    func changes(in zone: CKRecordZone.ID, since token: CKServerChangeToken?) async throws -> CreditRecordChanges {
        let page = try await container.privateCloudDatabase.recordZoneChanges(inZoneWith: zone, since: token,
                                                                              desiredKeys: ["payload"], resultsLimit: 200)
        let records = try page.modificationResultsByID.values.map { try $0.get().record }
        return CreditRecordChanges(records: records, deletedIDs: page.deletions.map(\.recordID),
                                   token: page.changeToken, moreComing: page.moreComing)
    }

    static func validateSaveResults(_ results: [CKRecord.ID: Result<CKRecord, Error>]) throws {
        var failures = [AnyHashable: Error]()
        for (id, result) in results {
            if case let .failure(error) = result { failures[id] = error }
        }
        // An atomic conflict also returns batchRequestFailed for innocent records.
        // Preserve every error so retries don't depend on dictionary iteration order.
        if !failures.isEmpty { throw CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: failures]) }
    }
}

/// A private custom zone supports compare-and-swap of the wallet and an individual
/// receipt in one atomic operation. KVS last-writer-wins merging cannot do this.
actor CloudKitCreditLedgerStorage: CreditLedgerStorage {
    private let database: CreditRecordDatabase
    private let zoneID: CKRecordZone.ID
    private let walletID: CKRecord.ID
    private var boundAccount: CKRecord.ID?
    private var prepared = false
    private var writeTask: Task<CreditLedgerResult, Error>?
    private var historyTask: Task<[CreditLedgerEntry], Error>?
    private var history = [String: CreditLedgerEntry]()
    private var historyToken: CKServerChangeToken?

    init(environment: String, database: CreditRecordDatabase = CloudKitCreditDatabase()) {
        self.database = database
        zoneID = CKRecordZone.ID(zoneName: "NetUtilsCredits-" + environment)
        walletID = CKRecord.ID(recordName: "wallet", zoneID: zoneID)
    }

    func accountToken() async throws -> UUID {
        try await prepare()
        for _ in 0 ..< 8 {
            let wallet = try await loadWallet()
            if let value = wallet["accountToken"] as? String, let token = UUID(uuidString: value) { return token }
            let token = UUID()
            wallet["accountToken"] = token.uuidString as CKRecordValue
            do {
                try await save([wallet])
                return token
            } catch {
                guard Self.isConflict(error) else { throw error }
            }
        }
        throw CreditError.unavailable
    }

    func snapshot() async throws -> CreditBalanceSnapshot {
        try await prepare()
        let wallet = try await loadWallet()
        // A process can exit between reserving and receiving a result. Return abandoned
        // reservations after 20 minutes; successful operations have already removed theirs.
        let pending = try reservations(in: wallet)
        for entry in pending.values where entry.createdAt < Date().addingTimeInterval(-1200) {
            _ = try await apply(.release(id: entry.id))
        }
        let current = try await loadWallet()
        return CreditBalanceSnapshot(balance: current["balance"] as? Int ?? 0, revision: current["revision"] as? Int ?? 0)
    }

    func apply(_ mutation: CreditLedgerMutation) async throws -> CreditLedgerResult {
        // The actor is reentrant while CloudKit is awaited. Queue local writes so a
        // full lookup's parallel tools don't consume their conflict retries competing
        // with each other. Other devices still coordinate through the server CAS.
        let previous = writeTask
        let task = Task {
            _ = try? await previous?.value
            return try await applyMutation(mutation)
        }
        writeTask = task
        return try await task.value
    }

    func spendingHistory() async throws -> [CreditLedgerEntry] {
        // Serialize incremental reads as well: a refresh queued by a new charge
        // must read changes after any earlier refresh's cursor.
        let previous = historyTask
        let task = Task {
            _ = try? await previous?.value
            return try await loadHistory()
        }
        historyTask = task
        return try await task.value
    }

    private func loadHistory() async throws -> [CreditLedgerEntry] {
        try await prepare()
        for attempt in 0 ..< 2 {
            var entries = history
            var token = historyToken
            do {
                var moreComing: Bool
                repeat {
                    let page = try await database.changes(in: zoneID, since: token)
                    try await prepare()
                    for id in page.deletedIDs {
                        entries.removeValue(forKey: id.recordName)
                    }
                    for record in page.records where record.recordType == "NetUtilsCreditEntry" {
                        guard let payload = record["payload"] as? Data else { throw CreditError.invalidOperation }
                        let entry = try JSONDecoder().decode(CreditLedgerEntry.self, from: payload)
                        guard entry.id == record.recordID.recordName else { throw CreditError.invalidOperation }
                        entries[entry.id] = entry
                    }
                    token = page.token
                    moreComing = page.moreComing
                    if moreComing, token == nil { throw CreditError.invalidOperation }
                } while moreComing
                // Publish the cursor and receipts only after every page succeeds.
                history = entries
                historyToken = token
                return entries.values.filter { $0.kind == .spent }
            } catch let error as CKError where error.code == .changeTokenExpired && attempt == 0 {
                history = [:]
                historyToken = nil
            }
        }
        throw CreditError.unavailable
    }

    private func applyMutation(_ mutation: CreditLedgerMutation) async throws -> CreditLedgerResult {
        try await prepare()
        let entryID = CKRecord.ID(recordName: mutation.id, zoneID: zoneID)
        for _ in 0 ..< 8 {
            let wallet = try await loadWallet()
            let record = try await fetch(entryID)
            let old = try record.map { record -> CreditLedgerEntry in
                guard let data = record["payload"] as? Data else { throw CreditError.invalidOperation }
                return try JSONDecoder().decode(CreditLedgerEntry.self, from: data)
            }
            let new = try mutation.entry(replacing: old)
            let current = wallet["balance"] as? Int ?? 0
            let revision = wallet["revision"] as? Int ?? 0
            if new == old { return CreditLedgerResult(balance: current, entry: new, revision: revision) }
            let balance = try mutation.updatedBalance(current, old: old, new: new)
            wallet["balance"] = balance as CKRecordValue
            wallet["revision"] = (revision + 1) as CKRecordValue
            var pending = try reservations(in: wallet)
            if new.kind == .reservation { pending[new.id] = new } else { pending.removeValue(forKey: new.id) }
            wallet["reservations"] = try JSONEncoder().encode(pending) as CKRecordValue
            let updated = record ?? CKRecord(recordType: "NetUtilsCreditEntry", recordID: entryID)
            updated["payload"] = try JSONEncoder().encode(new) as CKRecordValue
            do {
                try await save([wallet, updated])
                return CreditLedgerResult(balance: balance, entry: new, revision: revision + 1)
            } catch {
                // Re-read both records after a conflict. A duplicate or an uncertain previous
                // response then resolves to the receipt already saved by this or another device.
                guard Self.isConflict(error) else { throw error }
            }
        }
        throw CreditError.unavailable
    }

    private func prepare() async throws {
        let account = try await database.accountID()
        if let boundAccount, boundAccount != account { throw CreditError.accountChanged }
        boundAccount = account
        if !prepared {
            try await database.ensureZone(zoneID)
            prepared = true
        }
    }

    private func loadWallet() async throws -> CKRecord {
        if let wallet = try await fetch(walletID) { return wallet }
        let wallet = CKRecord(recordType: "NetUtilsCreditWallet", recordID: walletID)
        wallet["balance"] = 0 as CKRecordValue
        return wallet
    }

    private func fetch(_ id: CKRecord.ID) async throws -> CKRecord? {
        try await database.record(id)
    }

    private func reservations(in wallet: CKRecord) throws -> [String: CreditLedgerEntry] {
        guard let data = wallet["reservations"] as? Data else { return [:] }
        return try JSONDecoder().decode([String: CreditLedgerEntry].self, from: data)
    }

    private func save(_ records: [CKRecord]) async throws {
        // Recheck before committing: never write an in-flight operation into a different account.
        try await prepare()
        try await database.saveAtomically(records)
    }

    private static func isConflict(_ error: Error) -> Bool {
        guard let error = error as? CKError else { return false }
        if error.code == .serverRecordChanged { return true }
        return error.partialErrorsByItemID?.values.contains(where: isConflict) ?? false
    }
}
