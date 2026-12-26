import CoreData
import XCTest
@testable import ec3730

final class HostQueryComparisonTests: XCTestCase {
    func testNestedFieldsShowBothValuesAndMissingFields() throws {
        let comparison = compare(
            #"{"owner":{"name":"Alice","email":null},"removed":true}"#,
            #"{"owner":{"name":"Bob"},"added":42}"#
        )
        let fields = try XCTUnwrap(comparison.services.first).fields
        XCTAssertEqual(fields.map(\.path), [["added"], ["owner", "email"], ["owner", "name"], ["removed"]])
        XCTAssertNil(fields[0].earlier)
        XCTAssertEqual(fields[0].later, "42")
        XCTAssertEqual(fields[1].earlier, "null")
        XCTAssertNil(fields[1].later)
        XCTAssertEqual(fields[2].earlier, #""Alice""#)
        XCTAssertEqual(fields[2].later, #""Bob""#)
        XCTAssertNil(fields[3].later)
    }

    func testJSONFormattingAndObjectKeyOrderDoNotCountAsChanges() {
        let comparison = compare(
            #"{"items":[{"address":"192.0.2.1","type":"A"}],"owner":{"a":1,"b":2}}"#,
            """
            { "owner": { "b": 2, "a": 1 }, "items": [{ "type": "A", "address": "192.0.2.1" }] }
            """
        )
        XCTAssertEqual(comparison.changedServiceCount, 0)
        XCTAssertTrue(comparison.services[0].fields.isEmpty)
    }

    func testBooleanNumberNullAndEmptyValuesRemainDistinct() {
        for (earlier, later) in [("true", "1"), ("false", "0"), ("null", #""""#), ("{}", "[]")] {
            let comparison = compare(earlier, later)
            XCTAssertEqual(comparison.changedServiceCount, 1, "\(earlier) should differ from \(later)")
            XCTAssertEqual(comparison.services[0].fields[0].path, [])
        }
    }

    func testArraysShowTheWholeBeforeAndAfterIncludingOrderChanges() throws {
        let comparison = compare(#"["192.0.2.1","192.0.2.2"]"#, #"["192.0.2.2","192.0.2.1","192.0.2.3"]"#)
        let fields = try XCTUnwrap(comparison.services.first).fields
        XCTAssertEqual(fields.count, 1)
        XCTAssertEqual(fields[0].path, [])
        XCTAssertTrue(try XCTUnwrap(fields[0].earlier).contains("192.0.2.1"))
        XCTAssertFalse(try XCTUnwrap(fields[0].earlier).contains("192.0.2.3"))
        XCTAssertTrue(try XCTUnwrap(fields[0].later).contains("192.0.2.3"))
    }

    func testMissingServicesAreDistinguishedFromChangedResults() {
        let comparison = HostQueryComparison(
            earlier: ["DNS": Data("[]".utf8), "WHOIS": Data("{}".utf8)],
            later: ["DNS": Data("[]".utf8), "Reputation": Data("{}".utf8)]
        )
        XCTAssertEqual(comparison.services.map(\.service), ["DNS", "Reputation", "WHOIS"])
        XCTAssertEqual(comparison.services.map(\.availability), [.both, .laterOnly, .earlierOnly])
        XCTAssertEqual(comparison.changedServiceCount, 2)
        XCTAssertNil(comparison.services[1].fields[0].earlier)
        XCTAssertNil(comparison.services[2].fields[0].later)
        XCTAssertTrue(HostQueryComparison(earlier: [:], later: [:]).services.isEmpty)
    }

    func testUnexpectedStoredDataStillShowsChanges() throws {
        XCTAssertEqual(compare("old text", "new text").services[0].fields[0].earlier, "old text")
        let comparison = HostQueryComparison(earlier: ["DNS": Data([0xFF])], later: ["DNS": Data([0xFE])])
        let field = try XCTUnwrap(comparison.services.first?.fields.first)
        XCTAssertNotEqual(field.earlier, field.later)
        XCTAssertEqual(compare("invalid JSON", "invalid JSON").changedServiceCount, 0)
    }

    func testFieldIdentitiesHandlePunctuationAndEmptyKeys() {
        let comparison = compare(#"{"a/b":1,"a":{"b":1},"~":1,"":1}"#,
                                 #"{"a/b":2,"a":{"b":2},"~":2,"":2}"#)
        let fields = comparison.services[0].fields
        XCTAssertEqual(Set(fields.map(\.id)).count, 4)
        XCTAssertEqual(Set(fields.map(\.field)).count, 4)
    }

    private func compare(_ earlier: String, _ later: String) -> HostQueryComparison {
        HostQueryComparison(earlier: ["DNS": Data(earlier.utf8)], later: ["DNS": Data(later.utf8)])
    }
}

@MainActor
final class HostQueryHistoryTests: XCTestCase {
    func testResolverDeadlineShowsTimeoutOnTheCardAndInHistory() async throws {
        let result: Error? = await withCheckedContinuation { continuation in
            DNSResolver.resolve(host: "example.com", timeout: 0) { error, _ in
                continuation.resume(returning: error)
            }
        }
        let error = try XCTUnwrap(result)
        let address = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        let lookup = LocalDnsModel()
        lookup.recordFailure(error, for: address)
        XCTAssertEqual(lookup.failureMessage, HostLookupFailure.timeout.errorDescription)

        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let group = try XCTUnwrap(HostDataGroup(context: context, url: address, sections: [lookup]))
        try context.save()
        let identifier = group.objectID
        context.reset()
        let restored = try XCTUnwrap(context.existingObject(with: identifier) as? HostDataGroup)
        let saved = try XCTUnwrap(restored.results.first)
        XCTAssertEqual(saved.failure, .timeout)
        let card = try XCTUnwrap(HostSectionModel.configure(with: saved, group: restored))
        XCTAssertEqual(card.failureMessage, lookup.failureMessage)
    }

    func testFailedToolsSurviveReloadWithoutSavingProviderDetailsOrStaleResults() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        let parser = UrlParsedModel()
        _ = try parser.configure(url: url)
        let dns = LocalDnsModel()
        _ = try dns.configure(addresses: ["192.0.2.1"])
        let success = try XCTUnwrap(HostDataGroup(context: context, url: url, sections: [parser, dns]))
        XCTAssertEqual(success.resultCounts?.successes, 2)
        XCTAssertEqual(success.resultCounts?.failed, 0)
        let previous = success.savedQueryResults
        dns.recordFailure(URLError(.timedOut), for: url)
        let mixed = try XCTUnwrap(HostDataGroup(context: context, url: url, sections: [parser, dns]))
        parser.recordFailure(NSError(domain: "provider", code: 1, userInfo: [NSLocalizedDescriptionKey: "private token"]), for: url)
        let failed = try XCTUnwrap(HostDataGroup(context: context, url: url, sections: [parser, dns]))
        XCTAssertNil(HostDataGroup(context: context, url: url, sections: [UrlParsedModel()]))
        try context.save()
        let mixedID = mixed.objectID
        let failedID = failed.objectID
        context.reset()

        let restored = try XCTUnwrap(context.existingObject(with: mixedID) as? HostDataGroup)
        XCTAssertEqual(restored.resultCounts?.successes, 1)
        XCTAssertEqual(restored.resultCounts?.failed, 1)
        let change = HostQueryComparison(earlier: previous, later: restored.savedQueryResults)
        XCTAssertEqual(change.changedServiceCount, 1)
        let changed = try XCTUnwrap(change.services.first(where: \.hasChanges))
        XCTAssertEqual(changed.availability, .both)
        XCTAssertEqual(changed.service, dns.service.name)
        XCTAssertTrue(try XCTUnwrap(changed.fields.first?.later).contains("Lookup failed"))
        let group = try XCTUnwrap(context.existingObject(with: failedID) as? HostDataGroup)
        XCTAssertEqual(group.resultCounts?.successes, 0)
        XCTAssertEqual(group.resultCounts?.failed, 2)
        XCTAssertEqual(group.results.count, 2)
        for row in group.results {
            XCTAssertFalse(String(decoding: row.data, as: UTF8.self).contains("private token"))
            let tool = try XCTUnwrap(HostSectionModel.configure(with: row, group: group))
            XCTAssertEqual(tool.latestQueriedUrl, url)
            XCTAssertEqual(tool.latestQueryDate, group.date)
            XCTAssertTrue(tool.content.isEmpty)
            XCTAssertNil(tool.latestData)
            XCTAssertNil(tool.dataToCopy)
            XCTAssertEqual(row.failure, row.service == dns.service.name ? .timeout : .other)
            XCTAssertEqual(tool.failureMessage, row.failure?.errorDescription)
        }
    }

    func testHistoryCountsDoNotLoadToolRowsOrLargePayloads() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let address = try XCTUnwrap(URL(string: "https://example.com"))
        let screenshot = Data(repeating: 65, count: 2_500_000)
        let service = LocalDns.lookupService
        for _ in 0 ..< 3 {
            let large = HostData(context: context, service: service, data: screenshot)
            let payload = HostData.failurePayload(.timeout)
            let timeout = HostData(context: context, service: service, data: payload)
            _ = HostDataGroup(context: context, url: address, data: [large, timeout])
        }
        try context.save()
        context.reset()

        let snapshots = try context.fetch(HostDataGroup.fetchAllRequest())
        XCTAssertEqual(snapshots.count, 3)
        for snapshot in snapshots {
            XCTAssertEqual(snapshot.resultCounts?.successes, 1)
            XCTAssertEqual(snapshot.resultCounts?.failed, 1)
            XCTAssertTrue(snapshot.hasFault(forRelationshipNamed: "results"))
        }
        XCTAssertFalse(context.registeredObjects.contains { $0 is HostData })
    }

    func testHistoryCountsMigrateWithoutLoadingLegacyPayloads() async throws {
        let bundle = Bundle(for: AppDelegate.self)
        let models = try XCTUnwrap(bundle.url(forResource: "DataModel", withExtension: "momd"))
        let original = models.appendingPathComponent("DataModel.mom")
        let oldModel = try XCTUnwrap(NSManagedObjectModel(contentsOf: original))
        let currentModel = try XCTUnwrap(NSManagedObjectModel(contentsOf: models))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("history.sqlite")
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: oldModel)
        let store = try coordinator.addPersistentStore(type: .sqlite, at: storeURL)
        let oldContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        oldContext.persistentStoreCoordinator = coordinator
        let group = NSEntityDescription.insertNewObject(forEntityName: "HostDataGroup", into: oldContext)
        let address = try XCTUnwrap(URL(string: "https://example.com"))
        group.setValue(address, forKey: "url")
        group.setValue(Date(), forKey: "date")
        let payloads = [Data("success".utf8)] + HostLookupFailure.allCases.map(HostData.failurePayload)
        for payload in payloads {
            let result = HostData(context: oldContext, service: LocalDns.lookupService, data: payload)
            result.setValue(group, forKey: "relationship")
        }
        try oldContext.save()
        oldContext.reset()
        try coordinator.remove(store)

        let migrated = NSPersistentStoreCoordinator(managedObjectModel: currentModel)
        let newStore = try migrated.addPersistentStore(type: .sqlite, at: storeURL, options: [
            NSMigratePersistentStoresAutomaticallyOption: true, NSInferMappingModelAutomaticallyOption: true,
        ])
        defer { try? migrated.remove(newStore) }
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = migrated
        let snapshot = try XCTUnwrap(context.fetch(HostDataGroup.fetchAllRequest()).first)
        XCTAssertEqual(snapshot.url, address)
        XCTAssertNil(snapshot.resultCounts)
        let counts = try await snapshot.legacyResultCounts()
        XCTAssertEqual(counts.successes, 1)
        XCTAssertEqual(counts.failed, HostLookupFailure.allCases.count)
        XCTAssertTrue(snapshot.hasFault(forRelationshipNamed: "results"))
        XCTAssertFalse(context.registeredObjects.contains { $0 is HostData })
        XCTAssertFalse(context.hasChanges)
    }

    func testBaselineUsesExactURLAndOnlyEarlierDatesAfterReload() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let current = try snapshot("https://example.com/a?view=1", date: 100, context: context)
        let oldest = try snapshot("https://example.com/a?view=1", date: 10, context: context)
        let previous = try snapshot("https://example.com/a?view=1", date: 90, context: context)
        for address in ["https://example.com/b?view=1", "https://example.com/a?view=2",
                        "http://example.com/a?view=1", "https://other.example.com/a?view=1",
                        "https://example.com/a?view=1#fragment"] {
            _ = try snapshot(address, date: 95, context: context)
        }
        _ = try snapshot("https://example.com/a?view=1", date: 110, context: context)
        _ = try snapshot("https://example.com/a?view=1", date: 100, context: context)
        try context.save()
        let currentID = current.objectID
        let expected = [previous.objectID, oldest.objectID]
        context.reset()

        let reloaded = try XCTUnwrap(context.existingObject(with: currentID) as? HostDataGroup)
        let baselines = try context.fetch(HostDataGroup.earlierQueriesRequest(for: reloaded))
        XCTAssertEqual(baselines.map(\.objectID), expected)
    }

    func testFirstLookupHasNoBaseline() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let current = try snapshot("https://example.com", date: 10, context: context)
        try context.save()
        XCTAssertTrue(try context.fetch(HostDataGroup.earlierQueriesRequest(for: current)).isEmpty)
    }

