import XCTest
@testable import ec3730

@MainActor
final class HostLookupCrashTests: XCTestCase {
    func testDNSTimeoutResumesCheckedContinuationOnce() async {
        do {
            let _: [String] = try await withCheckedThrowingContinuation { continuation in
                DNSResolver.resolve(host: "\(UUID().uuidString).invalid", timeout: 0.000001) { error, addresses in
                    if let error { continuation.resume(throwing: error) } else {
                        continuation.resume(returning: addresses ?? [])
                    }
                }
            }
            XCTFail("Expected the DNS deadline to expire")
        } catch {
            XCTAssertTrue(error is DNSResolverError)
        }
        // A late CFHost callback must not resume the completed continuation.
        try? await Task.sleep(for: .milliseconds(100))
    }

    func testDNSDeadlineAlsoRunsForWorkerThreadCallers() async {
        let completed = expectation(description: "Worker lookup timed out once")
        completed.assertForOverFulfill = true
        DispatchQueue.global().async {
            DNSResolver.resolve(host: "\(UUID().uuidString).invalid", timeout: 0.000001) { error, addresses in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertTrue(error is DNSResolverError)
                XCTAssertNil(addresses)
                completed.fulfill()
            }
        }
        await fulfillment(of: [completed], timeout: 2)
        try? await Task.sleep(for: .milliseconds(100))
    }

    func testSuccessfulDNSLookupCancelsItsTimeout() async {
        let completed = expectation(description: "Loopback resolved once")
        completed.assertForOverFulfill = true
        DNSResolver.resolve(host: "127.0.0.1", timeout: 0.2) { error, addresses in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertNil(error)
            XCTAssertTrue(addresses?.contains("127.0.0.1") == true)
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 2)
        try? await Task.sleep(for: .milliseconds(300))
    }

    func testLocalToolResultsRestoreFromPlaceholderHistory() throws {
        let context = PersistenceController(inMemory: true).container.viewContext
        let url = try XCTUnwrap(CachedLookupPolicy.inputURL(""))
        let samples: [(HostSectionModel, Data)] = try [
            (LocalDnsModel(), JSONEncoder().encode(["127.0.0.1"])),
            (UrlParsedModel(), JSONEncoder().encode(url)),
        ]
        for (model, payload) in samples {
            _ = try model.configure(with: payload)
            let saved = HostData(context: context, service: model.service, data: payload)
            let group = HostDataGroup(context: context, url: url, data: [saved])
            let restored = try XCTUnwrap(HostSectionModel.configure(with: saved, group: group))
            XCTAssertEqual(restored.content, model.content)
            XCTAssertEqual(restored.latestQueriedUrl, url)
            XCTAssertEqual(restored.latestData, payload)
        }
    }
}
