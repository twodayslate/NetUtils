import CoreData
import XCTest
@testable import ec3730

final class CloudflareFamilyDNSTests: XCTestCase {
    private let blockedJSON = """
    {"Status":0,"TC":false,"Comment":["EDE(17): Filtered"],"Answer":[{"type":5,"data":"alias.example."},{"type":1,"data":"0.0.0.0"}]}
    """

    func testBlockedAddressIsDetectedAfterCNAME() throws {
        let record = try decode(blockedJSON)
        XCTAssertEqual(record.filterStatus, .blocked)
    }

    func testOrdinaryAddressIsNotBlocked() throws {
        let record = try decode("""
        {"Status":0,"Answer":[{"type":1,"data":"192.0.2.1"}]}
        """)
        XCTAssertEqual(record.filterStatus, .notBlocked)
    }

    func testZeroAddressWithoutFilteringEvidenceIsInconclusive() throws {
        let comments = [
            "", // Includes previously saved records that did not preserve Comment.
            ",\"Comment\":[]",
            ",\"Comment\":[\"EDE(3): Stale Answer\"]",
            ",\"Comment\":[\"EDE(117): Unrecognized code\"]",
            ",\"Comment\":[\"Not an EDE(17): Filtered message\"]",
        ]
        for comment in comments {
            let response = "{\"Status\":0,\"Answer\":[{\"type\":1,\"data\":\"0.0.0.0\"}]\(comment)}"
            XCTAssertEqual(try decode(response).filterStatus, .unknown, response)
        }
    }

    func testFilteringEvidenceIsDetectedAndPreserved() throws {
        for comment in ["EDE(15): Blocked", "EDE(16): Censored", "EDE(17): Filtered"] {
            let response = """
            {"Status":0,"Comment":["EDE(3): Stale Answer","\(comment)"],"Answer":[{"type":1,"data":"0.0.0.0"}]}
            """
            let record = try decode(response)
            XCTAssertEqual(record.filterStatus, .blocked, comment)
            let restored = try JSONDecoder().decode(CloudflareFamilyDNSRecord.self, from: JSONEncoder().encode(record))
            XCTAssertEqual(restored.comments, ["EDE(3): Stale Answer", comment])
            XCTAssertEqual(restored.filterStatus, .blocked, comment)
        }
    }

    func testFailedOrIncompleteFilteredResponsesAreInconclusive() throws {
        for response in [
            "{\"Status\":2,\"Comment\":[\"EDE(17): Filtered\"],\"Answer\":[{\"type\":1,\"data\":\"0.0.0.0\"}]}",
            "{\"Status\":0,\"TC\":true,\"Comment\":[\"EDE(17): Filtered\"],\"Answer\":[{\"type\":1,\"data\":\"0.0.0.0\"}]}",
            "{\"Status\":0,\"Comment\":[\"EDE(17): Filtered\"]}",
        ] {
            XCTAssertEqual(try decode(response).filterStatus, .unknown, response)
        }
    }

    func testUnresolvedAndFailedLookupsAreInconclusive() throws {
        let responses = [
            "{\"Status\":0}",
            "{\"Status\":0,\"Answer\":[]}",
            "{\"Status\":3}",
            "{\"Status\":2}",
            "{\"Status\":2,\"Answer\":[{\"type\":1,\"data\":\"192.0.2.1\"}]}",
            "{\"Status\":0,\"Answer\":[{\"type\":5,\"data\":\"alias.example.\"}]}",
            "{\"Status\":0,\"Answer\":[{\"type\":5,\"data\":\"0.0.0.0\"}]}",
            "{\"Status\":0,\"TC\":true,\"Answer\":[{\"type\":1,\"data\":\"192.0.2.1\"}]}",
        ]
        for response in responses {
            XCTAssertEqual(try decode(response).filterStatus, .unknown, response)
        }
    }

