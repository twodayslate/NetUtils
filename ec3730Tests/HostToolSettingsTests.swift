import XCTest
@testable import ec3730

@MainActor
final class HostToolSettingsTests: XCTestCase {
    func testDefaultsPersistAndSingleOptionOverridesInheritOtherDefaults() throws {
        let suite = "HostToolSettingsTests.\(UUID())"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        var defaults = preferences(.whois, ["rdap": "1", "freshness": "fresh"])
        storage.set(defaults.rawValue, forKey: HostToolPreferences.defaultsKey)
        XCTAssertEqual(HostToolPreferences.load(from: storage), defaults)

        var overrides = preferences(.whois, ["freshness": "live"])
        let effective = overrides.configuration(for: .whois, inheriting: defaults)
        XCTAssertEqual(effective.values["rdap"], "1")
        XCTAssertEqual(effective.creditCost, 300)
        XCTAssertEqual(defaults.configuration(for: .whois).creditCost, 60)
        defaults = preferences(.whois, ["rdap": "2", "freshness": "fresh"])
        XCTAssertEqual(overrides.configuration(for: .whois, inheriting: defaults).values["rdap"], "2")
        overrides.reset(.whois)
        XCTAssertFalse(overrides.hasOverrides(for: .whois))
        XCTAssertEqual(overrides.configuration(for: .whois, inheriting: defaults), defaults.configuration(for: .whois))
    }

    func testCorruptOrUnsupportedSettingsFallBackToValidDefaults() {
        XCTAssertEqual(HostToolPreferences(rawValue: "broken"), HostToolPreferences())
        let bad = HostToolPreferences(rawValue: #"{"whois":{"freshness":"invented","rdap":"100","apiKey":"injected"},"categorization":{"minConfidence":"nan"},"dns":{"type":"A,BOGUS"}}"#)
        XCTAssertEqual(bad.configuration(for: .whois), HostToolPreferences().configuration(for: .whois))
        XCTAssertEqual(bad.configuration(for: .categorization).values["minConfidence"], "0.55")
        XCTAssertEqual(bad.configuration(for: .dns).values["type"], "_all")
        XCTAssertNil(bad.configuration(for: .whois).values["apiKey"])
    }

    @MainActor
    func testEveryHostToolHasSettingsAndStableServiceMapping() {
        let tools = HostViewModel().sections.compactMap(\.sectionModel.service.hostTool)
        // Hidden sections are still configurable in Settings.
        let services: [Service] = [LocalDns.lookupService, FreeWhois.lookupService, WhoisXml.whoisService, WhoisXml.dnsService,
                                   WhoisXml.reputationService, WhoisXml.contactsService, WhoisXml.GeoLocationService,
                                   WhoisXml.CategorizationService, GoogleWebRisk.lookupService,
                                   CloudflareFamilyDNS.lookupService, URLParsedFeed.lookupService] + WhoisXml.additionalServices
        XCTAssertEqual(Set(services.compactMap(\.hostTool)), Set(HostTool.allCases))
        XCTAssertEqual(tools.count, HostViewModel().sections.count)
        for tool in HostTool.allCases {
            XCTAssertEqual(tool.options.first?.id, "enabled")
            XCTAssertTrue(HostToolPreferences().configuration(for: tool).isEnabled)
        }
    }

    func testCreditCostsAndExactBalanceBoundaries() {
        for (tool, changes, cost, providerCost) in [(HostTool.whois, ["freshness": "live"], 300, 5), (.reputation, ["mode": "full"], 2340, 3), (.reputation, ["mode": "fast"], 780, 1), (.reverseIP, ["includeAdditionalChecks": "1"], 420, 7)] {
            let config = preferences(tool, changes).configuration(for: tool)
            XCTAssertEqual(config.creditCost, cost)
            XCTAssertTrue(config.hasSufficientBalance(25 + providerCost, keeping: 25))
            XCTAssertFalse(config.hasSufficientBalance(24 + providerCost, keeping: 25))
            XCTAssertTrue(config.hasSufficientBalance(providerCost, keeping: 0))
            XCTAssertFalse(config.hasSufficientBalance(providerCost - 1, keeping: 0))
        }
        for tool in HostTool.allCases where tool.isPaid {
            let cost = HostToolPreferences().configuration(for: tool).creditCost
            XCTAssertGreaterThanOrEqual(cost, 10)
            XCTAssertEqual(cost % 10, 0)
        }
        XCTAssertEqual(HostToolPreferences().configuration(for: .geolocation).creditCost, 10)
        XCTAssertEqual(HostToolPreferences().configuration(for: .webRisk).creditCost, 10)
    }

    func testEstimateUsesOverridesAndDoesNotReusePreviousQuerySettings() throws {
        let suite = "HostToolSettingsTests.\(UUID())"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: storage)
        XCTAssertEqual(model.estimatedCreditCost, 4160)
        let full = preferences(.reputation, ["mode": "full"])
        XCTAssertEqual(model.estimatedCreditCost(for: URL(string: "https://example.com"), toolOverrides: full), 5720)
        XCTAssertEqual(model.estimatedCreditCost(for: URL(string: "https://google.com"), toolOverrides: full), 2340)
        let section = try XCTUnwrap(model.sections.first { $0.sectionModel.service.hostTool == .reputation })
        section.sectionModel.querySettings = full.configuration(for: .reputation)
        XCTAssertEqual(model.estimatedCreditCost, 4160)
        storage.set(full.rawValue, forKey: HostToolPreferences.defaultsKey)
        XCTAssertEqual(model.estimatedCreditCost, 5720)
        XCTAssertEqual(model.estimatedCreditCost(for: nil, toolOverrides: preferences(.reputation, ["enabled": "0"])), 3380)
    }

