import CoreData
import XCTest
@testable import ec3730

@MainActor
final class HostHistoryRefreshTests: XCTestCase {
    private func legacyGroup(in context: NSManagedObjectContext) throws -> HostDataGroup {
        let parent = NSEntityDescription.insertNewObject(forEntityName: "HostDataGroup", into: context)
        parent.setValue(URL(string: "https://example.com"), forKey: "url")
        parent.setValue(Date(), forKey: "date")
        try context.save()
        context.reset()

        return try XCTUnwrap(context.fetch(HostDataGroup.fetchAllRequest()).first)
    }

    func testDelayedResultsRefreshLegacyCountsWithoutLoadingPayloads() async throws {
        let container = PersistenceController(inMemory: true).container
        let context = container.viewContext
        let group = try legacyGroup(in: context)
        XCTAssertNil(group.resultCounts)
        let initial = expectation(description: "No results yet")
        let failed = expectation(description: "A timeout arrives after its parent")
        let success = expectation(description: "The same result changes to a success")
        let deleted = expectation(description: "The result is removed")
        var receivedFailure = false
        let observation = Task {
            await group.observeLegacyResultCounts { counts in
                switch counts {
                case (0, 0): (receivedFailure ? deleted : initial).fulfill()
                case (0, 1):
                    receivedFailure = true
                    failed.fulfill()
                case (1, 0): success.fulfill()
                default: XCTFail("Unexpected counts \(counts)")
                }
            }
        }
        defer { observation.cancel() }
        await fulfillment(of: [initial], timeout: 3)

        let writer = container.newBackgroundContext()
        let identifier = group.objectID
        let resultID = try await writer.perform {
            let result = HostData(context: writer, service: LocalDns.lookupService,
                                  data: HostData.failurePayload(.timeout))
            try result.setValue(writer.existingObject(with: identifier), forKey: "relationship")
            try writer.save()
            return result.objectID
        }
        await fulfillment(of: [failed], timeout: 3)

        try await writer.perform {
            let result = try XCTUnwrap(writer.existingObject(with: resultID) as? HostData)
            result.data = Data("success".utf8)
            try writer.save()
        }
        await fulfillment(of: [success], timeout: 3)

        try await writer.perform {
            try writer.delete(writer.existingObject(with: resultID))
            try writer.save()
        }
        await fulfillment(of: [deleted], timeout: 3)
        XCTAssertTrue(group.hasFault(forRelationshipNamed: "results"))
        XCTAssertFalse(context.registeredObjects.contains { $0 is HostData })
        XCTAssertFalse(context.hasChanges)
    }
}