    func testMalformedResponseIsRejected() {
        XCTAssertThrowsError(try decode("{}"))
        XCTAssertThrowsError(try decode("{\"Status\":\"error\"}"))
        XCTAssertThrowsError(try decode("not JSON"))
    }

    func testRequestUsesCloudflareJSONEndpointAndHost() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let service = CloudflareFamilyDNS.LookupService(session: session)
        let record: CloudflareFamilyDNSRecord = try await service.query(["host": "blocked.example"])
        XCTAssertEqual(record.filterStatus, .blocked)

        let endpoint = try XCTUnwrap(service.endpoint(["host": "blocked.example"])?.url)
        let components = try XCTUnwrap(URLComponents(url: endpoint, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "family.cloudflare-dns.com")
        XCTAssertEqual(components.path, "/dns-query")
        XCTAssertEqual(components.queryItems, [
            URLQueryItem(name: "name", value: "blocked.example"),
            URLQueryItem(name: "type", value: "A"),
        ])
        XCTAssertNil(service.endpoint(nil))
        XCTAssertNil(service.endpoint(["host": ""]))
    }

    func testHTTPAndDecodingFailuresPropagate() async {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let service = CloudflareFamilyDNS.LookupService(session: session)

        for host in ["http-error.example", "malformed.example", "offline.example"] {
            do {
                let _: CloudflareFamilyDNSRecord = try await service.query(["host": host])
                XCTFail("Expected failure for \(host)")
            } catch {
                switch host {
                case "http-error.example":
                    XCTAssertEqual((error as? URLError)?.code, .badServerResponse)
                case "offline.example":
                    XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
                default:
                    XCTAssertTrue(error is DecodingError)
                }
            }
        }
    }

