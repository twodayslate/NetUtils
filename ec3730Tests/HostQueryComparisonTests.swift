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
