import AppServices
import XCTest
@testable import ec3730

final class GatewayTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // Mocked transport tests must not inherit the developer's simulator credential.
        let originalAuthentication = GatewayDataFeedEndpoint.authenticationProvider
        GatewayDataFeedEndpoint.authenticationProvider = { .appAttest }
        addTeardownBlock {
            GatewayDataFeedEndpoint.authenticationProvider = originalAuthentication
        }
    }

    func testDeveloperCredentialIsLimitedToDebugSimulatorBuilds() {
        #if DEBUG && !targetEnvironment(simulator)
            XCTAssertEqual(GatewayDataFeedEndpoint.appId, "netutils-development")
        #else
            XCTAssertEqual(GatewayDataFeedEndpoint.appId, "netutils")
        #endif
        let authentication = GatewayDataFeedEndpoint.authentication(environment: ["NETUTILS_GATEWAY_DEVELOPER_KEY": "test-developer-key"])
        #if DEBUG && targetEnvironment(simulator)
            guard case let .developerKey(key) = authentication else { return XCTFail("Expected injected simulator credential") }
            XCTAssertEqual(key, "test-developer-key")
        #else
            guard case .appAttest = authentication else { return XCTFail("Device and release builds require App Attest") }
        #endif
        guard case .appAttest = GatewayDataFeedEndpoint.authentication(environment: [:]) else {
            return XCTFail("A missing credential must require App Attest")
        }
    }

    func testWhoisNameServersAllowOmittedRawText() throws {
        let current = try RegistryDataNameServers(#"{"hostNames":["ns1.example.com"],"ips":[]}"#)
        XCTAssertEqual(current.hostNames, ["ns1.example.com"])
        XCTAssertNil(current.rawText)

        let legacy = try RegistryDataNameServers(#"{"hostNames":["ns1.example.com"],"rawText":"ns1.example.com"}"#)
        XCTAssertEqual(legacy.rawText, "ns1.example.com")
        XCTAssertNil(legacy.with(rawText: .some(nil)).rawText)
    }

    func testGatewayRequestPreservesRoutingAndApplicationMetadataWithoutDeviceLookup() throws {
        let endpoint = GatewayDataFeedEndpoint(host: "provider.example", path: "/api/v1",
                                               queryItems: [URLQueryItem(name: "search", value: "one & two/+"),
                                                            URLQueryItem(name: "type", value: "A"),
                                                            URLQueryItem(name: "type", value: "AAAA")],
                                               serviceName: "Fixture", serviceId: "fixture", token: "personal-fixture", authenticationKey: "apiKey")
        let upstream = try XCTUnwrap(URLComponents(url: XCTUnwrap(endpoint.url), resolvingAgainstBaseURL: false))
        let request = try XCTUnwrap(endpoint.request)
        let routed = try XCTUnwrap(URLComponents(url: XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(routed.scheme, "https")
        XCTAssertEqual(routed.host, "gateway-service.app")
        XCTAssertEqual(routed.percentEncodedPath, upstream.percentEncodedPath)
        XCTAssertEqual(routed.percentEncodedQuery, upstream.percentEncodedQuery)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-app-id"), GatewayDataFeedEndpoint.appId)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-host"), "provider.example")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-name"), "Fixture")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-id"), "fixture")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-auth-type"), "QUERY")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-auth-key"), "apiKey")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-token"), "personal-fixture")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-bundle-identifier"), Bundle.main.bundleIdentifier)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-bundle-version"), Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
        XCTAssertNil(request.value(forHTTPHeaderField: "x-gateway-identifier-for-vendor"))
    }

    func testWhoisToolsRouteToTheirUpstreamProducts() throws {
        let cases: [(WhoisXMLService, String, String)] = [
            (WhoisXml.whoisService, "www.whoisxmlapi.com", "/whoisserver/WhoisService"),
            (WhoisXml.dnsService, "www.whoisxmlapi.com", "/whoisserver/DNSService"),
            (WhoisXml.reputationService, "domain-reputation.whoisxmlapi.com", "/api/v1"),
            (WhoisXml.contactsService, "website-contacts.whoisxmlapi.com", "/api/v1"),
            (WhoisXml.CategorizationService, "website-categorization.whoisxmlapi.com", "/api/v3"),
            (WhoisXml.GeoLocationService, "ip-geolocation.whoisxmlapi.com", "/api/v1"),
        ]
        for (service, host, path) in cases {
            let endpoint = try XCTUnwrap(try service.endpoint(["domain": "example.com", "url": XCTUnwrap(URL(string: "https://example.com"))]))
            let request = try XCTUnwrap(endpoint.request)
            XCTAssertEqual(request.url?.host, "gateway-service.app")
            XCTAssertEqual(request.url?.path, path)
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-host"), host)
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-id"), service.id)
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-auth-key"), "apiKey")
            let query = try XCTUnwrap(try URLComponents(url: XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertFalse(query.contains { ["api", "apiKey", "identifierForVendor", "bundleIdentifier"].contains($0.name) })
            if service == WhoisXml.GeoLocationService {
                XCTAssertTrue(query.contains(URLQueryItem(name: "domain", value: "example.com")))
            }
        }
    }

    func testUserKeyStaysInHeaderAndSeparatesCachedResults() throws {
        let first = WhoisXml.Endpoint.balanceEndpoint(for: "26", with: "first-test-key")
        let second = WhoisXml.Endpoint.balanceEndpoint(for: "26", with: "second-test-key")
        let request = try XCTUnwrap(first.request)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-token"), "first-test-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-host"), "user.whoisxmlapi.com")
        XCTAssertFalse(try XCTUnwrap(request.url).absoluteString.contains("first-test-key"))
        XCTAssertNotEqual(first.cacheKey, second.cacheKey)
        XCTAssertNil(WhoisXml.Endpoint.balanceEndpoint(for: "26", with: nil).request?.value(forHTTPHeaderField: "x-gateway-service-token"))
    }

    func testWebRiskPreservesURLAndRepeatedThreatParameters() throws {
        let uri = "https://example.com/a%20b?q=one&next=https://example.org/?x=2#fragment"
        let request = try XCTUnwrap(GoogleWebRisk.Endpoint.lookup(uri: uri)?.request)
        let query = try XCTUnwrap(try URLComponents(url: XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.first { $0.name == "uri" }?.value, uri)
        XCTAssertEqual(query.filter { $0.name == "threatTypes" }.count, 3)
        XCTAssertEqual(request.url?.path, "/v1/uris:search")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-host"), "webrisk.googleapis.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-auth-key"), "key")
    }

    @MainActor
    func testBalanceAndLookupTravelThroughGateway() async throws {
        let ledger = MemoryCreditLedgerStorage()
        _ = try await ledger.apply(.grant(id: "fixture", amount: 100, revoked: false, date: .now))
        let savedStore = StoreKitModel.shared
        StoreKitModel.shared = StoreKitModel(wallet: CreditWallet(storage: ledger))
        defer { StoreKitModel.shared = savedStore }
        let originalIdentity = GatewayDataFeedEndpoint.identity
        GatewayDataFeedEndpoint.identity = try .success(testIdentity())
        defer { GatewayDataFeedEndpoint.identity = originalIdentity }
        let original = WhoisXml.session
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatewayURLProtocol.self]
        let session = URLSession(configuration: configuration)
        WhoisXml.session = session
        defer {
            WhoisXml.session = original
            session.invalidateAndCancel()
        }
        let service = WhoisXMLService(name: "Gateway test", description: "", id: "1")
        let result: Fixture = try await service.query(["domain": "example.com"])
        XCTAssertEqual(result.value, 42)
        let balance = try await service.balance(for: nil)
        XCTAssertEqual(balance, 100)
    }

    func testGatewayHTTPFailureIsReportedBeforeDecoding() async throws {
        let originalIdentity = GatewayDataFeedEndpoint.identity
        GatewayDataFeedEndpoint.identity = try .success(testIdentity())
        defer { GatewayDataFeedEndpoint.identity = originalIdentity }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatewayURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let endpoint = GatewayDataFeedEndpoint(host: "example.com", path: "/denied", queryItems: [],
                                               serviceName: "test", serviceId: "test", token: nil, authenticationKey: "key")
        do {
            _ = try await endpoint.data(using: session)
            XCTFail("Expected gateway denial")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("401"))
        }
    }

    func testUnsupportedAttestationDoesNotFallBackToUnsignedRequest() async throws {
        let originalIdentity = GatewayDataFeedEndpoint.identity
        GatewayDataFeedEndpoint.identity = try .success(testIdentity(supported: false))
        defer { GatewayDataFeedEndpoint.identity = originalIdentity }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatewayURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let endpoint = WhoisXml.Endpoint.balanceEndpoint(for: "1", with: nil)
        do {
            _ = try await endpoint.data(using: session)
            XCTFail("Expected app verification to be required")
        } catch let DataFeedError.custom(description, _, _, _) {
            XCTAssertEqual(description, "App verification is unavailable on this device.")
        }
    }

    private func testIdentity(supported: Bool = true) throws -> AppAttestIdentity {
        try AppAttestIdentity(appId: GatewayDataFeedEndpoint.appId, scope: UUID().uuidString,
                              service: TestAppAttestService(supported: supported), keyStore: TestAppAttestKeyStore())
    }

    private struct Fixture: Codable { let value: Int }
}