    func testDuplicateServiceResultsUseLatestSnapshotData() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let group = try snapshot("https://example.com", date: 100, context: context)
        for (timestamp, payload) in [(20.0, "latest"), (10.0, "older")] {
            let result = HostData(context: context, service: LocalDns.lookupService, data: Data(payload.utf8))
            result.date = Date(timeIntervalSince1970: timestamp)
            group.results.insert(result)
        }
        try context.save()
        XCTAssertEqual(group.savedQueryResults, [LocalDns.lookupService.name: Data("latest".utf8)])
    }

    private func snapshot(
        _ address: String, date: TimeInterval, context: NSManagedObjectContext
    ) throws -> HostDataGroup {
        let group = try HostDataGroup(context: context, url: XCTUnwrap(URL(string: address)))
        group.date = Date(timeIntervalSince1970: date)
        return group
    }
}

@MainActor
final class HostQueryThreadTests: XCTestCase {
    func testComparisonStartsWithSelectedHistoricalLookupAndItsPredecessor() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let lookups = try [4.0, 3, 2, 1].map {
            try snapshot("https://example.com", date: $0, context: context)
        }
        try context.save()

        let pair = try XCTUnwrap(HostQueryThread.comparisonPair(
            in: lookups, laterID: lookups[1].objectID, earlierID: nil
        ))
        XCTAssertEqual(pair.later.objectID, lookups[1].objectID)
        XCTAssertEqual(pair.earlier.objectID, lookups[2].objectID)

