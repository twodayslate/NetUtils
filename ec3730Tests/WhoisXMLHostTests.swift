import AppServices
import CoreData
import StoreKit
import StoreKitTest
import UIKit
import XCTest
@testable import ec3730

final class WhoisXMLHostTests: XCTestCase {
    private var savedSession: URLSession!
    private var savedKey: String?
    private var savedStore: StoreKitModel?

    override func setUp() async throws {
        let ledger = MemoryCreditLedgerStorage()
        _ = try await ledger.apply(.grant(id: "fixture", amount: 1_000_000, revoked: false, date: .now))
        await MainActor.run {
            savedStore = StoreKitModel.shared
            StoreKitModel.shared = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        }
        await StoreKitModel.shared.wallet.refresh()
    }

    override func tearDown() async throws {
        await MainActor.run {
            if let savedStore { StoreKitModel.shared = savedStore }
        }
    }

    override func setUpWithError() throws {
        let originalIdentity = GatewayDataFeedEndpoint.identity
        let originalAuthentication = GatewayDataFeedEndpoint.authenticationProvider
        GatewayDataFeedEndpoint.identity = try .success(AppAttestIdentity(
            appId: GatewayDataFeedEndpoint.appId, scope: UUID().uuidString,
            service: WhoisXMLTestAttestService(), keyStore: WhoisXMLTestKeyStore()
        ))
        GatewayDataFeedEndpoint.authenticationProvider = { .appAttest }
        addTeardownBlock {
            GatewayDataFeedEndpoint.identity = originalIdentity
            GatewayDataFeedEndpoint.authenticationProvider = originalAuthentication
        }
        savedSession = WhoisXml.session
        savedKey = WhoisXml.current.userKey
        WhoisXml.current.userKey = nil
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WhoisXMLTestProtocol.self]
        WhoisXml.session = URLSession(configuration: configuration)
        WhoisXMLService.queue.sync { WhoisXMLService.cache.removeAll() }
        WhoisXMLTestProtocol.setHandler { _ in throw URLError(.unsupportedURL) }
    }

    override func tearDown() {
        WhoisXml.session.invalidateAndCancel()
        WhoisXml.session = savedSession
        WhoisXml.current.userKey = savedKey
        WhoisXMLTestProtocol.setHandler(nil)
    }

    func testEveryServiceUsesGatewayWithHostedOrPersonalKey() throws {
        let expected: [(WhoisXMLHostAPI, String, String, String, String?)] = [
            (.domainAvailability, "domain-availability", "/api/v1", "GET", "domainName"),
            (.reverseIP, "reverse-ip", "/api/v1", "GET", "ip"),
            (.reverseMX, "reverse-mx", "/api/v1", "GET", "mx"),
            (.reverseNS, "reverse-ns", "/api/v1", "GET", "ns"),
            (.reverseDNS, "reverse-dns", "/api/v1", "POST", nil),
            (.reverseWhois, "reverse-whois", "/api/v2", "POST", nil),
            (.subdomains, "subdomains", "/api/v1", "GET", "domainName"),
            (.discovery, "domains-subdomains-discovery", "/api/v2", "POST", nil),
            (.ipNetblocks, "ip-netblocks", "/api/v2", "GET", "ip"),
            (.sslCertificates, "ssl-certificates", "/api/v1", "GET", "domainName"),
            (.threatIntelligence, "threat-intelligence", "/api/v1", "GET", "ioc"),
            (.screenshot, "website-screenshot", "/api/v1", "GET", "url"),
            (.domainInfo, "domain-info", "/api/v1", "GET", "domainName"),
            (.vpnProxy, "vpn-proxy-detection", "/api/v1", "GET", "ipAddress"),
            (.techRecon, "techrecon", "/api/v1/domain/example.com", "GET", nil),
            (.typosquatting, "bulk-registration-risk", "/api/v1/checkDomain", "GET", "domainName"),
        ]
        XCTAssertEqual(expected.count, WhoisXMLHostAPI.allCases.count)
        for key in [nil, "test-key+&="] as [String?] {
            WhoisXml.current.userKey = key
            for (api, host, path, method, field) in expected {
                let service = WhoisXMLHostService(api)
                let request = try XCTUnwrap(service.endpoint(["domain": "example.com", "ipAddress": "192.0.2.1"])?.request)
                let url = try XCTUnwrap(request.url)
                let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
                let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
                XCTAssertEqual(url.scheme, "https")
                XCTAssertEqual(url.host, "gateway-service.app", api.name)
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-host"), host + ".whoisxmlapi.com")
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-id"), service.id)
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-token"), key)
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-auth-key"), "apiKey")
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-auth-type"), "QUERY")
                if let key { XCTAssertFalse(url.absoluteString.contains(key)) }
                XCTAssertEqual(url.path, path, api.name)
                XCTAssertEqual(request.httpMethod, method, api.name)
                XCTAssertNil(query["api"])
                XCTAssertNil(query["apiKey"])
                let parameters: [String: Any]
                if method == "POST" {
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
                    parameters = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                    XCTAssertNil(parameters["apiKey"])
                    XCTAssertTrue(query.isEmpty)
                } else {
                    parameters = query
                }
                if let field {
                    let expectedValue = api.requiresAddress ? "192.0.2.1" : api == .screenshot ? "https://example.com" : "example.com"
                    XCTAssertEqual(parameters[field] as? String, expectedValue, api.name)
                }
            }
        }
    }

    func testAllProductsSendAuthenticatedLookupsAndBalances() async throws {
        for key in [nil, "personal-test-key"] as [String?] {
            WhoisXml.current.userKey = key
            for api in WhoisXMLHostAPI.allCases {
                let recorder = WhoisXMLRequestRecorder()
                WhoisXMLTestProtocol.setHandler { request in
                    recorder.append(request)
                    XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-token"), key)
                    if request.url?.path == "/user-service/account-balance" {
                        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-host"), "user.whoisxmlapi.com")
                        return try (200, JSONSerialization.data(withJSONObject: ["data": [[
                            "product": ["name": api.balanceProducts[0]], "credits": 1000,
                        ]]]))
                    }
                    XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-host"), api.host)
                    XCTAssertEqual(request.httpMethod, api.usesPOST ? "POST" : "GET")
                    if api.usesPOST {
                        let body = try Self.requestBody(request)
                        XCTAssertNil(body["apiKey"])
                        XCTAssertEqual(body as NSDictionary, api.parameters(host: "example.com", url: nil, address: "192.0.2.1") as NSDictionary)
                    }
                    if api == .screenshot {
                        let image = try JSONDecoder().decode([String: String].self, from: Data(api.demoJSON.utf8))
                        return (200, Data(image["imageBase64"]!.utf8))
                    }
                    return (200, Data(api.demoJSON.utf8))
                }
                let result: JSONAny = try await WhoisXMLHostService(api).query([
                    "domain": "example.com", "ipAddress": "192.0.2.1", "minimumBalance": 0,
                ])
                XCTAssertNotNil(result.value as? [String: Any], api.name)
                XCTAssertEqual(recorder.requests.count, 2, api.name)
            }
        }
    }

    func testPOSTSearchStructuresAndCreditChoices() throws {
        func body(_ api: WhoisXMLHostAPI, host: String = "example.com") throws -> [String: Any] {
            let request = try XCTUnwrap(WhoisXMLHostService(api).endpoint(["domain": host])?.request)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        }
        let dns = try body(.reverseDNS)
        XCTAssertEqual(dns["recordType"] as? String, "soa")
        XCTAssertEqual(dns["terms"] as? [[String: String]], [["field": "domain", "term": "example.com"]])
        XCTAssertEqual(dns["includeAdditionalChecks"] as? Int, 0)
        for api in [WhoisXMLHostAPI.reverseIP, .reverseMX, .reverseNS] {
            let query = try XCTUnwrap(WhoisXMLHostService(api).endpoint(["domain": "example.com", "ipAddress": "192.0.2.1"])?.queryItems)
            XCTAssertTrue(query.contains(URLQueryItem(name: "includeAdditionalChecks", value: "0")))
        }
        let whois = try body(.reverseWhois)
        XCTAssertEqual(whois["basicSearchTerms"] as? [String: [String]], ["include": ["example.com"]])
        XCTAssertEqual(whois["mode"] as? String, "purchase")
        XCTAssertEqual(whois["responseFormat"] as? String, "json")
        for domain in ["example.com", "example.co.uk"] {
            let discovery = try body(.discovery, host: domain)
            XCTAssertEqual(discovery["domains"] as? [String: [String]], ["include": [domain]])
            XCTAssertEqual(discovery["subdomains"] as? [String: [String]], ["include": ["*"]])
        }
        let availability = try XCTUnwrap(WhoisXMLHostService(.domainAvailability).endpoint(["domain": "example.com"])?.queryItems)
        XCTAssertTrue(availability.contains(URLQueryItem(name: "credits", value: "WHOIS")))
    }

    func testScreenshotPreservesPageWithoutCredentialsOrFragmentAndEncodesOnce() throws {
        let url = try XCTUnwrap(URL(string: "https://user:password@example.com:8443/a%20b?x=1&y=two%20words#private"))
        let request = try XCTUnwrap(WhoisXMLHostService(.screenshot).endpoint(["url": url])?.request)
        let components = try XCTUnwrap(URLComponents(url: XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.queryItems?.first { $0.name == "url" }?.value,
                       "https://example.com:8443/a%20b?x=1&y=two%20words")
        XCTAssertEqual(components.queryItems?.first { $0.name == "imageOutputFormat" }?.value, "base64")
    }

    func testInvalidAndUnresolvedIPInputsAreRejected() {
        for api in WhoisXMLHostAPI.allCases {
            let service = WhoisXMLHostService(api)
            for host in ["", "[]", "bad host", "example.com/path", "user@example.com", "example.com?x=1", "example.com#fragment", "example.com:443"] {
                XCTAssertNil(service.endpoint(["domain": host]), "\(api): \(host)")
            }
            XCTAssertNil(service.endpoint(nil))
            if api.requiresAddress {
                XCTAssertNil(service.endpoint(["domain": "example.com"]))
            }
        }
        XCTAssertNil(WhoisXMLHostService(.vpnProxy).endpoint(["domain": "2001:db8::1"]))
        XCTAssertNotNil(WhoisXMLHostService(.ipNetblocks).endpoint(["domain": "2001:db8::1"]))
    }

    func testBalanceFindsNamedProductAmongSeveralAndUsesModernEndpoint() async throws {
        WhoisXMLTestProtocol.setHandler { request in
            XCTAssertEqual(request.url?.path, "/user-service/account-balance")
            XCTAssertFalse(request.url!.absoluteString.contains("productId="))
            return (200, Data(#"{"data":[{"product":{"name":"WHOIS API"},"credits":4},{"product":{"name":"Domain Research Suite"},"credits":72}]}"#.utf8))
        }
        let balance = try await WhoisXMLHostService(.subdomains).balance(for: nil)
        XCTAssertEqual(balance, 72)
        let missing = try await WhoisXMLHostService(.sslCertificates).balance(for: nil)
        XCTAssertEqual(missing, 0)
    }

    @MainActor
    func testPOSTCacheUsesBodyAndFailedResponsesAreNeverCached() async throws {
        let before = try XCTUnwrap(StoreKitModel.shared.creditBalance)
        let recorder = WhoisXMLRequestRecorder()
        WhoisXMLTestProtocol.setHandler { request in
            if request.url?.path == "/user-service/account-balance" {
                return (200, Self.balanceJSON)
            }
            recorder.append(request)
            let object = try Self.requestBody(request)
            let domain = try XCTUnwrap((object["terms"] as? [[String: String]])?.first?["term"])
            return try (200, JSONSerialization.data(withJSONObject: ["echo": domain]))
        }
        let service = WhoisXMLHostService(.reverseDNS)
        for domain in ["first.example", "second.example", "first.example"] {
            let result: JSONAny = try await service.query(["domain": domain, "minimumBalance": 0])
            XCTAssertEqual((result.value as? [String: Any])?["echo"] as? String, domain)
        }
        XCTAssertEqual(recorder.requests.count, 2)
        XCTAssertEqual(StoreKitModel.shared.creditBalance, before - 600)
        WhoisXMLTestProtocol.setHandler { request in
            if request.url?.path == "/user-service/account-balance" { return (200, Self.balanceJSON) }
            recorder.append(request)
            return (200, Data(#"{"error":{"code":401,"message":"Invalid API key"}}"#.utf8))
        }
        for _ in 0 ..< 2 {
            do {
                let _: JSONAny = try await service.query(["domain": "failure.example", "minimumBalance": 0])
                XCTFail("Expected vendor error")
            } catch { XCTAssertEqual(error.localizedDescription, "Invalid API key") }
        }
        XCTAssertEqual(recorder.requests.count, 4)
        XCTAssertEqual(StoreKitModel.shared.creditBalance, before - 600)
    }

    @MainActor
    func testOverlappingCacheMissesShareBalanceCheckRequestAndCharge() async throws {
        let balanceStarted = expectation(description: "First provider balance check")
        let cacheMisses = expectation(description: "Both callers missed the cache")
        cacheMisses.expectedFulfillmentCount = 2
        let cache = ObservedWhoisXMLCache(missed: cacheMisses)
        WhoisXMLService.queue.sync { WhoisXMLService.cache["1"] = cache }
        let gate = DeferredWhoisXMLBalance(started: balanceStarted)
        let service = DeferredBalanceWhoisXMLService(gate: gate)
        let otherService = DeferredBalanceWhoisXMLService(gate: gate)
        let recorder = WhoisXMLRequestRecorder()
        WhoisXMLTestProtocol.setHandler { request in
            recorder.append(request)
            return (200, Data(#"{"lookup":"same.example"}"#.utf8))
        }
        let before = try XCTUnwrap(StoreKitModel.shared.creditBalance)
        let input: [String: Any?] = ["domain": "same.example", "minimumBalance": 0]
        let first = Task { () throws -> JSONAny in try await service.query(input) }
        await fulfillment(of: [balanceStarted], timeout: 5)
        let second = Task { () throws -> JSONAny in try await otherService.query(input) }
        await fulfillment(of: [cacheMisses], timeout: 5)

        await gate.releaseFirst()
        let firstResult = try await first.value
        // Under the former race, the second caller's balance check would finish
        // only after the first caller had paid, cached its result, and left the flight.
        await gate.releaseRemaining()
        let secondResult = try await second.value
        let cached: JSONAny = try await otherService.query(input)
        for result in [firstResult, secondResult, cached] {
            XCTAssertEqual((result.value as? [String: Any])?["lookup"] as? String, "same.example")
        }
        let checks = await gate.calls
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(recorder.requests.count, 1)
        XCTAssertEqual(StoreKitModel.shared.creditBalance, before - 60)

        // Removing the cached result must allow a later explicit lookup to be paid again.
        WhoisXMLService.queue.sync { WhoisXMLService.cache.removeAll() }
        let _: JSONAny = try await service.query(input)
        let checksAfterExpiry = await gate.calls
        XCTAssertEqual(checksAfterExpiry, 2)
        XCTAssertEqual(recorder.requests.count, 2)
        XCTAssertEqual(StoreKitModel.shared.creditBalance, before - 120)
    }

    @MainActor
    func testCancellingDuringProviderPreflightDoesNotStartPaidRequest() async throws {
        let started = expectation(description: "Provider balance check started")
        let gate = DeferredWhoisXMLBalance(started: started)
        let service = DeferredBalanceWhoisXMLService(gate: gate)
        let model = WhoisXMLLookupSectionModel(api: .domainInfo, service: service)
        let recorder = WhoisXMLRequestRecorder()
        WhoisXMLTestProtocol.setHandler { request in
            recorder.append(request)
            return (200, Data(#"{"lookup":"cancelled.example"}"#.utf8))
        }
        let before = try XCTUnwrap(StoreKitModel.shared.creditBalance)
        let task = Task { try await model.query(url: URL(string: "https://cancelled.example")) }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        await gate.releaseFirst()
        do {
            _ = try await task.value
            XCTFail("The cancelled caller must discard its result")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertNil(model.latestData)
        XCTAssertEqual(recorder.requests.count, 0)
        XCTAssertEqual(StoreKitModel.shared.creditBalance, before)
    }

    func testErrorEnvelopesAndHTTPFailuresAreRejected() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        for (status, body) in [
            (200, #"{"ErrorMessage":{"msg":"Bad domain"}}"#),
            (200, #"{"Error":"Not enough credits"}"#),
            (200, #"{"error":"Unknown API"}"#),
            (401, #"{"message":"Unauthorized"}"#),
            (503, "Unavailable"),
            (200, ""),
        ] {
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            XCTAssertThrowsError(try WhoisXMLService.validate(Data(body.utf8), response: response))
        }
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        XCTAssertNoThrow(try WhoisXMLService.validate(Data(#"{"error":null,"results":[]}"#.utf8), response: response))
        XCTAssertNoThrow(try WhoisXMLService.validate(Data(#"{"error":false,"results":[]}"#.utf8), response: response))
    }

    func testScreenshotResponseNormalizesRawBase64AndRejectsMalformedImages() throws {
        let service = WhoisXMLHostService(.screenshot)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(WhoisXMLHostAPI.screenshot.demoJSON.utf8)) as? [String: String])
        let base64 = try XCTUnwrap(json["imageBase64"])
        for raw in [base64, "data:image/png;base64," + base64] {
            let result = try service.responseData(Data(raw.utf8))
            XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: result), json)
        }
        XCTAssertThrowsError(try service.responseData(Data("broken".utf8)))
        XCTAssertThrowsError(try service.responseData(Data("aGVsbG8=".utf8)))
        XCTAssertThrowsError(try service.responseData(Data(Data([137, 80, 78, 71, 13, 10, 26, 10]).base64EncodedString().utf8)))
    }

    @MainActor
    func testInsufficientBalanceStopsBeforePaidLookup() async throws {
        let url = try XCTUnwrap(URL(string: "https://192.0.2.1"))
        let wallet = StoreKitModel.shared.wallet
        let originalBalance = try XCTUnwrap(wallet.balance)
        for (api, providerCredits, _) in Self.drsLookupCosts {
            for credits in 0 ..< providerCredits {
                let recorder = WhoisXMLRequestRecorder()
                WhoisXMLTestProtocol.setHandler { request in
                    recorder.append(request)
                    XCTAssertEqual(request.url?.path, "/user-service/account-balance")
                    return try (200, JSONSerialization.data(withJSONObject: ["data": [[
                        "product": ["name": "Domain Research Suite"], "credits": credits,
                    ]]]))
                }
                let model = TestWhoisXMLSection(api: api)
                do {
                    _ = try await model.query(url: url)
                    XCTFail("Expected insufficient credits for \(api.name) at \(credits)")
                } catch {
                    guard let feedError = error as? DataFeedError, case let .lowBalance(balance) = feedError else {
                        XCTFail("Unexpected error: \(error)")
                        continue
                    }
                    XCTAssertEqual(balance, credits)
                }
                XCTAssertEqual(recorder.requests.count, 1)
                XCTAssertNil(model.latestData)
                XCTAssertEqual(wallet.balance, originalBalance)
            }
        }
    }

    private func mockCertificateLookup(
        onFirstBalance: @escaping () throws -> Void = {}
    ) -> WhoisXMLRequestRecorder {
        let recorder = WhoisXMLRequestRecorder()
        let service = WhoisXMLHostAPI.sslCertificates
        WhoisXMLTestProtocol.setHandler { request in
            recorder.append(request)
            if request.url?.path == "/user-service/account-balance" {
                if recorder.requests.count == 1 { try onFirstBalance() }
                return try (200, JSONSerialization.data(withJSONObject: ["data": [[
                    "product": ["name": service.balanceProducts[0]], "credits": 1000,
                ]]]))
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-host"), service.host)
            return (200, Data(service.demoJSON.utf8))
        }
        return recorder
    }

    @MainActor
    func testBasicLookupAddsOnlyConfirmedCertificateWithoutChangingDefaults() async throws {
        let recorder = mockCertificateLookup()
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: defaults)
        model.sections = [HostViewSection(model: model, sectionModel: HostToolLookupSpy())]
        let address = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
        await model.query(url: address)
        let lookup = try XCTUnwrap(model.basicLookup)
        let certificate = try XCTUnwrap(lookup.recommendation(for: .troubleshoot))
        let before = try XCTUnwrap(StoreKitModel.shared.creditBalance)
        XCTAssertEqual(lookup.cost(certificate), 40)
        do {
            try await lookup.run(certificate, quotedCost: 0)
            XCTFail("A stale zero-credit quote must not reach the provider")
        } catch { XCTAssertEqual(error as? CreditError, .priceChanged) }
        XCTAssertTrue(recorder.requests.isEmpty)
        try await lookup.run(certificate, quotedCost: 40)
        XCTAssertEqual(recorder.requests.count, 2, "One balance check and one certificate request")
        XCTAssertEqual(StoreKitModel.shared.creditBalance, before - 40)
        XCTAssertEqual(model.personalResults.map(\.sectionModel.service.hostTool), [.sslCertificates, .localDNS])
        XCTAssertEqual(model.sections.count, 1)
        XCTAssertFalse(model.hasPaidTools())
        XCTAssertEqual(model.estimatedCreditCost(for: address), 0)
        XCTAssertNil(lookup.recommendation(for: .troubleshoot))
        do {
            try await lookup.run(certificate, quotedCost: 40)
            XCTFail("A completed check must not run twice")
        } catch { XCTAssertEqual(error as? CreditError, .invalidOperation) }
        await model.query(url: address)
        XCTAssertEqual(model.personalResults.count, 1)
        XCTAssertEqual(recorder.requests.count, 2)
    }

    @MainActor
    func testMovingResultsSkipsTheToolReplacedByAnAdditionalCheck() async throws {
        let recorder = mockCertificateLookup()
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: defaults)
        let resolver = HostToolLookupSpy()
        let saved = WhoisXMLLookupSectionModel(api: .sslCertificates)
        let parser = UrlParsedModel()
        model.sections = [resolver, saved, parser].map { HostViewSection(model: model, sectionModel: $0) }
        let address = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
        let basic = HostToolPreferences(rawValue: #"{"sslCertificates":{"enabled":"0"}}"#)
        await model.query(url: address, toolOverrides: basic)
        let lookup = try XCTUnwrap(model.basicLookup)
        let certificate = try XCTUnwrap(lookup.recommendation(for: .troubleshoot))
        try await lookup.run(certificate, quotedCost: 40)
        XCTAssertEqual(model.personalResults.map(\.sectionModel), [certificate.model, resolver, parser])
        XCTAssertEqual(model.movableSections(inReplay: false).map(\.sectionModel), [resolver, parser])

        model.moveVisibleTool(saved.service.name, by: -1)
        XCTAssertEqual(model.sections.map(\.sectionModel), [resolver, saved, parser])
        model.moveVisibleTool(resolver.service.name, by: 1)
        XCTAssertEqual(model.personalResults.map(\.sectionModel), [certificate.model, parser, resolver])
        XCTAssertTrue(model.personalResults.first?.sectionModel === certificate.model)
        XCTAssertTrue(model.sections[1].sectionModel === saved)
        XCTAssertEqual(defaults.stringArray(forKey: HostViewModel.orderKey),
                       [parser.service.name, saved.service.name, resolver.service.name])

        await model.query(url: address, toolOverrides: basic)
        XCTAssertEqual(model.movableSections(inReplay: false).map(\.sectionModel), [parser, saved, resolver])
        XCTAssertEqual(recorder.requests.count, 2, "Only the confirmed check should contact the provider")
    }

    @MainActor
    func testLegacyConversionDuringPreflightRequiresANewQuote() async throws {
        let catalog = Bundle(for: Self.self).url(forResource: "Store", withExtension: "storekit")
        let session = try SKTestSession(contentsOf: XCTUnwrap(catalog))
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.timeRate = .realTime
        defer {
            session.clearTransactions()
            session.resetToDefaultState()
        }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = UnavailableCreditStorage()
        let pendingStore = PendingPurchaseStore(service: suite)
        addTeardownBlock { try await pendingStore.save([:]) }
        let store = StoreKitModel(wallet: CreditWallet(storage: storage), defaults: defaults,
                                  pendingStore: pendingStore)
        StoreKitModel.shared = store
        // Establish the local catalog before reading StoreKit history in a fresh test host.
        // AppStore.sync() is a restore operation and can request account authentication.
        await store.loadProducts()
        _ = try XCTUnwrap(store.products["whois.onetime"], "The local StoreKit catalog must be ready")
        let transaction = try await session.buyProduct(identifier: "whois.onetime", options: [])
        XCTAssertEqual(transaction.environment, .xcode)
        await store.refreshEntitlements()
        XCTAssertTrue(store.hasLegacyAccessAwaitingConversion(.whois))

        let model = HostViewModel(defaults: defaults)
        model.sections = [HostViewSection(model: model, sectionModel: HostToolLookupSpy())]
        let address = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
        await model.query(url: address)
        let lookup = try XCTUnwrap(model.basicLookup)
        let certificate = try XCTUnwrap(lookup.recommendation(for: .troubleshoot))
        let quote = lookup.cost(certificate)
        XCTAssertEqual(quote, 0)

        let started = expectation(description: "Provider balance check started")
        let resume = DispatchSemaphore(value: 0)
        let recorder = mockCertificateLookup {
            started.fulfill()
            guard resume.wait(timeout: .now() + 10) == .success else { throw URLError(.timedOut) }
        }
        let task = Task { try await lookup.run(certificate, quotedCost: quote) }
        await fulfillment(of: [started], timeout: 5)
        await storage.setAvailable()
        await store.refreshEntitlements()
        let before = store.creditBalance
        resume.signal()
        do {
            try await task.value
            XCTFail("Conversion must not turn a zero-credit confirmation into a paid check")
        } catch { XCTAssertEqual(error as? CreditError, .priceChanged) }
        XCTAssertEqual(recorder.requests.count, 1)
        XCTAssertTrue(lookup.results.isEmpty)
        XCTAssertEqual(store.creditBalance, before)
        XCTAssertEqual(lookup.cost(certificate), 40)
        try await lookup.run(certificate, quotedCost: 40)
        XCTAssertEqual(store.creditBalance, try XCTUnwrap(before) - 40)
        XCTAssertEqual(lookup.results.count, 1)
    }

    @MainActor
    func testEmailCheckWithOmittedRecordsSavesAnEmptyResultAndChargesOnce() async throws {
        WhoisXMLTestProtocol.setHandler { request in
            if request.url?.path == "/service/account-balance" {
                return (200, Data(#"{"data":[{"credits":1000}]}"#.utf8))
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-service-id"), "26")
            let endpoint = try XCTUnwrap(request.url)
            let items = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.first { $0.name == "type" }?.value, "MX,TXT")
            let payload = #"""
            {"DNSData":{"domainName":"example.net","types":[15,16],"dnsTypes":"MX,TXT",
            "audit":{"createdDate":"2026-01-01","updatedDate":"2026-01-01"}}}
            """#
            return (200, Data(payload.utf8))
        }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let model = HostViewModel(defaults: defaults)
        let resolver = LocalDnsModel()
        model.sections = [HostViewSection(model: model, sectionModel: resolver)]
        let address = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
        resolver.latestQueriedUrl = address
        _ = try resolver.configure(addresses: ["192.0.2.1"])
        let lookup = try XCTUnwrap(HostBasicLookup(url: address, tools: [resolver],
                                                   visible: model.visibleSections, preferences: .init()))
        let email = try XCTUnwrap(lookup.recommendation(for: .investigate))
        let before = try XCTUnwrap(StoreKitModel.shared.creditBalance)
        try await lookup.run(email, quotedCost: 20)
        XCTAssertEqual(StoreKitModel.shared.creditBalance, before - 20)
        XCTAssertTrue(email.model.hasNoRecords)
        XCTAssertEqual(email.model.latestData, Data("[]".utf8))
        XCTAssertEqual(lookup.results, [email.model])
        XCTAssertFalse(lookup.remaining.contains { $0.topic == .email })
    }

    @MainActor
    func testInsufficientBalanceForExtraCheckPreservesTheBasicResult() async throws {
        let ledger = MemoryCreditLedgerStorage()
        _ = try await ledger.apply(.grant(id: "fixture", amount: 39, revoked: false, date: .now))
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        StoreKitModel.shared = StoreKitModel(wallet: CreditWallet(storage: ledger), defaults: defaults)
        let model = HostViewModel(defaults: defaults)
        let resolver = HostToolLookupSpy()
        model.sections = [HostViewSection(model: model, sectionModel: resolver)]
        let address = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
        await model.query(url: address)
        let lookup = try XCTUnwrap(model.basicLookup)
        let certificate = try XCTUnwrap(lookup.recommendation(for: .troubleshoot))
        WhoisXMLTestProtocol.setHandler { _ in
            XCTFail("A shortfall must stop before the provider request")
            throw URLError(.unsupportedURL)
        }
        do {
            try await lookup.run(certificate, quotedCost: 40)
            XCTFail("39 credits cannot cover a 40-credit check")
        } catch {
            XCTAssertEqual(error as? CreditError, .insufficientBalance(required: 40, available: 39))
        }
        XCTAssertEqual(StoreKitModel.shared.creditBalance, 39)
        XCTAssertEqual(model.personalResults.map(\.sectionModel), [resolver])
        XCTAssertFalse(resolver.content.isEmpty)
        XCTAssertTrue(lookup.results.isEmpty)
        XCTAssertFalse(lookup.isRunning)
    }

    @MainActor
    func testExactRequiredBalanceAllowsPaidLookup() async throws {
        let url = try XCTUnwrap(URL(string: "https://192.0.2.1"))
        let wallet = StoreKitModel.shared.wallet
        for (api, credits, appCredits) in Self.drsLookupCosts {
            let recorder = WhoisXMLRequestRecorder()
            WhoisXMLTestProtocol.setHandler { request in
                recorder.append(request)
                if request.url?.path == "/user-service/account-balance" {
                    return try (200, JSONSerialization.data(withJSONObject: ["data": [[
                        "product": ["name": "Domain Research Suite"], "credits": credits,
                    ]]]))
                }
                if api == .screenshot {
                    let image = try JSONDecoder().decode([String: String].self, from: Data(api.demoJSON.utf8))
                    return (200, Data(try XCTUnwrap(image["imageBase64"]).utf8))
                }
                return (200, Data(api.demoJSON.utf8))
            }
            let model = TestWhoisXMLSection(api: api)
            let originalBalance = try XCTUnwrap(wallet.balance)
            let data = try await model.query(url: url)
            XCTAssertEqual(model.latestData, data)
            XCTAssertFalse(model.content.isEmpty)
            XCTAssertEqual(recorder.requests.count, 2)
            XCTAssertEqual(wallet.balance, originalBalance - appCredits, api.name)
        }
    }

    @MainActor
    func testSubdomainsRequiresTheFullAppCreditChargeBeforeDispatch() async throws {
        let ledger = MemoryCreditLedgerStorage()
        _ = try await ledger.apply(.grant(id: "fixture", amount: 599, revoked: false, date: .now))
        let wallet = CreditWallet(storage: ledger)
        StoreKitModel.shared = StoreKitModel(wallet: wallet, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await wallet.refresh()
        let recorder = WhoisXMLRequestRecorder()
        WhoisXMLTestProtocol.setHandler { request in
            recorder.append(request)
            XCTAssertEqual(request.url?.path, "/user-service/account-balance")
            return (200, Data(#"{"data":[{"product":{"name":"Domain Research Suite"},"credits":10}]}"#.utf8))
        }
        do {
            _ = try await TestWhoisXMLSection(api: .subdomains).query(url: URL(string: "https://192.0.2.1"))
            XCTFail("Expected the 600-credit charge to be rejected before dispatch")
        } catch {
            XCTAssertEqual(error as? CreditError, .insufficientBalance(required: 600, available: 599))
        }
        XCTAssertEqual(recorder.requests.count, 1)
        XCTAssertEqual(wallet.balance, 599)
    }

    @MainActor
    func testScreenshotCopyAndShareKeepTheImageAfterHistoryRestoration() throws {
        let model = WhoisXMLLookupSectionModel(api: .screenshot)
        let saved = try XCTUnwrap(model.initDemoData())
        let payload = try JSONDecoder().decode([String: String].self, from: saved)
        let base64 = try XCTUnwrap(payload["imageBase64"])
        let imageData = try XCTUnwrap(Data(base64Encoded: base64))
        let image = try XCTUnwrap(UIImage(data: imageData))
        let png = try XCTUnwrap(image.pngData())
        let container = PersistenceController(inMemory: true).container
        let record = HostData(context: container.viewContext, service: model.service, data: saved)
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        let group = HostDataGroup(context: container.viewContext, url: url, data: [record])
        let restored = try XCTUnwrap(HostSectionModel.configure(with: record, group: group))
        for result in [model, restored] {
            let row = try XCTUnwrap(result.content.first)
            XCTAssertTrue(row.isCopyable)
            let sharedImage = try XCTUnwrap(row.shareable as? UIImage)
            XCTAssertEqual(try XCTUnwrap(sharedImage.pngData()), png)
            XCTAssertEqual(result.latestData, saved)
            XCTAssertEqual(result.dataToCopy, String(data: saved, encoding: .utf8))
        }

        let textRow = CopyCellType.row(title: "Domain", content: "example.com")
        let sharedText = try XCTUnwrap(textRow.shareable as? String)
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: Data(sharedText.utf8)), ["Domain": "example.com"])
    }

    func testCallbackUsesPOSTImplementationAndPreservesErrors() async {
        WhoisXMLTestProtocol.setHandler { request in
            if request.url?.path == "/user-service/account-balance" { return (200, Self.balanceJSON) }
            XCTAssertEqual(request.httpMethod, "POST")
            return (200, Data(#"{"domainName":"example.com"}"#.utf8))
        }
        let done = expectation(description: "Callback response")
        WhoisXMLHostService(.reverseDNS).query(["domain": "example.com"]) { (error: Error?, result: JSONAny?) in
            XCTAssertNil(error)
            XCTAssertEqual((result?.value as? [String: Any])?["domainName"] as? String, "example.com")
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
    }

    func testExistingWhoisFixtureUsesTheSharedDateDecoder() throws {
        let resource = try XCTUnwrap(Bundle.main.url(forResource: "WhoisXmlWhoisSectionModel", withExtension: "json"))
        let original = try JSONDecoder().decode(WhoisRecord.self, from: Data(contentsOf: resource))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let record = try WhoisXMLService.decoder().decode(WhoisRecord.self, from: encoder.encode(original))
        XCTAssertEqual(record.domainName, original.domainName)
        XCTAssertEqual(record.createdDate, original.createdDate)
        XCTAssertEqual(record.registryData.expiresDate, original.registryData.expiresDate)
    }

    @MainActor
    func testEveryServiceRestoresFullPayloadThroughHistoryAndDemoKeepsService() throws {
        let container = PersistenceController(inMemory: true).container
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        for api in WhoisXMLHostAPI.allCases {
            let model = WhoisXMLLookupSectionModel(api: api)
            let data = try XCTUnwrap(model.initDemoData(), api.name)
            XCTAssertFalse(model.content.isEmpty, api.name)
            XCTAssertEqual(model.demoModel.service.name, api.name)
            let result = HostData(context: container.viewContext, service: model.service, data: data)
            let group = HostDataGroup(context: container.viewContext, url: url, data: [result])
            let restored = try XCTUnwrap(HostSectionModel.configure(with: result, group: group), api.name)
            XCTAssertEqual((restored as? WhoisXMLLookupSectionModel)?.api, api)
            XCTAssertEqual(restored.latestData, data)
            XCTAssertEqual(restored.latestQueriedUrl, url)
            XCTAssertEqual(restored.latestQueryDate, group.date)
        }
        let model = WhoisXMLLookupSectionModel(api: .domainInfo)
        let data = Data(#"{"unknown":{"nested":[null,false,0,"",{"futureField":"preserved"}]},"domains":[]}"#.utf8)
        let saved = try XCTUnwrap(model.configure(with: data))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: saved) as? NSDictionary, try JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertThrowsError(try model.configure(with: Data("broken".utf8)))
        XCTAssertNil(model.latestData)
        XCTAssertNil(model.dataToCopy)
        XCTAssertTrue(model.content.isEmpty)
    }

    @MainActor
    func testAllToolsAreEnabledByDefaultAndChoicesPersist() throws {
        let suite = "WhoisXMLHostTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let retiredTools = ["WHOIS History", "DNS History"]
        defaults.set(retiredTools, forKey: HostViewModel.disabledToolsKey)
        defaults.set(retiredTools, forKey: HostViewModel.hiddenToolsKey)
        defaults.set(retiredTools, forKey: HostViewModel.orderKey)
        let model = HostViewModel(defaults: defaults)
        for name in retiredTools {
            XCTAssertFalse(model.disabledTools.contains(name))
            XCTAssertFalse(model.hiddenTools.contains(name))
            XCTAssertFalse(model.order.contains(name))
        }
        let availableNames = Set(HostSectionModel.availableModels().map(\.service.name))
        XCTAssertTrue(model.disabledTools.isEmpty)
        XCTAssertEqual(Set(model.visibleSections.map(\.sectionModel.service.name)), availableNames)
        model.setToolEnabled("Subdomains", isEnabled: false)
        model.setToolVisibility("Domain Availability", isVisible: false)
        let reloaded = HostViewModel(defaults: defaults)
        XCTAssertEqual(reloaded.disabledTools, ["Subdomains"])
        XCTAssertFalse(reloaded.sections.contains { $0.sectionModel.service.name == "Subdomains" })
        XCTAssertTrue(reloaded.sections.contains { $0.sectionModel.service.name == "Domain Availability" })
        XCTAssertTrue(reloaded.hiddenTools.contains("Domain Availability"))
        XCTAssertFalse(reloaded.visibleSections.contains { $0.sectionModel.service.name == "Domain Availability" })
        reloaded.setToolEnabled("Subdomains", isEnabled: true)
        XCTAssertTrue(HostViewModel(defaults: defaults).disabledTools.isEmpty)
        XCTAssertEqual(Set(WhoisXml.current.services.map(\.name)).count, 22)
    }

    @MainActor
    func testUntouchedOptInDefaultsMigrateOnceWhilePreservingOtherPreferences() throws {
        let suite = "WhoisXMLHostTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let optInNames = WhoisXMLHostAPI.allCases.map(\.name)
        defaults.set(optInNames, forKey: HostViewModel.knownWhoisServicesKey)
        defaults.set(["WHOIS"] + optInNames, forKey: HostViewModel.disabledToolsKey)
        defaults.set(["DNS"], forKey: HostViewModel.hiddenToolsKey)
        defaults.set(["Parse URL", "DNS"], forKey: HostViewModel.orderKey)

        let model = HostViewModel(defaults: defaults)
        XCTAssertEqual(model.disabledTools, ["WHOIS"])
        XCTAssertTrue(Set(optInNames).isSubset(of: Set(model.sections.map(\.sectionModel.service.name))))
        XCTAssertEqual(model.hiddenTools, ["DNS"])
        XCTAssertEqual(Array(model.order.prefix(2)), ["Parse URL", "DNS"])
        XCTAssertNil(defaults.object(forKey: HostViewModel.knownWhoisServicesKey))

        // Turning every new tool off after migration must survive subsequent launches.
        for name in optInNames {
            model.setToolEnabled(name, isEnabled: false)
        }
        let reloaded = HostViewModel(defaults: defaults)
        XCTAssertEqual(reloaded.disabledTools, ["WHOIS"] + optInNames)
        XCTAssertEqual(reloaded.hiddenTools, ["DNS"])
        XCTAssertEqual(reloaded.order, model.order)
    }

    @MainActor
    func testCustomizedOptInSelectionIsPreserved() throws {
        let suite = "WhoisXMLHostTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let optInNames = WhoisXMLHostAPI.allCases.map(\.name)
        let disabled = ["WHOIS"] + optInNames.filter { $0 != "Subdomains" }
        defaults.set(optInNames, forKey: HostViewModel.knownWhoisServicesKey)
        defaults.set(disabled, forKey: HostViewModel.disabledToolsKey)

        let model = HostViewModel(defaults: defaults)
        XCTAssertEqual(model.disabledTools, disabled)
        XCTAssertTrue(model.sections.contains { $0.sectionModel.service.name == "Subdomains" })
        XCTAssertEqual(HostViewModel(defaults: defaults).disabledTools, disabled)
        XCTAssertNil(defaults.object(forKey: HostViewModel.knownWhoisServicesKey))
    }

    @MainActor
    func testCatalogAdditionsAreEnabledWithoutDisablingPreviouslyAvailableTools() throws {
        let suite = "WhoisXMLHostTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let olderCatalog = Array(WhoisXMLHostAPI.allCases.prefix(3).map(\.name))
        defaults.set(olderCatalog, forKey: HostViewModel.knownWhoisServicesKey)
        defaults.set(["WHOIS"] + olderCatalog, forKey: HostViewModel.disabledToolsKey)

        let model = HostViewModel(defaults: defaults)
        XCTAssertEqual(model.disabledTools, ["WHOIS"])
        XCTAssertTrue(Set(WhoisXMLHostAPI.allCases.map(\.name)).isSubset(of: Set(model.visibleSections.map(\.sectionModel.service.name))))
    }

    @MainActor
    func testSupersededAndCancelledResponsesCannotOverwriteCurrentResults() async throws {
        let started = [expectation(description: "Older"), expectation(description: "Newer")]
        let service = DeferredWhoisXMLService(started: started)
        let model = TestWhoisXMLSection(api: .domainInfo, service: service)
        let older = Task { try await model.query(url: URL(string: "https://example.com")) }
        await fulfillment(of: [started[0]], timeout: 5)
        let newer = Task { try await model.query(url: URL(string: "https://example.com")) }
        await fulfillment(of: [started[1]], timeout: 5)
        await service.complete(1, data: Data(#"{"generation":"new"}"#.utf8))
        let latest = try await newer.value
        await service.complete(0, data: Data(#"{"generation":"old"}"#.utf8))
        do { _ = try await older.value; XCTFail("Expected superseded request to fail") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(model.latestData, latest)

        let cancelledStarted = expectation(description: "Cancelled")
        let cancelledService = DeferredWhoisXMLService(started: [cancelledStarted])
        let cancelledModel = TestWhoisXMLSection(api: .domainInfo, service: cancelledService)
        let task = Task { try await cancelledModel.query(url: URL(string: "https://example.com")) }
        await fulfillment(of: [cancelledStarted], timeout: 5)
        task.cancel()
        await cancelledService.complete(0, data: Data(#"{"generation":"cancelled"}"#.utf8))
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertNil(cancelledModel.latestData)
    }

    // Invoice units for the exact request modes used by the app, and their NetUtils charges.
    private static let drsLookupCosts: [(WhoisXMLHostAPI, Int, Int)] = [
        (.reverseIP, 5, 300), (.reverseMX, 5, 300), (.reverseNS, 5, 300), (.reverseDNS, 5, 300),
        (.reverseWhois, 1, 60), (.subdomains, 10, 600), (.discovery, 11, 660),
        (.screenshot, 1, 60), (.domainInfo, 5, 300), (.typosquatting, 1, 60),
    ]

    private static let balanceJSON = Data(#"{"data":[{"product":{"name":"Domain Research Suite"},"credits":1000}]}"#.utf8)

    private static func requestBody(_ request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var output = Data()
            var bytes = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&bytes, maxLength: bytes.count)
                if count <= 0 { break }
                output.append(contentsOf: bytes.prefix(count))
            }
            data = output
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
    }
}

private final class TestWhoisXMLSection: WhoisXMLLookupSectionModel {
    @MainActor override var canQuery: Bool { true }
}

private actor DeferredWhoisXMLService: Service {
    nonisolated let name = "Domain Info"
    nonisolated let description = "Deferred test lookup"
    private let started: [XCTestExpectation]
    private var pending = [CheckedContinuation<Data, Never>?]()
    init(started: [XCTestExpectation]) { self.started = started }
    nonisolated func endpoint(_: [String: Any?]?) -> DataFeedEndpoint? { nil }
    func query<T: Codable>(_: [String: Any?]?) async throws -> T {
        let data: Data = await withCheckedContinuation { continuation in
            let index = pending.count
            pending.append(continuation)
            started[index].fulfill()
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func complete(_ index: Int, data: Data) {
        let continuation = pending[index]
        pending[index] = nil
        continuation?.resume(returning: data)
    }
}

private final class ObservedWhoisXMLCache: TimedCache {
    private let missed: XCTestExpectation
    init(missed: XCTestExpectation) {
        self.missed = missed
        super.init(expiresIn: 600)
    }

    override func value<T>(for key: String) -> T? {
        let result: T? = super.value(for: key)
        if result == nil { missed.fulfill() }
        return result
    }
}

private final class DeferredBalanceWhoisXMLService: WhoisXMLService {
    private let gate: DeferredWhoisXMLBalance
    init(gate: DeferredWhoisXMLBalance) {
        self.gate = gate
        super.init(name: "WHOIS", description: "Deferred balance", id: "1")
    }

    override func balance(for _: String?) async throws -> Int { await gate.balance() }
}

private actor DeferredWhoisXMLBalance {
    private let started: XCTestExpectation
    private var first: CheckedContinuation<Int, Never>?
    private var remaining = [CheckedContinuation<Int, Never>]()
    private var remainingReleased = false
    private(set) var calls = 0
    init(started: XCTestExpectation) { self.started = started }

    func balance() async -> Int {
        calls += 1
        if calls == 1 {
            return await withCheckedContinuation { continuation in
                first = continuation
                started.fulfill()
            }
        }
        if remainingReleased { return 1000 }
        return await withCheckedContinuation { remaining.append($0) }
    }

    func releaseFirst() {
        first?.resume(returning: 1000)
        first = nil
    }

    func releaseRemaining() {
        remainingReleased = true
        for continuation in remaining { continuation.resume(returning: 1000) }
        remaining.removeAll()
    }
}

private final class WhoisXMLRequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values = [URLRequest]()
    func append(_ request: URLRequest) { lock.lock(); defer { lock.unlock() }; values.append(request) }
    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return values }
}

private final class WhoisXMLTestProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: ((URLRequest) throws -> (Int, Data))?
    static func setHandler(_ value: ((URLRequest) throws -> (Int, Data))?) {
        lock.lock(); defer { lock.unlock() }; handler = value
    }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handler
        Self.lock.unlock()
        do {
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "gateway-service.app")
            if url.path.hasPrefix("/_gateway/auth/") {
                let challenge = url.path.hasSuffix("/challenge")
                let response = HTTPURLResponse(url: url, statusCode: challenge ? 200 : 204, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                if challenge {
                    client?.urlProtocol(self, didLoad: Data(#"{"challenge":"test-challenge","registered":true,"expiresIn":300}"#.utf8))
                }
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-app-id"), GatewayDataFeedEndpoint.appId)
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-app-attest-key-id"), "whoisxml-test-key")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-app-attest-challenge"), "test-challenge")
            XCTAssertNotNil(request.value(forHTTPHeaderField: "x-gateway-app-attest-assertion"))
            XCTAssertNil(request.value(forHTTPHeaderField: "x-gateway-developer-key"))
            XCTAssertNotNil(request.value(forHTTPHeaderField: "x-gateway-service-host"))
            let (status, data) = try XCTUnwrap(handler)(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

private struct WhoisXMLTestAttestService: AppAttestService {
    func isSupported() async -> Bool { true }
    func generateKey() async throws -> String { "whoisxml-test-key" }
    func attestKey(_: String, clientDataHash _: Data) async throws -> Data { Data("test-attestation".utf8) }
    func generateAssertion(_: String, clientDataHash _: Data) async throws -> Data { Data("test-assertion".utf8) }
}

private actor WhoisXMLTestKeyStore: AppAttestKeyStore {
    var key: AppAttestKey?
    func load(namespace _: String) async throws -> AppAttestKey? { key }
    func save(_ key: AppAttestKey?, namespace _: String) async throws { self.key = key }
}
