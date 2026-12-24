import AppServices
import XCTest
@testable import ec3730

@MainActor
final class CachedLookupTests: XCTestCase {
    func testExactAllowlistAndInputNormalization() {
        for value in ["zac.gorak.us", "https://zac.gorak.us/ios", "google.com", "https://GOOGLE.COM:443/", "https://apple.com", "https://amazon.com/"] {
            XCTAssertNotNil(CachedLookupPolicy.target(for: CachedLookupPolicy.inputURL(value)), value)
        }
        XCTAssertEqual(CachedLookupPolicy.target(for: CachedLookupPolicy.inputURL("  "))?.absoluteString, "https://google.com/")
        for value in ["http://google.com", "https://www.google.com", "https://google.com/path", "https://google.com/?q=1", "https://google.com/#fragment", "https://user@google.com", "https://google.com:8443", "https://zac.gorak.us/ios/", "https://zac.gorak.us/other", "https://example.com"] {
            XCTAssertNil(CachedLookupPolicy.target(for: CachedLookupPolicy.inputURL(value)), value)
        }
    }

    func testCachedTransportKeepsNormalRequestAndOptsInWithTTLHeader() throws {
        let endpoint = WhoisXml.Endpoint(host: "www.whoisxmlapi.com", path: "/whoisserver/WhoisService",
                                         queryItems: [URLQueryItem(name: "domainName", value: "google.com")],
                                         serviceName: "WHOIS", serviceId: "1", token: "personal-fixture", authenticationKey: "apiKey")
        let liveKey = endpoint.cacheKey
        let liveRequest = try XCTUnwrap(endpoint.request)
        XCTAssertNil(liveRequest.value(forHTTPHeaderField: "x-gateway-cache-ttl"))
        endpoint.serverCacheTarget = URL(string: "https://google.com/")
        let request = try XCTUnwrap(endpoint.request)
        XCTAssertEqual(request.url, liveRequest.url)
        XCTAssertEqual(request.url?.path, "/whoisserver/WhoisService")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-cache-ttl"), "604800")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertNil(request.value(forHTTPHeaderField: "x-gateway-service-token"))
        XCTAssertNotEqual(endpoint.cacheKey, liveKey)
        XCTAssertFalse(endpoint.cacheKey.contains("personal-fixture"))
    }

    func testCachedPOSTPreservesTheProviderPathAndBody() throws {
        let endpoint = try XCTUnwrap(WhoisXMLHostService(.reverseWhois).endpoint(["domain": "google.com"]) as? GatewayDataFeedEndpoint)
        let original = try XCTUnwrap(endpoint.request)
        endpoint.serverCacheTarget = URL(string: "https://google.com/")
        let cached = try XCTUnwrap(endpoint.request)
        XCTAssertEqual(cached.url, original.url)
        XCTAssertEqual(cached.url?.path, "/api/v2")
        XCTAssertEqual(cached.httpMethod, "POST")
        XCTAssertEqual(cached.httpBody, original.httpBody)
        XCTAssertEqual(cached.value(forHTTPHeaderField: "x-gateway-cache-ttl"), "604800")
    }

