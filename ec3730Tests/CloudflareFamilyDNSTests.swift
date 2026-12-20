import CoreData
import XCTest
@testable import ec3730

final class CloudflareFamilyDNSTests: XCTestCase {
    private let blockedJSON = """
    {"Status":0,"TC":false,"Answer":[{"type":5,"data":"alias.example."},{"type":1,"data":"0.0.0.0"}]}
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
        {"Status":0,"Answer":[{"type":1,"data":"0.0.0.0"}]}
        """
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