    func testFreeCacheRequiresFactoryRequestOptionsForEveryTool() throws {
        let url = try XCTUnwrap(URL(string: "https://google.com/"))
        for tool in HostTool.allCases {
            let defaults = HostToolPreferences().configuration(for: tool)
            XCTAssertNotNil(CachedLookupPolicy.target(for: url, configuration: defaults), tool.rawValue)
            for option in tool.options where option.id != "enabled" {
                let alternate: String
                switch option.kind {
                case .toggle: alternate = option.defaultValue == "1" ? "0" : "1"
                case .choice: alternate = try XCTUnwrap(option.choices.first { $0.id != option.defaultValue }?.id)
                case .multiple: alternate = try XCTUnwrap(option.choices.first { $0.id != option.defaultValue }?.id)
                case .confidence: alternate = "0.8"
                }
                let custom = preferences(tool, [option.id: alternate]).configuration(for: tool)
                XCTAssertNil(CachedLookupPolicy.target(for: url, configuration: custom), "\(tool.rawValue).\(option.id)")
            }
        }
        let reorderedThreats = preferences(.webRisk, ["threatTypes": "UNWANTED_SOFTWARE,MALWARE,SOCIAL_ENGINEERING"]).configuration(for: .webRisk)
        XCTAssertNotNil(CachedLookupPolicy.target(for: url, configuration: reorderedThreats))
        let sameConfidence = preferences(.categorization, ["minConfidence": "0.550"]).configuration(for: .categorization)
        XCTAssertNotNil(CachedLookupPolicy.target(for: url, configuration: sameConfidence))
        XCTAssertNil(CachedLookupPolicy.target(for: url, configuration: HostToolConfiguration(tool: .whois, values: ["rdap": "invalid"])))
    }

    func testCachedEstimateUsesEffectiveFactorySettingsInsteadOfSavedDefaults() throws {
        let suite = "HostToolSettingsTests.\(UUID())"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: storage)
        let url = try XCTUnwrap(URL(string: "https://google.com/"))
        XCTAssertTrue(model.usesFreeCache(for: url))
        XCTAssertEqual(model.estimatedCreditCost(for: url), 0)

        var saved = preferences(.reputation, ["mode": "full"])
        try saved.set("1", for: .whois, option: XCTUnwrap(HostTool.whois.options.first { $0.id == "rdap" }))
        storage.set(saved.rawValue, forKey: HostToolPreferences.defaultsKey)
        XCTAssertFalse(model.usesFreeCache(for: url))
        XCTAssertEqual(model.estimatedCreditCost(for: url), 2400)

