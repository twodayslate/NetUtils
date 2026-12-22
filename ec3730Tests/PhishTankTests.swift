import UIKit
import XCTest
@testable import ec3730

final class PhishTankTests: XCTestCase {
    func testResponseStatesAndFlagFormats() throws {
        let cases: [(String, PhishTankRecord.Status)] = [
            (#""in_database":false"#, .notListed),
            (#""in_database":true,"verified":"y","valid":"y""#, .phishing),
            (#""in_database":true,"verified":true,"valid":true"#, .phishing),
            (#""in_database":true,"verified":"y","valid":"n""#, .notPhishing),
            (#""in_database":true,"verified":true,"valid":false"#, .notPhishing),
            (#""in_database":true,"verified":"n","valid":"y""#, .pending),
            (#""in_database":true,"verified":true"#, .pending),
            (#""in_database":true"#, .pending),
        ]
        for (fields, expected) in cases {
            let record = try decode(#"{"results":{"url":"https://example.org/",\#(fields)}}"#)
            XCTAssertEqual(record.results.status, expected, fields)
            let restored = try JSONDecoder().decode(PhishTankRecord.self, from: JSONEncoder().encode(record))
            XCTAssertEqual(restored.results.status, expected)
        }
    }

    func testMalformedResponsesAreNotTreatedAsUnlisted() {
        for response in [
            "{}", "not JSON", #"{"errortext":"Invalid API key"}"#,
            #"{"results":{"url":"https://example.org/"}}"#,
            #"{"results":{"url":"https://example.org/","in_database":"unknown"}}"#,
            #"{"results":{"url":"https://example.org/","in_database":true,"valid":"maybe"}}"#,
        ] {
            XCTAssertThrowsError(try decode(response), response)
        }
    }

    func testRequestUsesHTTPSPostAndPreservesFullURLAndKey() throws {
        let service = PhishTank.LookupService(apiKey: { "key+&= value" })
        let targetURI = "https://example.org:8443/a%20b?email=a+b@example.org&next=%2Flogin#fragment"
        let request = try service.request(["uri": targetURI])
        XCTAssertEqual(request.url?.absoluteString, "https://checkurl.phishtank.com/checkurl/")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertTrue(try XCTUnwrap(request.value(forHTTPHeaderField: "User-Agent")).contains("NetUtils"))
        XCTAssertEqual(
            try formFields(request),
            ["url": targetURI, "format": "json", "app_key": "key+&= value"]
        )
        XCTAssertNil(request.url?.query, "URL and key belong in the body")
    }

    func testKeyIsOptionalAndInvalidURLsAreRejected() throws {
        for apiKey in [nil, "", " \n"] as [String?] {
            let service = PhishTank.LookupService(apiKey: { apiKey })
            let request = try service.request(["uri": "https://example.org/"])
            XCTAssertNil(try formFields(request)["app_key"])
        }
        let service = PhishTank.LookupService(apiKey: { nil })
        XCTAssertNil(service.endpoint(nil))
        for targetURI in [
            "",
            "example.org",
            "file:///tmp/example",
            "ftp://example.org/",
            "https:///",
            "mailto:a@example.org",
        ] {
            XCTAssertNil(service.endpoint(["uri": targetURI]), targetURI)
            XCTAssertThrowsError(try service.request(["uri": targetURI]), targetURI)
        }
    }

    func testHTTPNetworkAndDecodingErrorsPropagate() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let service = PhishTank.LookupService(session: session, apiKey: { nil })
        let record: PhishTankRecord = try await service.query(["uri": "https://example.org/"])
        XCTAssertEqual(record.results.status, .notListed)
        for host in [
            "rate.example",
            "rate429.example",
            "denied.example",
            "error.example",
            "offline.example",
            "malformed.example",
        ] {
            do {
                let _: PhishTankRecord = try await service.query(["uri": "https://\(host)/"])
                XCTFail("Expected failure for \(host)")
            } catch {
                switch host {
                case "rate.example", "rate429.example":
                    guard case .rateLimited? = error as? PhishTank.LookupError
                    else { return XCTFail("\(error)") }
                case "denied.example":
                    guard case .accessDenied? = error as? PhishTank.LookupError
                    else { return XCTFail("\(error)") }
                case "error.example":
                    guard case .httpStatus(503)? = error as? PhishTank.LookupError
                    else { return XCTFail("\(error)") }
                case "offline.example":
                    XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
                default:
                    XCTAssertTrue(error is DecodingError)
                }
            }
        }
    }

    @MainActor
    func testSectionQueriesCompleteURLAndClearsResultsOnFailure() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let service = PhishTank.LookupService(session: session, apiKey: { nil })
        let model = PhishTankSectionModel(PhishTank.current, service: service)
        let targetURL =
            try XCTUnwrap(URL(string: "https://example.org:8443/login?email=a+b&next=%2F#fragment"))
        let data = try await model.query(url: targetURL)
        XCTAssertTrue(model.canQuery)
        XCTAssertEqual(
            try JSONDecoder().decode(PhishTankRecord.self, from: data).results.checkedURL,
            targetURL.absoluteString
        )
        XCTAssertEqual(model.latestQueriedUrl, targetURL)
        XCTAssertNotNil(model.latestQueryDate)
        XCTAssertEqual(model.content.first?.json["Status"] as? String, "Not listed in PhishTank")
        XCTAssertNotNil(model.dataToCopy)
        do {
            _ = try await model.query(url: URL(string: "https://denied.example/"))
            XCTFail("Expected access failure")
        } catch {
            XCTAssertTrue(model.content.isEmpty)
            XCTAssertNil(model.latestData)
            XCTAssertNil(model.dataToCopy)
        }
    }

    @MainActor
    func testSavedResultAndDemoRestoreAllReportFields() throws {
        let model = PhishTankSectionModel()
        let data = try XCTUnwrap(model.initDemoData())
        let record = try JSONDecoder().decode(PhishTankRecord.self, from: data)
        XCTAssertEqual(record.results.status, .phishing)
        XCTAssertEqual(record.results.phishID, "11728")
        XCTAssertEqual(record.results.submittedAt, "2006-10-01T02:28:46+00:00")
        XCTAssertEqual(model.content.first?.json["Status"] as? String, "Verified phishing")
        XCTAssertTrue(model.content
            .contains {
                $0.json["Report"] as? String == "https://phishtank.org/phish_detail.php?phish_id=11728"
            })

        let context = PersistenceController(inMemory: true).container.viewContext
        let result = HostData(context: context, service: model.service, data: data)
        let group = HostDataGroup(context: context, url: model.demoUrl, data: [result])
        let restored = try XCTUnwrap(HostSectionModel.configure(with: result, group: group))
        XCTAssertTrue(restored is PhishTankSectionModel)
        XCTAssertEqual(restored.content, model.content)
        XCTAssertEqual(restored.latestQueriedUrl, group.url)
        XCTAssertEqual(restored.latestQueryDate, group.date)
        XCTAssertEqual(try decode(XCTUnwrap(restored.dataToCopy)).results.phishID, "11728")

        let stringID =
            try decode(#"{"results":{"url":"https://example.org/","in_database":true,"phish_id":"12345"}}"#)
        XCTAssertEqual(stringID.results.phishID, "12345")
    }

    @MainActor
    func testSaveCommitsAndClearsKeyWhileFieldIsStillEditing() throws {
        let feed = TestPhishTankFeed()
        let controller = DataFeedUserApiKeyTableViewController(subscriber: feed)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        controller.view.layoutIfNeeded()
        let cell = try XCTUnwrap(controller.tableView.cellForRow(at: IndexPath(
            row: 0,
            section: 0
        )) as? InputTableViewCell)
        XCTAssertEqual(cell.input.autocapitalizationType, .none)
        XCTAssertTrue(cell.input.becomeFirstResponder())
        cell.input.text = "key+&=value"
        controller.save(nil)
        XCTAssertEqual(feed.userKey, "key+&=value")
        XCTAssertTrue(cell.input.becomeFirstResponder())
        cell.input.text = "   "
        controller.save(nil)
        XCTAssertNil(feed.userKey)
    }

    @MainActor
    func testToolRegistrationVisibilityAndDisable() throws {
        let suite = "PhishTankTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: defaults)
        XCTAssertTrue(model.sections.contains { $0.sectionModel is PhishTankSectionModel })
        model.setToolVisibility("PhishTank", isVisible: false)
        XCTAssertTrue(model.sections.contains { $0.sectionModel is PhishTankSectionModel })
        XCTAssertFalse(model.visibleSections.contains { $0.sectionModel is PhishTankSectionModel })
        model.setToolEnabled("PhishTank", isEnabled: false)
        XCTAssertFalse(model.sections.contains { $0.sectionModel is PhishTankSectionModel })
    }

    @MainActor
    func testSupersededAndCancelledResponsesCannotRestoreStaleResults() async throws {
        let started = [expectation(description: "Older query"), expectation(description: "Newer query")]
        let service = DeferredPhishTankService(started: started)
        let model = PhishTankSectionModel(PhishTank.current, service: service)
        let older = Task { try await model.query(url: URL(string: "https://old.example/")) }
        await fulfillment(of: [started[0]], timeout: 5)
        let newer = Task { try await model.query(url: URL(string: "https://new.example/")) }
        await fulfillment(of: [started[1]], timeout: 5)
        await service.complete(1)
        let newestData = try await newer.value
        await service.complete(0)
        do {
            _ = try await older.value
            XCTFail("Expected superseded query to be cancelled")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(model.latestData, newestData)
        XCTAssertEqual(model.latestQueriedUrl?.host, "new.example")

        let cancelledStart = expectation(description: "Cancelled query")
        let cancelledService = DeferredPhishTankService(started: [cancelledStart])
        let cancelledModel = PhishTankSectionModel(PhishTank.current, service: cancelledService)
        let cancelled = Task { try await cancelledModel.query(url: URL(string: "https://old.example/")) }
        await fulfillment(of: [cancelledStart], timeout: 5)
        cancelled.cancel()
        await cancelledService.complete(0)
        do {
            _ = try await cancelled.value
            XCTFail("Expected cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(cancelledModel.content.isEmpty)
        XCTAssertNil(cancelledModel.latestData)
    }

    private func decode(_ json: String) throws -> PhishTankRecord {
        try JSONDecoder().decode(PhishTankRecord.self, from: Data(json.utf8))
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PhishTankURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

private final class TestPhishTankFeed: DataFeed {
    let name = "PhishTank test feed"
    let webpage = URL(string: "https://phishtank.org/api_info.php")!
    var userKey: String?
}

private func formFields(_ request: URLRequest) throws -> [String: String] {
    let data: Data
    if let body = request.httpBody {
        data = body
    } else if let stream = request.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 1024)
        var body = Data()
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            body.append(contentsOf: buffer.prefix(count))
        }
        data = body
    } else { throw URLError(.badURL) }
    var components = URLComponents()
    components.percentEncodedQuery = String(data: data, encoding: .utf8)
    return Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
}

private final class PhishTankURLProtocol: URLProtocol {
    override static func canInit(with _: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let endpointURL = request.url, let fields = try? formFields(request),
              let targetURI = fields["url"],
              let host = URL(string: targetURI)?.host,
              endpointURL.absoluteString == "https://checkurl.phishtank.com/checkurl/",
              request.httpMethod == "POST", fields["format"] == "json" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        if host == "offline.example" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let statuses = [
            "rate.example": 509,
            "rate429.example": 429,
            "denied.example": 403,
            "error.example": 503,
        ]
        let response = HTTPURLResponse(
            url: endpointURL,
            statusCode: statuses[host] ?? 200,
            httpVersion: nil,
            headerFields: nil
        )!
        let result: [String: Any] = ["results": ["url": targetURI, "in_database": false]]
        guard let data = try? JSONSerialization.data(withJSONObject: result) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: host == "malformed.example" ? Data("{}".utf8) : data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Allows responses to arrive out of order, even after cancellation.
private actor DeferredPhishTankService: Service {
    let name = "PhishTank"
    let description = "Deferred phishing lookup"
    private let started: [XCTestExpectation]
    private var pending = [CheckedContinuation<Data, Error>]()

    init(started: [XCTestExpectation]) { self.started = started }
    nonisolated func endpoint(_: [String: Any?]?) -> DataFeedEndpoint? { nil }

    func query<T: Codable>(_: [String: Any?]?) async throws -> T {
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            pending.append(continuation)
            started[pending.count - 1].fulfill()
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func complete(_ index: Int) {
        pending[index]
            .resume(returning: Data(#"{"results":{"url":"https://example.org/","in_database":false}}"#.utf8))
    }
}