        let chosen = try XCTUnwrap(HostQueryThread.comparisonPair(
            in: lookups, laterID: lookups[1].objectID, earlierID: lookups[3].objectID
        ))
        XCTAssertEqual(chosen.later.objectID, lookups[1].objectID)
        XCTAssertEqual(chosen.earlier.objectID, lookups[3].objectID)
    }

    func testOldestLookupComparesWithItsNextNewerNeighbor() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let lookups = try [4.0, 3, 2, 1].map {
            try snapshot("https://example.com", date: $0, context: context)
        }
        try context.save()

        let pair = try XCTUnwrap(HostQueryThread.comparisonPair(
            in: lookups, laterID: lookups[3].objectID, earlierID: nil
        ))
        XCTAssertEqual(pair.later.objectID, lookups[2].objectID)
        XCTAssertEqual(pair.earlier.objectID, lookups[3].objectID)
    }

    func testChangingLaterLookupPreservesOnlyValidEarlierSelection() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let lookups = try [4.0, 3, 2, 1].map {
            try snapshot("https://example.com", date: $0, context: context)
        }
        try context.save()

        for invalidEarlier in [lookups[0], lookups[1], lookups[2]] {
            let pair = try XCTUnwrap(HostQueryThread.comparisonPair(
                in: lookups, laterID: lookups[2].objectID, earlierID: invalidEarlier.objectID
            ))
            XCTAssertEqual(pair.later.objectID, lookups[2].objectID)
            XCTAssertEqual(pair.earlier.objectID, lookups[3].objectID)
        }
        let preserved = try XCTUnwrap(HostQueryThread.comparisonPair(
            in: lookups, laterID: lookups[0].objectID, earlierID: lookups[3].objectID
        ))
        XCTAssertEqual(preserved.earlier.objectID, lookups[3].objectID)
    }

    func testComparisonRecoversFromDeletedSelectionsAndRequiresTwoLookups() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let lookups = try [4.0, 3, 2, 1].map {
            try snapshot("https://example.com", date: $0, context: context)
        }
        try context.save()
        let laterID = lookups[0].objectID
        let earlierID = lookups[2].objectID
        try HostDataGroup.deleteSavedLookups([lookups[0], lookups[2]], in: context)

        let pair = try XCTUnwrap(HostQueryThread.comparisonPair(
            in: lookups, laterID: laterID, earlierID: earlierID
        ))
        XCTAssertEqual(pair.later.objectID, lookups[1].objectID)
        XCTAssertEqual(pair.earlier.objectID, lookups[3].objectID)
        XCTAssertNil(HostQueryThread.comparisonPair(in: [lookups[1]], laterID: nil, earlierID: nil))
        XCTAssertNil(HostQueryThread.comparisonPair(in: [], laterID: nil, earlierID: nil))
    }

    func testComparisonOfDistinctLookupsWithEqualDatesUsesStableOrder() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let first = try snapshot("https://example.com", date: 1, context: context)
        let second = try snapshot("https://example.com", date: 1, context: context)
        try context.save()

        let pair = try XCTUnwrap(HostQueryThread.comparisonPair(
            in: [first, second], laterID: nil, earlierID: nil
        ))
        let reversed = try XCTUnwrap(HostQueryThread.comparisonPair(
            in: [second, first], laterID: nil, earlierID: nil
        ))
        XCTAssertNotEqual(pair.earlier.objectID, pair.later.objectID)
        XCTAssertEqual(pair.earlier.objectID, reversed.earlier.objectID)
        XCTAssertEqual(pair.later.objectID, reversed.later.objectID)
    }

    func testFiveRepeatedLookupsBecomeOneThreadWithLatestFirst() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let lookups = try [3.0, 1, 5, 2, 4].map {
            try snapshot("https://google.com", date: $0, context: context)
        }
        let threads = HostQueryThread.grouped(lookups)
        XCTAssertEqual(threads.count, 1)
        XCTAssertEqual(threads[0].id, "https://google.com")
        XCTAssertEqual(threads[0].lookups.map(\.date), [5, 4, 3, 2, 1].map(Date.init(timeIntervalSince1970:)))
        XCTAssertTrue(HostQueryThread.grouped([]).isEmpty)
    }

    func testThreadsKeepPathsQueriesSchemesAndFragmentsSeparateAndSortByLatest() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let addresses = ["https://example.com/a", "https://example.com/b", "https://example.com/a?view=1",
                         "http://example.com/a", "https://example.com/a#fragment"]
        let lookups = try addresses.enumerated().map { offset, address in
            try snapshot(address, date: Double(offset), context: context)
        }
        let threads = HostQueryThread.grouped(lookups)
        XCTAssertEqual(threads.map(\.id), Array(addresses.reversed()))
        XCTAssertEqual(Set(threads.map(\.id)).count, addresses.count)
    }

    func testThreadIdentitySurvivesNewLookupAndDeletingLatest() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let older = try snapshot("https://example.com", date: 1, context: context)
        try context.save()
        let originalID = try XCTUnwrap(HostQueryThread.grouped([older]).first).id
        let latest = try snapshot("https://example.com", date: 2, context: context)
        try context.save()
        XCTAssertEqual(HostQueryThread.grouped([older, latest])[0].id, originalID)
        try HostDataGroup.deleteSavedLookups([latest], in: context)
        let remaining = try context.fetch(HostDataGroup.fetchAllRequest())
        XCTAssertEqual(HostQueryThread.grouped(remaining)[0].id, originalID)
        XCTAssertEqual(HostQueryThread.grouped(remaining)[0].latest.objectID, older.objectID)
    }

    func testTimelineFetchIncludesAllDatesOnlyForExactURLAfterReload() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let address = "https://example.com/a?view=1"
        let older = try snapshot(address, date: 1, context: context)
        let latest = try snapshot(address, date: 2, context: context)
        _ = try snapshot("https://example.com/a?view=2", date: 3, context: context)
        try context.save()
        let expected = [latest.objectID, older.objectID]
        context.reset()
        let request = try HostDataGroup.queriesRequest(for: XCTUnwrap(URL(string: address)))
        let timeline = try context.fetch(request)
        XCTAssertEqual(timeline.map(\.objectID), expected)
        let selected = try XCTUnwrap(timeline.first)
        let matching = try context.fetch(HostDataGroup.queriesRequest(for: selected))
        XCTAssertEqual(matching.map(\.objectID), expected)
    }

    func testEqualDatesHaveStableOrderingIndependentOfFetchOrder() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let first = try snapshot("https://example.com", date: 1, context: context)
        let second = try snapshot("https://example.com", date: 1, context: context)
        try context.save()
        XCTAssertEqual(HostQueryThread.ordered([first, second]).map(\.objectID),
                       HostQueryThread.ordered([second, first]).map(\.objectID))
    }

    func testDeletedSnapshotsAreExcludedBeforeReadingTheirInvalidatedAttributes() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let removed = try snapshot("https://example.com", date: 2, context: context)
        let remaining = try snapshot("https://example.com", date: 1, context: context)
        try context.save()
        let originalThread = HostQueryThread.grouped([removed, remaining])[0]
        try HostDataGroup.deleteSavedLookups([removed], in: context)
        XCTAssertEqual(originalThread.address.absoluteString, "https://example.com")
        XCTAssertEqual(originalThread.id, "https://example.com")
        XCTAssertFalse(removed.isAvailable)
        let threads = HostQueryThread.grouped([removed, remaining])
        XCTAssertEqual(threads.count, 1)
        XCTAssertEqual(threads[0].latest.objectID, remaining.objectID)
        XCTAssertEqual(HostQueryThread.ordered([removed, remaining]).map(\.objectID), [remaining.objectID])
        XCTAssertTrue(removed.savedQueryResults.isEmpty)
        XCTAssertTrue(try context.fetch(HostDataGroup.queriesRequest(for: removed)).isEmpty)
        XCTAssertTrue(try context.fetch(HostDataGroup.earlierQueriesRequest(for: removed)).isEmpty)
        XCTAssertNoThrow(try HostDataGroup.deleteSavedLookups([removed], in: context))
    }

    func testDeletingThreadRemovesItsSnapshotsAndOwnedResultsOnly() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let first = try snapshot("https://example.com", date: 1, context: context)
        let second = try snapshot("https://example.com", date: 2, context: context)
        let other = try snapshot("https://example.com/other", date: 3, context: context)
        for group in [first, second, other] {
            let result = HostData(context: context, service: LocalDns.lookupService, data: Data("[]".utf8))
            group.results = [result]
        }
        try context.save()
        let otherID = other.objectID
        let resultID = try XCTUnwrap(other.results.first).objectID
        try HostDataGroup.deleteSavedLookups([first, second], in: context)
        context.reset()
        XCTAssertEqual(try context.fetch(HostDataGroup.fetchAllRequest()).map(\.objectID), [otherID])
        let results = try context.fetch(NSFetchRequest<HostData>(entityName: "HostDataEntity"))
        XCTAssertEqual(results.map(\.objectID), [resultID])
    }

    private func snapshot(
        _ address: String, date: TimeInterval, context: NSManagedObjectContext
    ) throws -> HostDataGroup {
        let group = try HostDataGroup(context: context, url: XCTUnwrap(URL(string: address)))
        group.date = Date(timeIntervalSince1970: date)
        return group
    }
}
