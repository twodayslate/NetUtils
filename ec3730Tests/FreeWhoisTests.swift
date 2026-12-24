import CoreData
import XCTest
@testable import ec3730

final class FreeWhoisTests: XCTestCase {
    private func record() throws -> FreeWhoisRecord {
        let data = try XCTUnwrap(loadJson(filename: "FreeWhoisSectionModel"))
        return try JSONDecoder().decode(FreeWhoisRecord.self, from: data)
    }

    func testKeylessServiceReturnsAllFields() async throws {
        let expected = try record()
        let service = FreeWhois.LookupService { host in
            XCTAssertEqual(host, "example.com")
            return expected
        }
        let result: FreeWhoisRecord = try await service.query(["host": "example.com"])
        XCTAssertEqual(result, expected)
        XCTAssertNil(service.endpoint(["host": "example.com"]))
        XCTAssertEqual(service.usageServiceID, "directWhois")
        XCTAssertEqual(ToolUsageStore.toolID(for: service.name), "directWhois")
        XCTAssertEqual(CreditToolUsage(id: "directWhois").name, "WHOIS")
    }

    func testInvalidHostDoesNotStartLookup() async {
        let service = FreeWhois.LookupService { _ in
            XCTFail("An invalid host must not reach the WHOIS server")
            return nil
        }
        for input: [String: Any?]? in [nil, [:], ["host": ""], ["host": "example.com\r\nother.com"]] {
            do {
                let _: FreeWhoisRecord = try await service.query(input)
                XCTFail("Expected a bad URL error")
            } catch {
                XCTAssertEqual((error as? URLError)?.code, .badURL)
            }
        }
    }