    func testInvalidHostIsRejected() async {
        let service = CloudflareFamilyDNS.LookupService()
        do {
            let _: CloudflareFamilyDNSRecord = try await service.query(["host": ""])
            XCTFail("Expected an invalid-host failure")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .badURL)
        }
    }

    @MainActor
    func testSectionUsesOnlyHostAndClearsStaleResultsOnFailure() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let service = CloudflareFamilyDNS.LookupService(session: session)
        let model = CloudflareFamilyDNSSectionModel(CloudflareFamilyDNS.current, service: service)
        let url = try XCTUnwrap(URL(string: "https://blocked.example:8443/path?private=value#fragment"))

        _ = try await model.query(url: url)
        XCTAssertTrue(model.canQuery)
        XCTAssertEqual(model.latestQueriedUrl, url)
        XCTAssertNotNil(model.latestQueryDate)
        XCTAssertEqual(model.content.first?.json["Status"] as? String, "Blocked (adult content or malware)")
        XCTAssertNotNil(model.dataToCopy)

        do {
            _ = try await model.query(url: URL(string: "https://http-error.example"))
            XCTFail("Expected an HTTP failure")
        } catch {
            XCTAssertTrue(model.content.isEmpty)
            XCTAssertNil(model.dataToCopy)
            XCTAssertNil(model.latestData)
        }
    }

    @MainActor
    func testSupersededResponseCannotReplaceNewestResult() async throws {
        let oldURL = try XCTUnwrap(URL(string: "https://old.example"))
        // Repeating the same hostname must still supersede the previous request.
        for newURL in [URL(string: "https://new.example")!, oldURL] {
            let started = [expectation(description: "Older lookup"), expectation(description: "Newer lookup")]
            let service = DeferredDNSService(started: started)
            let model = CloudflareFamilyDNSSectionModel(CloudflareFamilyDNS.current, service: service)
            let older = Task { try await model.query(url: oldURL) }
            await fulfillment(of: [started[0]], timeout: 5)
            let newer = Task { try await model.query(url: newURL) }
            await fulfillment(of: [started[1]], timeout: 5)

            await service.complete(1, with: .success(dnsResponse(address: "192.0.2.1")))
            let latestData = try await newer.value
            let latestDate = model.latestQueryDate
            await service.complete(0, with: .success(dnsResponse(address: "0.0.0.0")))
            await assertCancelled(older)

            XCTAssertEqual(model.latestQueriedUrl, newURL)
            XCTAssertEqual(model.latestQueryDate, latestDate)
            XCTAssertEqual(model.latestData, latestData)
            XCTAssertEqual(try decode(XCTUnwrap(model.dataToCopy)).filterStatus, .notBlocked)
            XCTAssertEqual(model.content.first?.json["Status"] as? String, "Not blocked")
        }
    }

    @MainActor
    func testSupersededResponseCannotRestoreResultsAfterNewerFailure() async throws {
        let started = [expectation(description: "Older lookup"), expectation(description: "Newer lookup")]
        let service = DeferredDNSService(started: started)
        let model = CloudflareFamilyDNSSectionModel(CloudflareFamilyDNS.current, service: service)
        let older = Task { try await model.query(url: URL(string: "https://old.example")) }
        await fulfillment(of: [started[0]], timeout: 5)
        let newURL = try XCTUnwrap(URL(string: "https://new.example"))
        let newer = Task { try await model.query(url: newURL) }
        await fulfillment(of: [started[1]], timeout: 5)
        await service.complete(1, with: .failure(URLError(.notConnectedToInternet)))
        do {
            _ = try await newer.value
            XCTFail("Expected the newer lookup to fail")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
        await service.complete(0, with: .success(dnsResponse(address: "0.0.0.0")))
        await assertCancelled(older)
        XCTAssertEqual(model.latestQueriedUrl, newURL)
        XCTAssertTrue(model.content.isEmpty)
        XCTAssertNil(model.latestData)
        XCTAssertNil(model.dataToCopy)
    }

    @MainActor
    func testInvalidLookupSupersedesPendingResponse() async throws {
        let started = expectation(description: "Pending lookup")
        let service = DeferredDNSService(started: [started])
        let model = CloudflareFamilyDNSSectionModel(CloudflareFamilyDNS.current, service: service)
        let pending = Task { try await model.query(url: URL(string: "https://old.example")) }
        await fulfillment(of: [started], timeout: 5)
        do {
            _ = try await model.query(url: nil)
            XCTFail("Expected an invalid-URL failure")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .badURL)
        }
        await service.complete(0, with: .success(dnsResponse(address: "0.0.0.0")))
        await assertCancelled(pending)
        XCTAssertTrue(model.content.isEmpty)
        XCTAssertNil(model.latestData)
        XCTAssertNil(model.dataToCopy)
    }

    @MainActor
    func testCancelledResponseDoesNotPopulateSection() async throws {
        let started = expectation(description: "Pending lookup")
        let service = DeferredDNSService(started: [started])
        let model = CloudflareFamilyDNSSectionModel(CloudflareFamilyDNS.current, service: service)
        let pending = Task { try await model.query(url: URL(string: "https://old.example")) }
        await fulfillment(of: [started], timeout: 5)
        pending.cancel()
        await service.complete(0, with: .success(dnsResponse(address: "0.0.0.0")))
        await assertCancelled(pending)
        XCTAssertTrue(model.content.isEmpty)
        XCTAssertNil(model.latestData)
        XCTAssertNil(model.dataToCopy)
    }

    @MainActor
    func testHostLookupOnlyCompletesForCurrentRequest() async throws {
        let savedOrder = UserDefaults.standard.object(forKey: HostViewModel.orderKey)
        defer { UserDefaults.standard.set(savedOrder, forKey: HostViewModel.orderKey) }
        for finishOlderFirst in [true, false] {
            let started = [expectation(description: "Older lookup"), expectation(description: "Newer lookup")]
            let service = DeferredDNSService(started: started)
            let section = CloudflareFamilyDNSSectionModel(CloudflareFamilyDNS.current, service: service)
            let model = HostViewModel()
            model.sections = [HostViewSection(model: model, sectionModel: section)]
            let oldURL = try XCTUnwrap(URL(string: "https://old.example"))
            let newURL = try XCTUnwrap(URL(string: "https://new.example"))
            var savedURLs = [URL]()
            let older = Task {
                await model.query(url: oldURL) { _ in
                    savedURLs.append(oldURL)
                }
            }
            await fulfillment(of: [started[0]], timeout: 5)
            let newer = Task {
                await model.query(url: newURL) { outcome in
                    guard case let .completed(errors) = outcome else {
                        XCTFail("The current lookup should complete")
                        return
                    }
                    XCTAssertTrue(errors.isEmpty)
                    XCTAssertEqual(section.latestQueriedUrl, newURL)
                    XCTAssertEqual(section.content.first?.json["Status"] as? String, "Not blocked")
                    savedURLs.append(newURL)
                }
            }
            await fulfillment(of: [started[1]], timeout: 5)
            if finishOlderFirst {
                await service.complete(0, with: .success(dnsResponse(address: "0.0.0.0")))
                await older.value
                XCTAssertTrue(model.isQuerying)
                XCTAssertTrue(savedURLs.isEmpty)
            }
            await service.complete(1, with: .success(dnsResponse(address: "192.0.2.1")))
            await newer.value
            XCTAssertFalse(model.isQuerying)
            XCTAssertEqual(savedURLs, [newURL])
            if !finishOlderFirst {
                await service.complete(0, with: .success(dnsResponse(address: "0.0.0.0")))
                await older.value
            }
            XCTAssertFalse(model.isQuerying)
            XCTAssertEqual(savedURLs, [newURL])
            XCTAssertEqual(section.latestQueriedUrl, newURL)
            XCTAssertEqual(section.content.first?.json["Status"] as? String, "Not blocked")
        }
    }

    @MainActor
    func testCancelledHostLookupDoesNotCompleteOrSaveResults() async throws {
        let savedOrder = UserDefaults.standard.object(forKey: HostViewModel.orderKey)
        defer { UserDefaults.standard.set(savedOrder, forKey: HostViewModel.orderKey) }
        let started = expectation(description: "Pending lookup")
        let service = DeferredDNSService(started: [started])
        let section = CloudflareFamilyDNSSectionModel(CloudflareFamilyDNS.current, service: service)
        let model = HostViewModel()
        model.sections = [HostViewSection(model: model, sectionModel: section)]
        var completed = false
        let pending = Task {
            await model.query(url: URL(string: "https://old.example")) { _ in
                completed = true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        model.cancel()
        XCTAssertFalse(model.isQuerying)
        await service.complete(0, with: .success(dnsResponse(address: "0.0.0.0")))
        await pending.value
        XCTAssertFalse(completed)
        XCTAssertFalse(model.isQuerying)
        XCTAssertTrue(section.content.isEmpty)
        XCTAssertNil(section.dataToCopy)
    }

    @MainActor
    func testSavedResultRestoresThroughHostHistory() throws {
        let model = CloudflareFamilyDNSSectionModel()
        let data = try XCTUnwrap(model.configure(with: Data(blockedJSON.utf8)))
        let container = PersistenceController(inMemory: true).container
        let context = container.viewContext
        let result = HostData(context: context, service: model.service, data: data)
        let url = try XCTUnwrap(URL(string: "https://blocked.example"))
        let group = HostDataGroup(context: context, url: url, data: [result])
        let restored = try XCTUnwrap(HostSectionModel.configure(with: result, group: group))

        XCTAssertTrue(restored is CloudflareFamilyDNSSectionModel)
        XCTAssertEqual(restored.content, model.content)
        XCTAssertEqual(restored.latestQueriedUrl, url)
        XCTAssertEqual(restored.latestQueryDate, group.date)
        let saved = try decode(try XCTUnwrap(restored.dataToCopy))
        XCTAssertEqual(saved.filterStatus, .blocked)
        XCTAssertEqual(saved.comments, ["EDE(17): Filtered"])
    }

    @MainActor
    func testLegacyZeroAddressDisplaysInconclusiveThroughHostHistory() throws {
        let model = CloudflareFamilyDNSSectionModel()
        let legacyData = Data("{\"Status\":0,\"Answer\":[{\"type\":1,\"data\":\"0.0.0.0\"}]}".utf8)
        let container = PersistenceController(inMemory: true).container
        let result = HostData(context: container.viewContext, service: model.service, data: legacyData)
        let url = try XCTUnwrap(URL(string: "https://0.0.0.0.nip.io"))
        let group = HostDataGroup(context: container.viewContext, url: url, data: [result])
        let restored = try XCTUnwrap(HostSectionModel.configure(with: result, group: group))

        XCTAssertTrue(restored is CloudflareFamilyDNSSectionModel)
        XCTAssertEqual(restored.latestQueriedUrl, url)
        XCTAssertEqual(restored.content.first?.json["Status"] as? String, "Unknown (DNS lookup inconclusive)")
        XCTAssertEqual(try decode(XCTUnwrap(restored.dataToCopy)).filterStatus, .unknown)
    }

    @MainActor
    func testDemoResultIsBundled() throws {
        let model = CloudflareFamilyDNSSectionModel()
        let data = try XCTUnwrap(model.initDemoData())
        XCTAssertEqual(try JSONDecoder().decode(CloudflareFamilyDNSRecord.self, from: data).filterStatus, .blocked)
    }

    private func decode(_ json: String) throws -> CloudflareFamilyDNSRecord {
        try JSONDecoder().decode(CloudflareFamilyDNSRecord.self, from: Data(json.utf8))
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CloudflareDNSURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func dnsResponse(address: String) -> Data {
        let comment = address == "0.0.0.0" ? #","Comment":["EDE(17): Filtered"]"# : ""
        return Data(#"{"Status":0,"Answer":[{"type":1,"data":"\#(address)"}]\#(comment)}"#.utf8)
    }

    @MainActor
    private func assertCancelled(_ lookup: Task<Data, Error>, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await lookup.value
            XCTFail("Expected the obsolete lookup to be cancelled", file: file, line: line)
        } catch {
            XCTAssertTrue(error is CancellationError, "Unexpected error: \(error)", file: file, line: line)
        }
    }
}

/// Deliberately ignores cancellation so tests can deliver late responses in any order.
private actor DeferredDNSService: Service {
    let name = "NSFW Check"
    let description = "Manually completed DNS responses"
    private let started: [XCTestExpectation]
    private var pending = [CheckedContinuation<Data, Error>?]()

    init(started: [XCTestExpectation]) {
        self.started = started
    }

    nonisolated func endpoint(_: [String: Any?]?) -> DataFeedEndpoint? { nil }

    func query<T: Codable>(_: [String: Any?]?) async throws -> T {
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            let index = pending.count
            pending.append(continuation)
            started[index].fulfill()
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func complete(_ index: Int, with result: Result<Data, Error>) {
        let continuation = pending[index]
        pending[index] = nil
        continuation?.resume(with: result)
    }
}

private final class CloudflareDNSURLProtocol: URLProtocol {
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.queryItems?.first(where: { $0.name == "name" })?.value else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        guard components.scheme == "https", components.host == "family.cloudflare-dns.com",
              components.path == "/dns-query", components.queryItems?.count == 2,
              components.queryItems?.last == URLQueryItem(name: "type", value: "A"),
              ["blocked.example", "http-error.example", "malformed.example", "offline.example"].contains(host),
              request.value(forHTTPHeaderField: "Accept") == "application/dns-json" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        if host == "offline.example" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let status = host == "http-error.example" ? 503 : 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        let body = host == "malformed.example" ? "{}" : """
        {"Status":0,"Comment":["EDE(17): Filtered"],"Answer":[{"type":1,"data":"0.0.0.0"}]}
        """
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