private struct TestAppAttestService: AppAttestService {
    let supported: Bool
    func isSupported() async -> Bool { supported }
    func generateKey() async throws -> String { "test-key-id" }
    func attestKey(_: String, clientDataHash _: Data) async throws -> Data { Data("test-attestation".utf8) }
    func generateAssertion(_: String, clientDataHash _: Data) async throws -> Data { Data("test-assertion".utf8) }
}

private actor TestAppAttestKeyStore: AppAttestKeyStore {
    var key: AppAttestKey?
    func load(namespace _: String) async throws -> AppAttestKey? { key }
    func save(_ key: AppAttestKey?, namespace _: String) async throws { self.key = key }
}

private final class GatewayURLProtocol: URLProtocol {
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        if let url = request.url, url.host == "gateway-service.app", url.path.hasPrefix("/_gateway/auth/") {
            let challenge = url.path.hasSuffix("/challenge")
            let body = (try? JSONSerialization.jsonObject(with: requestBody())) as? [String: String]
            let registered = body?["purpose"] == "assertion"
            let response = HTTPURLResponse(url: url, statusCode: challenge ? 200 : 204, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if challenge {
                client?.urlProtocol(self, didLoad: Data("{\"challenge\":\"test-challenge\",\"registered\":\(registered),\"expiresIn\":300}".utf8))
            }
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        guard let url = request.url, url.host == "gateway-service.app",
              request.value(forHTTPHeaderField: "x-gateway-service-auth-type") == "QUERY",
              request.value(forHTTPHeaderField: "x-gateway-app-id") == GatewayDataFeedEndpoint.appId,
              request.value(forHTTPHeaderField: "x-gateway-app-attest-key-id") == "test-key-id",
              request.value(forHTTPHeaderField: "x-gateway-app-attest-assertion") != nil,
              request.value(forHTTPHeaderField: "x-gateway-app-attest-challenge") == "test-challenge",
              request.value(forHTTPHeaderField: "x-gateway-developer-key") == nil else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let balance = url.path == "/service/account-balance"
        let host = balance ? "user.whoisxmlapi.com" : "www.whoisxmlapi.com"
        let denied = url.path == "/denied"
        guard denied || request.value(forHTTPHeaderField: "x-gateway-service-host") == host else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: denied ? 401 : 200, httpVersion: nil, headerFields: nil)!
        let body = balance ? #"{"data":[{"credits":100}]}"# : #"{"value":42}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func requestBody() -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}

/// Opt-in device integration test. Uses the app's real identity and default gateway secrets.
final class GatewayDeviceIntegrationTests: XCTestCase {
    func testLiveAppAttestAcrossGatewayServices() async throws {
        #if targetEnvironment(simulator)
            throw XCTSkip("Real App Attest requires a physical device.")
        #else
            try XCTSkipUnless(ProcessInfo.processInfo.environment["NETUTILS_LIVE_GATEWAY"] == "1")
            guard case .appAttest = GatewayDataFeedEndpoint.authentication() else {
                return XCTFail("Physical devices must use App Attest.")
            }
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let services: [(WhoisXMLService, String)] = [
                (WhoisXml.whoisService, "WhoisRecord"),
                (WhoisXml.dnsService, "DNSData"),
                (WhoisXml.reputationService, "reputationScore"),
                (WhoisXml.contactsService, "domainName"),
                (WhoisXml.GeoLocationService, "ip"),
                (WhoisXml.CategorizationService, "categories"),
            ]
            for (service, resultKey) in services {
                let balance = WhoisXml.Endpoint.balanceEndpoint(for: service.id, with: nil)
                let balanceData = try await balance.data(using: session)
                let balanceJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: balanceData) as? [String: Any])
                let credits = try XCTUnwrap(balanceJSON["data"] as? [[String: Any]])
                XCTAssertNotNil(credits.first?["credits"] as? Int, service.name)

                let source = try XCTUnwrap(try service.endpoint(["domain": "example.com", "url": XCTUnwrap(URL(string: "https://example.com"))]) as? GatewayDataFeedEndpoint)
                // Always test the gateway's stored credential, independent of the device's user key.
                let endpoint = GatewayDataFeedEndpoint(host: source.host, path: source.path, queryItems: source.queryItems,
                                                       serviceName: source.serviceName, serviceId: source.serviceId,
                                                       token: nil, authenticationKey: source.authenticationKey)
                let data = try await endpoint.data(using: session)
                let result = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                XCTAssertNotNil(result[resultKey], service.name)
            }
            for (uri, detectsMalware) in [("https://example.com", false), ("http://testsafebrowsing.appspot.com/s/malware.html", true)] {
                let source = try XCTUnwrap(GoogleWebRisk.Endpoint.lookup(uri: uri))
                let endpoint = GatewayDataFeedEndpoint(host: source.host, path: source.path, queryItems: source.queryItems,
                                                       serviceName: source.serviceName, serviceId: source.serviceId,
                                                       token: nil, authenticationKey: source.authenticationKey)
                let data = try await endpoint.data(using: session)
                let result = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let threat = result["threat"] as? [String: Any]
                if detectsMalware {
                    XCTAssertTrue((threat?["threatTypes"] as? [String])?.contains("MALWARE") == true)
                } else {
                    XCTAssertNil(threat)
                }
            }
        #endif
    }
}