    func testUnavailableWhoisResponseIsReported() async {
        let service = FreeWhois.LookupService { _ in nil }
        do {
            let _: FreeWhoisRecord = try await service.query(["host": "example.com"])
            XCTFail("Expected a missing response error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .cannotParseResponse)
        }
    }

    func testLookupErrorIsPreserved() async {
        let service = FreeWhois.LookupService { _ in throw URLError(.timedOut) }
        do {
            let _: FreeWhoisRecord = try await service.query(["host": "example.com"])
            XCTFail("Expected the lookup error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
    }

    @MainActor
    func testModelDisplaysStructuredFieldsAndCompleteRawResponse() throws {
        let expected = try record()
        let model = FreeWhoisSectionModel()
        let data = try model.configure(with: expected)

        XCTAssertTrue(model.canQuery)
        XCTAssertEqual(try JSONDecoder().decode(FreeWhoisRecord.self, from: data), expected)
        let copied = try XCTUnwrap(model.dataToCopy?.data(using: .utf8))
        XCTAssertEqual(try JSONDecoder().decode(FreeWhoisRecord.self, from: copied), expected)

        let fields = model.content.reduce(into: [String: Any]()) { $0.merge($1.json) { _, new in new } }
        XCTAssertEqual(fields["Domain"] as? String, expected.domainName)
        XCTAssertEqual(fields["Registrant"] as? String, expected.registrant)
        XCTAssertEqual((fields["Raw WHOIS"] as? [[String: String]])?.first?["String"], expected.rawData)
        XCTAssertEqual((fields["Name Servers"] as? [[String: String]])?.compactMap { $0["String"] },
                       expected.nameServers)
        XCTAssertEqual((fields["Domain Status"] as? [[String: String]])?.compactMap { $0["String"] },
                       expected.domainStatus)
        XCTAssertEqual(fields.count, 11)
    }

    @MainActor
    func testRawOnlyResponseReplacesPreviousFields() throws {
        let model = FreeWhoisSectionModel()
        _ = try model.configure(with: record())
        let response = "No match for domain.\r\nServer notice: registration data is unavailable.\r\n"
        let data = try JSONEncoder().encode(["rawData": response])
        _ = try model.configure(with: data)

        XCTAssertEqual(model.content.count, 1)
        XCTAssertEqual((model.content.first?.json["Raw WHOIS"] as? [[String: String]])?.first?["String"], response)
    }

    @MainActor
    func testQueryPassesOnlyTheHostAndRecordsLookupMetadata() async throws {
        let expected = try record()
        let service = FreeWhois.LookupService { host in
            XCTAssertEqual(host, "example.com")
            return expected
        }
        let model = FreeWhoisSectionModel(FreeWhois.current, service: service)
        let url = try XCTUnwrap(URL(string: "https://example.com/path?query=value"))
        _ = try await model.query(url: url)
        XCTAssertEqual(model.latestQueriedUrl, url)
        XCTAssertNotNil(model.latestQueryDate)
        XCTAssertFalse(model.content.isEmpty)
    }

    @MainActor
    func testCancelledQueryCannotPublishItsResponse() async throws {
        let expected = try record()
        let started = expectation(description: "WHOIS lookup started")
        let pending = PendingWhoisLookup(started: started)
        let service = FreeWhois.LookupService { _ in await pending.lookup() }
        let model = FreeWhoisSectionModel(FreeWhois.current, service: service)
        let task = Task {
            try await model.query(url: URL(string: "https://example.com"))
        }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        await pending.complete(with: expected)
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertTrue(model.content.isEmpty)
        XCTAssertNil(model.latestData)
        XCTAssertNil(model.dataToCopy)
    }

    @MainActor
    func testOlderLookupCannotOverwriteANewerResult() async throws {
        let original = try record()
        var updated = original
        updated.domainName = "NEW.EXAMPLE"
        let latest = updated
        let started = expectation(description: "Older WHOIS lookup started")
        let pending = PendingWhoisLookup(started: started)
        let service = FreeWhois.LookupService { host in
            if host == "old.example" {
                return await pending.lookup()
            }
            return latest
        }
        let model = FreeWhoisSectionModel(FreeWhois.current, service: service)
        let older = Task {
            try await model.query(url: URL(string: "https://old.example"))
        }
        await fulfillment(of: [started], timeout: 5)
        let url = try XCTUnwrap(URL(string: "https://new.example"))
        _ = try await model.query(url: url)
        await pending.complete(with: original)
        do {
            _ = try await older.value
            XCTFail("Expected the superseded lookup to be discarded")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(model.latestQueriedUrl, url)
        XCTAssertEqual(try JSONDecoder().decode(FreeWhoisRecord.self, from: XCTUnwrap(model.latestData)), latest)
    }

    @MainActor
    func testFreeWhoisRestoresAlongsideWhoisXmlInHistory() throws {
        let model = FreeWhoisSectionModel()
        let expected = try record()
        let data = try model.configure(with: expected)
        let container = PersistenceController(inMemory: true).container
        let context = container.viewContext
        let freeResult = HostData(context: context, service: model.service, data: data)
        let paidData = try XCTUnwrap(loadJson(filename: "WhoisXmlWhoisSectionModel"))
        let paidResult = HostData(context: context, service: WhoisXml.whoisService, data: paidData)
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        let group = HostDataGroup(context: context, url: url, data: [freeResult, paidResult])
        let restored = try XCTUnwrap(HostSectionModel.configure(with: freeResult, group: group))

        XCTAssertTrue(restored is FreeWhoisSectionModel)
        XCTAssertEqual(restored.title, "WHOIS")
        XCTAssertNil(restored.sourceLabel)
        XCTAssertEqual(WhoisXmlWhoisSectionModel().sourceLabel, "WhoisXML API")
        XCTAssertEqual(GoogleWebRiskSectionModel().title, "Web Risk")
        XCTAssertEqual(GoogleWebRiskSectionModel().sourceLabel, "Google")
        XCTAssertNil(CloudflareFamilyDNSSectionModel().sourceLabel)
        XCTAssertTrue(HostSectionModel.configure(with: paidResult, group: group) is WhoisXmlWhoisSectionModel)
        XCTAssertEqual(restored.latestQueriedUrl, url)
        XCTAssertEqual(restored.latestQueryDate, group.date)
        XCTAssertEqual(try JSONDecoder().decode(FreeWhoisRecord.self, from: XCTUnwrap(restored.latestData)), expected)
        XCTAssertEqual(group.savedQueryResults.count, 2)
    }

    @MainActor
    func testWhoisToolsHaveIndependentVisibilityAndOrder() throws {
        let suite = "FreeWhoisTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let freeName = FreeWhois.lookupService.name
        let paidName = WhoisXml.whoisService.name
        defaults.set([paidName, freeName], forKey: HostViewModel.orderKey)
        defaults.set([String](), forKey: HostViewModel.disabledToolsKey)
        let model = HostViewModel(defaults: defaults)
        XCTAssertEqual(Array(model.sections.prefix(2).map(\.sectionModel.service.name)), [paidName, freeName])
        let names = HostSectionModel.availableModels().map(\.service.name)
        XCTAssertEqual(names.count, Set(names).count)

        model.setToolVisibility(freeName, isVisible: false)
        XCTAssertFalse(model.visibleSections.contains { $0.sectionModel.service.name == freeName })
        XCTAssertTrue(model.sections.contains { $0.sectionModel.service.name == freeName })
        XCTAssertTrue(model.visibleSections.contains { $0.sectionModel.service.name == paidName })
        model.disabledTools = [freeName]
        XCTAssertFalse(model.sections.contains { $0.sectionModel.service.name == freeName })
        XCTAssertTrue(model.sections.contains { $0.sectionModel.service.name == paidName })
        model.disabledTools = [paidName]
        XCTAssertTrue(model.sections.contains { $0.sectionModel.service.name == freeName })
        XCTAssertFalse(model.sections.contains { $0.sectionModel.service.name == paidName })
    }
}

private actor PendingWhoisLookup {
    let started: XCTestExpectation
    private var continuation: CheckedContinuation<FreeWhoisRecord?, Never>?

    init(started: XCTestExpectation) {
        self.started = started
    }

    func lookup() async -> FreeWhoisRecord? {
        await withCheckedContinuation {
            continuation = $0
            started.fulfill()
        }
    }

    func complete(with record: FreeWhoisRecord) {
        continuation?.resume(returning: record)
        continuation = nil
    }
}