    func testAllDefaultToolsRunAtZeroBalanceWithoutICloudOrProviderBalanceRequests() async throws {
        let storage = UnavailableCacheTestLedger()
        try await withFixture(storage: storage) {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = HostViewModel(defaults: defaults)
            XCTAssertTrue(model.disabledTools.isEmpty)
            XCTAssertEqual(model.sections.count, 27)
            let sections = model.sections.map(\.sectionModel).filter { $0.service.creditServiceID != nil }
            var localSections = [CachedLocalLookupSpy]()
            // Keep the actual default catalog and stub only the four local tools' network work.
            model.sections = model.sections.map { section in
                let original = section.sectionModel
                guard original.service.creditServiceID == nil else { return section }
                let spy = CachedLocalLookupSpy(original.dataFeed, service: original.service)
                localSections.append(spy)
                return HostViewSection(model: model, sectionModel: spy)
            }
            let target = URL(string: "https://google.com/")!
            XCTAssertEqual(sections.count, 23)
            XCTAssertEqual(model.estimatedCreditCost(for: target), 0)
            XCTAssertGreaterThan(model.estimatedCreditCost(for: URL(string: "https://example.com")), 0)
            for section in sections { XCTAssertTrue(section.canQuery(url: target), section.service.name) }
            for _ in 0 ..< 2 {
                var completed = false
                await model.query(url: target) { outcome in
                    guard case let .completed(errors) = outcome else { return XCTFail("Cached queries must not require the wallet") }
                    XCTAssertTrue(errors.isEmpty, errors.map(\.localizedDescription).joined(separator: "\n"))
                    completed = true
                }
                XCTAssertTrue(completed)
            }
            let lookups = CacheTestProtocol.requests.filter { $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") != nil }
            for section in sections {
                XCTAssertGreaterThanOrEqual(lookups.filter { $0.value(forHTTPHeaderField: "x-gateway-service-id") == section.service.creditServiceID }.count, 2,
                                            "Every new query must consult the server, including \(section.service.name)")
            }
            XCTAssertTrue(lookups.allSatisfy { $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") == "604800" })
            XCTAssertTrue(CacheTestProtocol.requests.allSatisfy { $0.url?.path == "/_gateway/cache" || $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") != nil })
            for request in lookups {
                let id = request.value(forHTTPHeaderField: "x-gateway-service-id")
                if ["whoisxml-reverse-ip", "whoisxml-ip-netblocks", "whoisxml-vpn-proxy-detection"].contains(id) {
                    let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
                    XCTAssertEqual(items?.first { ["ip", "ipAddress"].contains($0.name) }?.value, "192.0.2.1",
                                   "Use the sorted shared DNS snapshot rather than device DNS")
                }
            }
            XCTAssertEqual(storage.calls, 0)
            XCTAssertNil(StoreKitModel.shared.creditBalance)
            XCTAssertFalse(StoreKitModel.shared.hasCheckedEntitlements)
            XCTAssertEqual(localSections.count, 4)
            XCTAssertTrue(localSections.allSatisfy { $0.queryCount == 2 })
            XCTAssertFalse(model.isQuerying)
        }
    }

    func testUnsupportedCacheProtocolStopsBeforeLookupDispatch() async throws {
        try await withFixture {
            for mode in [CacheTestProtocol.Mode.unsupported, .legacy] {
                CacheTestProtocol.reset()
                CacheTestProtocol.mode = mode
                let endpoint = WhoisXml.Endpoint.balanceEndpoint(for: "1", with: nil)
                endpoint.serverCacheTarget = URL(string: "https://google.com/")
                do { _ = try await endpoint.data(using: WhoisXml.session); XCTFail("Expected cache protocol failure") } catch {}
                XCTAssertEqual(CacheTestProtocol.requests.count, 1)
                XCTAssertEqual(CacheTestProtocol.requests.first?.url?.path, "/_gateway/cache")
            }
        }
    }

    func testCachedAddressDependencyIgnoresCustomSavedDNSSettings() async throws {
        let storage = UnavailableCacheTestLedger()
        try await withFixture(storage: storage) {
            var preferences = HostToolPreferences()
            let option = try XCTUnwrap(HostTool.dns.options.first { $0.id == "type" })
            preferences.set("MX", for: .dns, option: option)
            UserDefaults.standard.set(preferences.rawValue, forKey: HostToolPreferences.defaultsKey)

            let _: JSONAny = try await WhoisXMLHostService(.vpnProxy).query([
                "domain": "google.com", "url": URL(string: "https://google.com/")!,
                "toolSettings": HostToolPreferences().configuration(for: .vpnProxy),
            ])
            let dns = try XCTUnwrap(CacheTestProtocol.requests.first { $0.value(forHTTPHeaderField: "x-gateway-service-id") == "26" })
            let items = URLComponents(url: dns.url!, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.first { $0.name == "type" }?.value, "_all")
            XCTAssertTrue(CacheTestProtocol.requests.allSatisfy { $0.url?.path == "/_gateway/cache" || $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") == "604800" })
            XCTAssertEqual(storage.calls, 0)
        }
    }

    func testCachedQueryCannotUseAnEndpointWithoutTheServerCacheContract() async throws {
        try await withFixture {
            let service = DirectCacheTestService(name: "direct", description: "", id: "1")
            do {
                let _: JSONAny = try await service.query(["domain": "google.com", "url": URL(string: "https://google.com/")!])
                XCTFail("A direct endpoint must not receive free lookup dispatch")
            } catch {}
            XCTAssertTrue(CacheTestProtocol.requests.isEmpty)
        }
    }

    func testRejectedFillCanRetryWithoutWalletAccessOrLiveFallback() async throws {
        let storage = UnavailableCacheTestLedger()
        try await withFixture(storage: storage) {
            let service = WhoisXMLService(name: "cache retry", description: "", id: "1")
            let input: [String: Any?] = ["domain": "google.com", "url": URL(string: "https://google.com/")!]
            CacheTestProtocol.mode = .failure
            do {
                let _: JSONAny = try await service.query(input)
                XCTFail("Expected an uncached fill failure")
            } catch {}
            CacheTestProtocol.mode = .hit
            let _: JSONAny = try await service.query(input)
            XCTAssertEqual(storage.calls, 0)
            XCTAssertEqual(CacheTestProtocol.requests.filter { $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") != nil }.count, 2)
            XCTAssertTrue(CacheTestProtocol.requests.allSatisfy { $0.url?.path == "/_gateway/cache" || $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") == "604800" })
        }
    }

    func testUnconfirmedExpiredWrongTTLAndUnavailableResponsesNeverDeliverFreeData() async throws {
        try await withFixture {
            let service = WhoisXMLService(name: "cache test", description: "", id: "1")
            for mode in [CacheTestProtocol.Mode.unconfirmed, .expired, .wrongTTL, .failure] {
                CacheTestProtocol.mode = mode
                do {
                    let _: JSONAny = try await service.query(["domain": "google.com", "url": URL(string: "https://google.com/")!])
                    XCTFail("Expected a confirmed fresh cache response")
                } catch {}
            }
            XCTAssertEqual(CacheTestProtocol.requests.filter { $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") != nil }.count, 4)
        }
    }

    private func withFixture(storage: UnavailableCacheTestLedger = UnavailableCacheTestLedger(), operation: () async throws -> Void) async throws {
        let store = StoreKitModel.shared
        let authentication = GatewayDataFeedEndpoint.authenticationProvider
        let whoisSession = WhoisXml.session
        let googleSession = GoogleWebRisk.session
        let whoisKey = WhoisXml.current.userKey
        let googleKey = GoogleWebRisk.current.userKey
        let toolDefaults = UserDefaults.standard.object(forKey: HostToolPreferences.defaultsKey)
        UserDefaults.standard.removeObject(forKey: HostToolPreferences.defaultsKey)
        StoreKitModel.shared = StoreKitModel(wallet: CreditWallet(storage: storage), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        GatewayDataFeedEndpoint.authenticationProvider = { .developerKey("cache-fixture-developer-key") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CacheTestProtocol.self]
        let session = URLSession(configuration: configuration)
        WhoisXml.session = session
        GoogleWebRisk.session = session
        WhoisXml.current.userKey = nil
        GoogleWebRisk.current.userKey = nil
        CacheTestProtocol.reset()
        defer {
            session.invalidateAndCancel()
            WhoisXml.session = whoisSession
            GoogleWebRisk.session = googleSession
            WhoisXml.current.userKey = whoisKey
            GoogleWebRisk.current.userKey = googleKey
            UserDefaults.standard.set(toolDefaults, forKey: HostToolPreferences.defaultsKey)
            GatewayDataFeedEndpoint.authenticationProvider = authentication
            StoreKitModel.shared = store
        }
        try await operation()
    }
}

@MainActor
private final class CachedLocalLookupSpy: HostSectionModel {
    var queryCount = 0

    override func query(url: URL? = nil) async throws -> Data {
        queryCount += 1
        latestQueriedUrl = url
        latestQueryDate = .now
        let data = Data("{}".utf8)
        latestData = data
        return data
    }
}

private final class DirectCacheTestService: WhoisXMLService {
    override func endpoint(_: [String: Any?]?) -> DataFeedEndpoint? {
        DataFeedEndpoint(host: "provider.example", path: "/lookup")
    }
}

private final class UnavailableCacheTestLedger: CreditLedgerStorage {
    var calls = 0
    func accountToken() async throws -> UUID { calls += 1; throw CreditError.unavailable }
    func snapshot() async throws -> CreditBalanceSnapshot { calls += 1; throw CreditError.unavailable }
    func apply(_: CreditLedgerMutation) async throws -> CreditLedgerResult { calls += 1; throw CreditError.unavailable }
}

private final class CacheTestProtocol: URLProtocol {
    enum Mode { case hit, unsupported, legacy, unconfirmed, expired, wrongTTL, failure }
    private static let lock = NSLock()
    private static var recorded = [URLRequest]()
    static var mode = Mode.hit
    static var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return recorded }
    static func reset() { lock.lock(); defer { lock.unlock() }; recorded = []; mode = .hit }
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lock.lock(); Self.recorded.append(request); Self.lock.unlock()
        let url = request.url!
        let capability = url.path == "/_gateway/cache"
        var headers = [String: String]()
        let status: Int
        var data = Data()
        if capability {
            status = Self.mode == .unsupported ? 404 : 204
            headers["x-gateway-cache-version"] = Self.mode == .legacy ? "1" : "2"
        } else {
            status = Self.mode == .failure ? 503 : 200
            let tool = request.value(forHTTPHeaderField: "x-gateway-service-id") ?? ""
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-cache-ttl"), "604800")
            headers["x-gateway-cache-status"] = Self.mode == .unconfirmed ? nil : "HIT"
            let expiration = Int(Date.now.timeIntervalSince1970) + (Self.mode == .expired ? -1 : 600)
            headers["x-gateway-cache-expires-at"] = String(expiration)
            headers["x-gateway-cache-fetched-at"] = String(expiration - (Self.mode == .wrongTTL ? 60 : 604_800))
            let audit = #"{"createdDate":"2026-01-01","updatedDate":"2026-01-01"}"#
            if tool == "1" {
                data = Data("{\"WhoisRecord\":{\"audit\":\(audit),\"registryData\":{\"audit\":\(audit),\"domainName\":\"google.com\",\"parseCode\":0,\"rawText\":\"\",\"whoisServer\":\"\"}}}".utf8)
            } else if tool == "26" {
                let records = ["192.0.2.2", "192.0.2.1"].map { ["type": 1, "dnsType": "A", "name": "google.com", "ttl": 300, "rRsetType": 1, "rawText": $0, "address": $0] as [String: Any] }
                let recordsJSON = String(data: try! JSONSerialization.data(withJSONObject: records), encoding: .utf8)!
                data = Data("{\"DNSData\":{\"domainName\":\"google.com\",\"types\":[1],\"dnsTypes\":\"_all\",\"audit\":\(audit),\"dnsRecords\":\(recordsJSON)}}".utf8)
            } else if tool == "whoisxml-website-screenshot" {
                let fixture = try! JSONDecoder().decode([String: String].self, from: Data(WhoisXMLHostAPI.screenshot.demoJSON.utf8))
                data = Data(fixture["imageBase64"]!.utf8)
            } else { data = Data("{}".utf8) }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !data.isEmpty { client?.urlProtocol(self, didLoad: data) }
        client?.urlProtocolDidFinishLoading(self)
    }
}
