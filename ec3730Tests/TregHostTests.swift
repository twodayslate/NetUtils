import AppServices
import CoreData
import XCTest
@testable import ec3730

@MainActor
final class TregHostTests: XCTestCase {
    func testUpgradePreservesBasicSelectionAndLaterTregChoices() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let previousPaid = HostTool.allCases.filter { $0.isPaid && TregHostAPI(rawValue: $0.rawValue) == nil }
        defaults.set(previousPaid.map(\.serviceName), forKey: HostViewModel.disabledToolsKey)
        let upgraded = HostViewModel(defaults: defaults)
        XCTAssertFalse(upgraded.hasPaidTools())
        XCTAssertEqual(upgraded.estimatedCreditCost, 0)
        upgraded.setToolEnabled(TregHostAPI.tregMailSecurity.name, isEnabled: true)
        let reopened = HostViewModel(defaults: defaults)
        XCTAssertTrue(reopened.sections.contains { $0.sectionModel.service.hostTool == .tregMailSecurity })
        XCTAssertEqual(reopened.estimatedCreditCost, 10)
    }

    func testGatewayRoutingAndBoundedBodies() throws {
        for api in TregHostAPI.allCases {
            let endpoint = try TregEndpoint(api: api, host: "example.net", token: "personal+&=key")
            let request = try XCTUnwrap(endpoint.request)
            XCTAssertEqual(request.url?.host, "gateway-service.app")
            XCTAssertEqual(request.url?.path, "/call/" + api.endpointID)
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-host"), "treg.to")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-auth-type"), "HEADER")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-auth-key"), "X-Treg-Token")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-token"), "personal+&=key")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-id"), api.serviceID)
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Treg-Token"))
            XCTAssertFalse(try XCTUnwrap(request.url?.absoluteString.contains("personal")))
            if api == .tregSearchTraffic {
                XCTAssertEqual(request.httpMethod, "GET")
                let query = try URLComponents(url: XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems
                XCTAssertEqual(query, [.init(name: "domain", value: "example.net"), .init(name: "countryCode", value: "US"), .init(name: "pastNMonths", value: "1")])
            } else {
                XCTAssertEqual(request.httpMethod, "POST")
                let body = try XCTUnwrap(request.httpBody)
                let expected = try JSONSerialization.data(withJSONObject: XCTUnwrap(api.body(host: "example.net")), options: .sortedKeys)
                XCTAssertEqual(body, expected)
                XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("personal"))
            }
            XCTAssertNotEqual(endpoint.cacheKey, try TregEndpoint(api: api, host: "other.net", token: "personal+&=key").cacheKey)
            XCTAssertNotEqual(endpoint.cacheKey, try TregEndpoint(api: api, host: "example.net", token: nil).cacheKey)
        }
    }

    func testEveryHostedToolChargesOnceAndLocalCacheIsFree() async throws {
        try await withFixture(balance: 100) { _ in
            for api in TregHostAPI.allCases {
                let service = TregHostService(api: api)
                let input: [String: Any?] = ["url": URL(string: "https://example.net/private?key=discard#fragment")!]
                let before = try XCTUnwrap(StoreKitModel.shared.creditBalance)
                let _: JSONAny = try await service.query(input)
                XCTAssertEqual(StoreKitModel.shared.creditBalance, before - apiCost(api))
                let _: JSONAny = try await service.query(input)
                XCTAssertEqual(StoreKitModel.shared.creditBalance, before - apiCost(api))
            }
            XCTAssertEqual(TregTestProtocol.requests.count, 4)
            XCTAssertEqual(StoreKitModel.shared.creditBalance, 10)
        }
    }

    func testInsufficientCreditsStopsBeforeNetwork() async throws {
        try await withFixture(balance: 0) { _ in
            for api in TregHostAPI.allCases {
                do {
                    let _: JSONAny = try await TregHostService(api: api).query(["url": URL(string: "https://example.net")!])
                    XCTFail("An unfunded lookup must fail")
                } catch {
                    XCTAssertEqual(error as? CreditError, .insufficientBalance(required: apiCost(api), available: 0))
                }
            }
            XCTAssertTrue(TregTestProtocol.requests.isEmpty)
        }
    }

    func testHTTPProviderAndMalformedErrorsReleaseCredits() async throws {
        try await withFixture(balance: 100) { _ in
            let failures: [(TregHostAPI, Int, String)] = [
                (.tregMailSecurity, 402, #"{"error":"payment required"}"#),
                (.tregMailSecurity, 200, #"{"success":false,"rows":[]}"#),
                (.tregDomainAuthority, 200, #"{"error":{"message":"denied"}}"#),
                (.tregBacklinks, 200, #"{"status_code":20000,"tasks":[{"status_code":40200,"result":null}]}"#),
                (.tregSearchTraffic, 200, #"{"message":"bad input"}"#),
                (.tregMailSecurity, 200, #"{"rows":[null]}"#),
                (.tregDomainAuthority, 200, "not json"),
                (.tregSearchTraffic, 202, #"{"task_id":"pending"}"#),
            ]
            for (api, status, json) in failures {
                TregTestProtocol.status = status
                TregTestProtocol.payload = Data(json.utf8)
                do {
                    let _: JSONAny = try await TregHostService(api: api).query(["url": URL(string: "https://example.net")!])
                    XCTFail("Invalid result must fail")
                } catch {}
                XCTAssertEqual(StoreKitModel.shared.creditBalance, 100)
            }
        }
    }

    func testSuccessfulEmptyResultsAreChargedAndRestoredAsEmpty() async throws {
        try await withFixture(balance: 100) { _ in
            for api in TregHostAPI.allCases {
                let json = switch api {
                case .tregMailSecurity: #"{"rows":[]}"#
                case .tregDomainAuthority, .tregSearchTraffic: #"{"results":[]}"#
                case .tregBacklinks: #"{"status_code":20000,"tasks":[{"status_code":20000,"result":null}]}"#
                }
                TregTestProtocol.payload = Data(json.utf8)
                let model = TregLookupSectionModel(api: api, service: TregHostService(api: api))
                let before = try XCTUnwrap(StoreKitModel.shared.creditBalance)
                let saved = try await model.query(url: URL(string: "https://example.net")!)
                XCTAssertTrue(model.hasNoRecords)
                XCTAssertEqual(StoreKitModel.shared.creditBalance, before - apiCost(api))
                let restored = TregLookupSectionModel(api: api)
                _ = try restored.configure(with: saved)
                XCTAssertTrue(restored.hasNoRecords)
            }
        }
    }

    func testFreeExampleUsesConfirmedCacheAndOmitsPersonalToken() async throws {
        try await withFixture(balance: 0) { _ in
            Treg.current.userKey = "personal-key"
            for api in TregHostAPI.allCases {
                let model = TregLookupSectionModel(api: api, service: TregHostService(api: api))
                XCTAssertEqual(model.creditCost(for: URL(string: "https://example.com")), 0)
                _ = try await model.query(url: URL(string: "https://example.com")!)
                XCTAssertFalse(model.content.isEmpty)
            }
            let requests = TregTestProtocol.requests.filter { $0.url?.path != "/_gateway/cache" }
            XCTAssertEqual(requests.count, 4)
            XCTAssertTrue(requests.allSatisfy { $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") == "7776000" && $0.value(forHTTPHeaderField: "x-gateway-service-token") == nil })
            XCTAssertEqual(StoreKitModel.shared.creditBalance, 0)
        }
    }

    func testPersonalKeyUsesNoNetUtilsCredits() async throws {
        try await withFixture(balance: 0) { _ in
            Treg.current.userKey = "personal-key"
            for api in TregHostAPI.allCases {
                let _: JSONAny = try await TregHostService(api: api).query(["url": URL(string: "https://example.net")!])
            }
            XCTAssertEqual(StoreKitModel.shared.creditBalance, 0)
            XCTAssertTrue(TregTestProtocol.requests.allSatisfy { $0.value(forHTTPHeaderField: "x-gateway-service-token") == "personal-key" })
        }
    }

    func testDomainOnlyInputAndCredentialsNeverReachUpstream() throws {
        for api in TregHostAPI.allCases {
            let service = TregHostService(api: api)
            for input in ["https://192.0.2.1", "https://[2001:db8::1]", "https://localhost", "ftp://example.net", "https://example.com%20/"] {
                XCTAssertNil(try service.endpoint(["url": XCTUnwrap(URL(string: input))]))
            }
            let request = try XCTUnwrap(try service.endpoint(["url": XCTUnwrap(URL(string: "https://user:password@EXAMPLE.NET./private?secret=1#fragment"))])?.request)
            let sent = try XCTUnwrap(request.url?.absoluteString) + XCTUnwrap(String(data: request.httpBody ?? Data(), encoding: .utf8))
            for secret in ["password", "private", "secret=1", "fragment"] { XCTAssertFalse(sent.contains(secret)) }
            XCTAssertTrue(sent.contains("example.net"))
        }
    }

    func testCatalogHistoryAndUsageKeepCompletePayload() throws {
        let catalog = HostSectionModel.availableModels()
        let context = PersistenceController(inMemory: true).container.viewContext
        for api in TregHostAPI.allCases {
            let section = try XCTUnwrap(catalog.first { $0.service.creditServiceID == api.serviceID })
            XCTAssertEqual(section.service.hostTool?.rawValue, api.rawValue)
            XCTAssertEqual(section.sourceLabel, api.provider + " via Treg")
            XCTAssertEqual(CreditToolUsage(id: api.serviceID).name, api.name)
            XCTAssertEqual(ToolUsageStore.toolID(for: api.name), api.serviceID)
            var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(api.demoJSON.utf8)) as? [String: Any])
            payload["future_field"] = ["nested": "kept"]
            let data = try JSONSerialization.data(withJSONObject: payload)
            _ = try section.configure(with: data)
            XCTAssertFalse(section.content.isEmpty)
            XCTAssertTrue(section.dataToCopy?.contains("future_field") == true)
            let saved = try HostData(context: context, service: section.service, data: XCTUnwrap(section.latestData))
            let group = try HostDataGroup(context: context, url: XCTUnwrap(URL(string: "https://example.net")), data: [saved])
            let restored = try XCTUnwrap(HostSectionModel.configure(with: saved, group: group))
            XCTAssertEqual(restored.dataToCopy, section.dataToCopy)
            XCTAssertEqual(restored.latestQueriedUrl, group.url)
        }
    }

    private func apiCost(_ api: TregHostAPI) -> Int { CreditCatalog.serviceCharges[api.serviceID]! }

    private func withFixture(balance: Int, operation: (MemoryCreditLedgerStorage) async throws -> Void) async throws {
        let store = StoreKitModel.shared
        let session = Treg.session
        let key = Treg.current.userKey
        let authentication = GatewayDataFeedEndpoint.authenticationProvider
        let storage = MemoryCreditLedgerStorage()
        if balance > 0 { _ = try await storage.apply(.grant(id: "fixture", amount: balance, revoked: false, date: .now)) }
        StoreKitModel.shared = StoreKitModel(wallet: CreditWallet(storage: storage), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await StoreKitModel.shared.wallet.refresh()
        GatewayDataFeedEndpoint.authenticationProvider = { .developerKey("treg-fixture") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TregTestProtocol.self]
        Treg.session = URLSession(configuration: configuration)
        Treg.current.userKey = nil
        TregTestProtocol.reset()
        defer {
            Treg.session.invalidateAndCancel()
            Treg.session = session
            Treg.current.userKey = key
            GatewayDataFeedEndpoint.authenticationProvider = authentication
            StoreKitModel.shared = store
        }
        try await operation(storage)
    }
}

private final class TregTestProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var recorded = [URLRequest]()
    static var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return recorded }
    static var status = 200
    static var payload: Data?
    static func reset() { lock.lock(); defer { lock.unlock() }; recorded = []; status = 200; payload = nil }
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lock.lock(); Self.recorded.append(request); Self.lock.unlock()
        let capability = request.url!.path == "/_gateway/cache"
        var headers = ["x-gateway-cache-version": "2"]
        if request.value(forHTTPHeaderField: "x-gateway-cache-ttl") != nil {
            headers["x-gateway-cache-status"] = "HIT"
            let fetched = Date.now.timeIntervalSince1970 - 60
            headers["x-gateway-cache-fetched-at"] = String(fetched)
            headers["x-gateway-cache-expires-at"] = String(fetched + CachedLookupPolicy.lifetime)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: capability ? 204 : Self.status, httpVersion: nil, headerFields: headers)!
        let api = TregHostAPI.allCases.first { $0.serviceID == request.value(forHTTPHeaderField: "x-gateway-service-id") }
        let data = Self.payload ?? Data((api?.demoJSON ?? "{}").utf8)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !capability { client?.urlProtocol(self, didLoad: data) }
        client?.urlProtocolDidFinishLoading(self)
    }
}