        var query = preferences(.reputation, ["mode": "fast"])
        XCTAssertEqual(model.estimatedCreditCost(for: url, toolOverrides: query), 60)
        try query.set("0", for: .whois, option: XCTUnwrap(HostTool.whois.options.first { $0.id == "rdap" }))
        XCTAssertTrue(model.usesFreeCache(for: url, toolOverrides: query))
        XCTAssertEqual(model.estimatedCreditCost(for: url, toolOverrides: query), 0)
        XCTAssertEqual(HostToolPreferences.load(from: storage), saved)

        let excluded = preferences(.reputation, ["enabled": "0"])
        storage.set(preferences(.reputation, ["mode": "full"]).rawValue, forKey: HostToolPreferences.defaultsKey)
        XCTAssertTrue(model.usesFreeCache(for: url, toolOverrides: excluded))
        XCTAssertEqual(model.estimatedCreditCost(for: url, toolOverrides: excluded), 0)
    }

    func testCustomOptionsOnAllowlistedURLUsePaidTransportAndConfiguredCharges() async throws {
        try await withNetworkFixture { recorder, wallet in
            recorder.balance = 100
            let url = URL(string: "https://google.com/")!
            let full = self.preferences(.reputation, ["mode": "full"]).configuration(for: .reputation)
            let _: SettingsTestResponse = try await WhoisXml.reputationService.query(["domain": "google.com", "url": url, "toolSettings": full])
            XCTAssertEqual(wallet.balance, 7660)

            // A setting with no price uplift must also leave the free shared cache.
            let rdap = self.preferences(.whois, ["rdap": "1"]).configuration(for: .whois)
            let _: SettingsTestResponse = try await WhoisXml.whoisService.query(["domain": "google.com", "url": url, "toolSettings": rdap])
            XCTAssertEqual(wallet.balance, 7600)

            let threats = self.preferences(.webRisk, ["threatTypes": "MALWARE"]).configuration(for: .webRisk)
            let google = GoogleWebRisk.GoogleWebRiskLookupService()
            let _: SettingsTestResponse = try await google.query(["uri": url.absoluteString, "toolSettings": threats])
            XCTAssertEqual(wallet.balance, 7590)
            XCTAssertEqual(recorder.lookupCount, 3)
            XCTAssertTrue(recorder.requests.allSatisfy { $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") == nil })
            XCTAssertFalse(recorder.requests.contains { $0.url?.path == "/_gateway/cache" })
        }
    }

    func testEndpointOptionsAreForwardedWithoutDuplicateOrUnrelatedParameters() throws {
        let cases: [(WhoisXMLService, HostTool, [String: String], [String: String])] = [
            (WhoisXml.whoisService, .whois, ["freshness": "live", "rdap": "1", "ignoreRawTexts": "1"], ["_hardRefresh": "1", "rdap": "1", "ignoreRawTexts": "1"]),
            (WhoisXml.dnsService, .dns, ["type": "MX,TXT"], ["type": "MX,TXT"]),
            (WhoisXml.reputationService, .reputation, ["mode": "full"], ["mode": "full"]),
            (WhoisXml.contactsService, .contacts, ["hardRefresh": "1"], ["hardRefresh": "1"]),
            (WhoisXml.GeoLocationService, .geolocation, ["reverseIp": "1"], ["reverseIp": "1", "domain": "example.com"]),
            (WhoisXml.CategorizationService, .categorization, ["minConfidence": "0.8"], ["minConfidence": "0.8"]),
        ]
        for (service, tool, changes, expected) in cases {
            let config = preferences(tool, changes).configuration(for: tool)
            let url = try XCTUnwrap(try service.endpoint(["domain": "example.com", "url": XCTUnwrap(URL(string: "https://example.com")), "toolSettings": config])?.url)
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            for (key, value) in expected {
                XCTAssertEqual(items.filter { $0.name == key }.map(\.value), [value])
            }
            if tool != .geolocation { XCTAssertEqual(items.first { $0.name == "outputFormat" }?.value, "JSON") }
            XCTAssertFalse(items.contains { ["enabled", "freshness", "toolSettings"].contains($0.name) })
        }
    }

    func testAdditionalChecksAreForwardedInGETAndPOSTRequests() throws {
        for api in [WhoisXMLHostAPI.reverseIP, .reverseMX, .reverseNS, .reverseDNS] {
            let tool = try XCTUnwrap(HostTool(rawValue: api.rawValue))
            let config = preferences(tool, ["includeAdditionalChecks": "1"]).configuration(for: tool)
            let endpoint = try XCTUnwrap(WhoisXMLHostService(api).endpoint(["domain": "example.com", "ipAddress": "192.0.2.1", "toolSettings": config]) as? WhoisXml.Endpoint)
            if api.usesPOST {
                let data = try XCTUnwrap(endpoint.jsonBody)
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                XCTAssertEqual(body["includeAdditionalChecks"] as? Int, 1)
                XCTAssertEqual(endpoint.request?.httpMethod, "POST")
            } else {
                XCTAssertEqual(endpoint.queryItems.filter { $0.name == "includeAdditionalChecks" }.map(\.value), ["1"])
            }
            XCTAssertEqual(config.creditCost, 420)
        }
    }

    func testWhoisFreshnessProducesMutuallyExclusiveParametersAndCosts() {
        for freshness in ["standard", "fresh", "live", "cached", "any"] {
            let config = preferences(.whois, ["freshness": freshness]).configuration(for: .whois)
            XCTAssertEqual(config.queryItems.filter { ["_hardRefresh", "_dbOnly", "maxCacheAgeHours"].contains($0.name) }.count, 1)
            XCTAssertEqual(config.creditCost, freshness == "live" ? 300 : 60)
            XCTAssertEqual(config.bypassesCache, freshness == "live")
        }
    }

    func testWebRiskUsesSelectedThreatTypes() throws {
        let config = preferences(.webRisk, ["threatTypes": "SOCIAL_ENGINEERING"]).configuration(for: .webRisk)
        let url = try XCTUnwrap(GoogleWebRisk.lookupService.endpoint(["uri": "https://example.com", "toolSettings": config])?.url)
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.filter { $0.name == "threatTypes" }.map(\.value), ["SOCIAL_ENGINEERING"])
    }

    @MainActor
    func testWhoisCanDecodeAndDisplayRecordsWithRawTextOmitted() throws {
        let demo = try XCTUnwrap(loadJson(filename: "WhoisXmlWhoisSectionModel"))
        func stripRawText(_ object: Any) -> Any {
            if let dictionary = object as? [String: Any] {
                return dictionary.filter { !["rawText", "header", "footer", "strippedText"].contains($0.key) }.mapValues(stripRawText)
            }
            if let array = object as? [Any] { return array.map(stripRawText) }
            return object
        }
        let stripped = try stripRawText(JSONSerialization.jsonObject(with: demo))
        let data = try JSONSerialization.data(withJSONObject: stripped)
        let section = WhoisXmlWhoisSectionModel()
        XCTAssertNotNil(try section.configure(with: data))
        XCTAssertFalse(section.content.isEmpty)
    }

    @MainActor
    func testDisabledToolClearsOldResultsWithoutCallingService() async throws {
        let savedOrder = UserDefaults.standard.object(forKey: HostViewModel.orderKey)
        defer { UserDefaults.standard.set(savedOrder, forKey: HostViewModel.orderKey) }
        let service = SettingsTestService()
        let section = UrlParsedModel(URLParsedFeed.current, service: service)
        _ = try section.configure(url: XCTUnwrap(URL(string: "https://old.example")))
        let model = HostViewModel()
        model.sections = [HostViewSection(model: model, sectionModel: section)]
        await model.query(url: URL(string: "https://new.example"), toolOverrides: preferences(.urlParse, ["enabled": "0"])) { errors in
            XCTAssertTrue(errors.errors.isEmpty)
        }
        XCTAssertEqual(service.calls, 0)
        XCTAssertNil(section.dataToCopy)
        XCTAssertTrue(section.content.isEmpty)
    }

    func testDirectWhoisCanBeExcludedForOneQueryWithoutDisablingSavedTool() async throws {
        let savedOrder = UserDefaults.standard.object(forKey: HostViewModel.orderKey)
        defer { UserDefaults.standard.set(savedOrder, forKey: HostViewModel.orderKey) }
        let service = FreeWhois.LookupService { _ in
            XCTFail("A tool excluded from the query must not contact its WHOIS server")
            return nil
        }
        let section = FreeWhoisSectionModel(FreeWhois.current, service: service)
        _ = try section.configure(with: XCTUnwrap(loadJson(filename: "FreeWhoisSectionModel")))
        let model = HostViewModel()
        model.sections = [HostViewSection(model: model, sectionModel: section)]
        let saved = HostToolPreferences.load()
        await model.query(url: URL(string: "https://example.com"), toolOverrides: preferences(.freeWhois, ["enabled": "0"])) { outcome in
            guard case let .completed(errors) = outcome else { return XCTFail("A free tool must not require credits") }
            XCTAssertTrue(errors.isEmpty)
        }
        XCTAssertEqual(service.hostTool, .freeWhois)
        XCTAssertFalse(model.disabledTools.contains(service.name))
        XCTAssertEqual(HostToolPreferences.load(), saved)
        XCTAssertNil(section.dataToCopy)
        XCTAssertTrue(section.content.isEmpty)
    }

    func testAsyncRequestsRespectCostAndCacheSettings() async throws {
        try await withNetworkFixture { recorder, wallet in
            let domain = "settings-\(UUID().uuidString.lowercased()).example"
            let full = self.preferences(.reputation, ["mode": "full"]).configuration(for: .reputation)
            let fast = self.preferences(.reputation, ["mode": "fast"]).configuration(for: .reputation)
            recorder.balance = 27
            do {
                let _: SettingsTestResponse = try await WhoisXml.reputationService.query(["domain": domain, "toolSettings": full, "minimumBalance": 25])
                XCTFail("Full mode must leave the provider reserve plus three provider units")
            } catch { XCTAssertTrue(error is DataFeedError) }
            XCTAssertEqual(recorder.lookupCount, 0)
            XCTAssertEqual(wallet.balance, 10000)
            recorder.balance = 28
            let fullResult: SettingsTestResponse = try await WhoisXml.reputationService.query(["domain": domain, "toolSettings": full, "minimumBalance": 25])
            XCTAssertEqual(fullResult.mode, "full")
            XCTAssertEqual(wallet.balance, 7660)
            let fastResult: SettingsTestResponse = try await WhoisXml.reputationService.query(["domain": domain, "toolSettings": fast, "minimumBalance": 25])
            XCTAssertEqual(fastResult.mode, "fast")
            let _: SettingsTestResponse = try await WhoisXml.reputationService.query(["domain": domain, "toolSettings": full, "minimumBalance": 25])
            XCTAssertEqual(recorder.lookupCount, 2, "A changed mode must miss the cache; an unchanged mode must reuse it")
            XCTAssertEqual(wallet.balance, 6880)

            let live = self.preferences(.whois, ["freshness": "live"]).configuration(for: .whois)
            recorder.balance = 30
            for _ in 0 ..< 2 {
                let _: SettingsTestResponse = try await WhoisXml.whoisService.query(["domain": domain, "toolSettings": live, "minimumBalance": 25])
            }
            XCTAssertEqual(recorder.lookupCount, 4, "Refresh requests must always reach the provider")
            XCTAssertEqual(wallet.balance, 6280)
        }
    }

    func testCallbackRequestChecksConfiguredCreditCost() async throws {
        try await withNetworkFixture { recorder, wallet in
            recorder.balance = 29
            let live = self.preferences(.whois, ["freshness": "live"]).configuration(for: .whois)
            let finished = self.expectation(description: "Callback rejects insufficient provider balance")
            WhoisXml.whoisService.query(["domain": "callback-\(UUID()).example", "toolSettings": live, "minimumBalance": 25]) { (error: Error?, result: SettingsTestResponse?) in
                XCTAssertNotNil(error)
                XCTAssertNil(result)
                finished.fulfill()
            }
            await self.fulfillment(of: [finished], timeout: 5)
            XCTAssertEqual(recorder.lookupCount, 0)
            XCTAssertEqual(wallet.balance, 10000)
        }
    }

    func testConfiguredChargeBlocksInsufficientWalletBeforeDispatchAndFailureReleasesReservation() async throws {
        try await withNetworkFixture { _, wallet in
            let coordinator = PaidLookupCoordinator()
            let full = self.preferences(.reputation, ["mode": "full"]).configuration(for: .reputation)
            for index in 0 ..< 4 {
                _ = try await coordinator.perform(key: "full-\(index)", serviceID: "20", personalKey: false, group: .whois, configuration: full) { Data("{}".utf8) }
            }
            XCTAssertEqual(wallet.balance, 640)
            do {
                _ = try await coordinator.perform(key: "insufficient-full", serviceID: "20", personalKey: false, group: .whois, configuration: full) {
                    XCTFail("An unaffordable configured request must not dispatch")
                    return Data()
                }
                XCTFail("Expected insufficient credits")
            } catch { XCTAssertEqual(error as? CreditError, .insufficientBalance(required: 2340, available: 640)) }
            let live = self.preferences(.whois, ["freshness": "live"]).configuration(for: .whois)
            do {
                _ = try await coordinator.perform(key: "failed-live", serviceID: "1", personalKey: false, group: .whois, configuration: live) {
                    throw URLError(.cannotConnectToHost)
                }
                XCTFail("Expected provider failure")
            } catch { XCTAssertTrue(error is URLError) }
            XCTAssertEqual(wallet.balance, 640)
        }
    }

    private func withNetworkFixture(_ operation: (SettingsRequestRecorder, CreditWallet) async throws -> Void) async throws {
        let previousSession = WhoisXml.session
        let previousGoogleSession = GoogleWebRisk.session
        let previousStore = StoreKitModel.shared
        let authentication = GatewayDataFeedEndpoint.authenticationProvider
        let previousKey = WhoisXml.current.userKey
        let previousGoogleKey = GoogleWebRisk.current.userKey
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SettingsURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let ledger = MemoryCreditLedgerStorage()
        _ = try await ledger.apply(.grant(id: "fixture", amount: 10000, revoked: false, date: .now))
        let wallet = CreditWallet(storage: ledger)
        StoreKitModel.shared = StoreKitModel(wallet: wallet, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await wallet.refresh()
        GatewayDataFeedEndpoint.authenticationProvider = { .developerKey("settings-fixture") }
        WhoisXml.current.userKey = nil
        GoogleWebRisk.current.userKey = nil
        WhoisXml.session = session
        GoogleWebRisk.session = session
        defer {
            WhoisXml.session = previousSession
            GoogleWebRisk.session = previousGoogleSession
            WhoisXml.current.userKey = previousKey
            GoogleWebRisk.current.userKey = previousGoogleKey
            StoreKitModel.shared = previousStore
            GatewayDataFeedEndpoint.authenticationProvider = authentication
            session.invalidateAndCancel()
            SettingsURLProtocol.handler = nil
        }
        let recorder = SettingsRequestRecorder()
        SettingsURLProtocol.handler = { request in recorder.response(for: request) }
        try await operation(recorder, wallet)
    }

    private func preferences(_ tool: HostTool, _ values: [String: String]) -> HostToolPreferences {
        var result = HostToolPreferences()
        for option in tool.options {
            if let value = values[option.id] { result.set(value, for: tool, option: option) }
        }
        return result
    }
}

private final class SettingsTestService: Service {
    let name = "Parse URL"
    let description = "Records unexpected queries"
    var calls = 0
    func endpoint(_: [String: Any?]?) -> DataFeedEndpoint? { nil }
    func query<T: Codable>(_: [String: Any?]?) async throws -> T {
        calls += 1
        throw URLError(.unsupportedURL)
    }
}

private struct SettingsTestResponse: Codable { let mode: String }

private final class SettingsRequestRecorder {
    var balance = 0
    var lookupCount = 0
    var requests = [URLRequest]()

    func response(for request: URLRequest) -> Data {
        requests.append(request)
        if request.url?.path == "/service/account-balance" {
            return Data("{\"data\":[{\"credits\":\(balance)}]}".utf8)
        }
        lookupCount += 1
        let mode = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "mode" }?.value ?? "whois"
        return Data("{\"mode\":\"\(mode)\"}".utf8)
    }
}

private final class SettingsURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> Data)?
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let data = Self.handler?(request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
