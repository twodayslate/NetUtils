import AppServices
import XCTest
@testable import ec3730

@MainActor
final class CachedLookupTests: XCTestCase {
    func testOnboardingPaidFieldsComeFromTheFreeQueryResponseWithoutCredits() async throws {
        let storage = UnavailableCacheTestLedger()
        try await withFixture(storage: storage) {
            var preferences = HostToolPreferences()
            let type = try XCTUnwrap(HostTool.dns.options.first { $0.id == "type" })
            preferences.set("MX", for: .dns, option: type)
            UserDefaults.standard.set(preferences.rawValue, forKey: HostToolPreferences.defaultsKey)
            WhoisXml.current.userKey = "onboarding-personal-fixture"
            CacheTestProtocol.responseOverrides = [
                "whoisxml-ssl-certificates": Data(#"{"certificates":[{"subject":{"commonName":"example.com"},"issuer":{"commonName":"Fixture Issuer"},"validTo":"2027-01-01 UTC"}]}"#.utf8),
                "whoisxml-ip-netblocks": Data(#"{"result":{"inetnums":[{"inetnum":"192.0.2.0 - 192.0.2.255","netname":"FIXTURE-NET","as":{"name":"Fixture Provider"}}]}}"#.utf8),
                "whoisxml-domains-subdomains-discovery": Data(#"{"domainsCount":1,"domainsList":["fixture.example.com"]}"#.utf8),
            ]

            for topic in HostOnboardingTopic.allCases {
                let snapshot = try await HostOnboardingFlow.queryExample(url: URL(string: "https://example.com/")!, topic: topic, paid: true)
                if topic == .dns {
                    XCTAssertTrue(snapshot.facts.isEmpty, "Address-only responses must not invent email policies")
                } else {
                    XCTAssertFalse(snapshot.facts.isEmpty)
                }
            }
            let requests = CacheTestProtocol.requests.filter { $0.url?.path != "/_gateway/cache" }
            XCTAssertEqual(Set(requests.compactMap { $0.value(forHTTPHeaderField: "x-gateway-service-id") }),
                           ["26", "whoisxml-ssl-certificates", "whoisxml-ip-netblocks", "whoisxml-domains-subdomains-discovery"])
            XCTAssertEqual(requests.count, 5, "Infrastructure uses the cached DNS address and a cached netblocks request")
            let netblocks = try XCTUnwrap(requests.first { $0.value(forHTTPHeaderField: "x-gateway-service-id") == "whoisxml-ip-netblocks" })
            XCTAssertEqual(URLComponents(url: netblocks.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "ip" }?.value,
                           "192.0.2.1", "Use the shared DNS snapshot, not the device's live IP")
            for request in requests {
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-cache-ttl"), "7776000")
                XCTAssertNil(request.value(forHTTPHeaderField: "x-gateway-service-token"))
                if request.value(forHTTPHeaderField: "x-gateway-service-id") == "26" {
                    XCTAssertEqual(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "type" }?.value, "_all")
                }
            }
            XCTAssertEqual(HostToolPreferences.load(from: .standard), preferences)
            XCTAssertEqual(storage.calls, 0)
            XCTAssertNil(StoreKitModel.shared.creditBalance)
            XCTAssertFalse(StoreKitModel.shared.hasCheckedEntitlements)
        }
    }

    func testDemoRerunRestoresAllToolsWithoutChangingPersonalChoicesOrSpendingCredits() async throws {
        let storage = UnavailableCacheTestLedger()
        try await withFixture(storage: storage) {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let catalog = HostSectionModel.availableModels()
            let names = catalog.map(\.service.name)
            let disabled = names.filter { $0 != HostTool.urlParse.serviceName }
            let hidden = [HostTool.dns.serviceName]
            defaults.set(disabled, forKey: HostViewModel.disabledToolsKey)
            defaults.set(hidden, forKey: HostViewModel.hiddenToolsKey)
            var saved = HostToolPreferences()
            try saved.set("full", for: .reputation, option: XCTUnwrap(HostTool.reputation.options.first { $0.id == "mode" }))
            try saved.set("0", for: .dns, option: XCTUnwrap(HostTool.dns.options.first { $0.id == "enabled" }))
            defaults.set(saved.rawValue, forKey: HostToolPreferences.defaultsKey)
            let model = HostViewModel(defaults: defaults, demoCatalog: {
                catalog.map { tool in
                    guard tool.service.creditServiceID == nil else { return tool }
                    return CachedLocalLookupSpy(tool.dataFeed, service: tool.service)
                }
            })
            let draft = HostPageState(defaults: defaults)
            try draft.toolOverrides.set("0", for: .reputation, option: XCTUnwrap(HostTool.reputation.options.first { $0.id == "enabled" }))
            let overrides = draft.toolOverrides
            let first = draft.lookupRequest(demo: true, preferences: saved)
            await model.query(url: first.url, toolOverrides: first.options, useDemoFallback: true)
            XCTAssertEqual(draft.results(in: model, demo: true).map(\.sectionModel.service.hostTool), [.urlParse])
            let rerun = draft.lookupRequest(demo: true, preferences: saved, replay: model.hasRunDemo)
            for tool in HostTool.allCases {
                let config = rerun.options.configuration(for: tool, inheriting: saved)
                XCTAssertTrue(config.isEnabled && config.usesDefaultRequestSettings, tool.serviceName)
            }
            await model.query(url: rerun.url, toolOverrides: rerun.options, useDemoFallback: true) { outcome in
                guard case let .completed(errors) = outcome else { return XCTFail("Free replay was blocked") }
                XCTAssertTrue(errors.isEmpty, errors.map(\.localizedDescription).joined(separator: "\n"))
            }
            XCTAssertEqual(model.resultSections.count, HostTool.allCases.count)
            XCTAssertEqual(Set(draft.results(in: model, demo: true).map(\.sectionModel.service.name)), Set(names))
            XCTAssertTrue(model.resultSections.allSatisfy { $0.sectionModel.querySettings?.isEnabled != false })
            let hosted = CacheTestProtocol.requests.filter { $0.url?.path != "/_gateway/cache" }
            XCTAssertEqual(Set(hosted.compactMap { $0.value(forHTTPHeaderField: "x-gateway-service-id") }).count, CreditCatalog.serviceCharges.count)
            XCTAssertTrue(hosted.allSatisfy { $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") == "7776000" })
            XCTAssertEqual(storage.calls, 0)
            XCTAssertFalse(StoreKitModel.shared.hasCheckedEntitlements)
            let order = model.order
            let original = model.visibleReplaySections.map(\.sectionModel.service.name)
            let secondDisabled = try XCTUnwrap(original.dropFirst(2).first)
            model.moveVisibleTool(secondDisabled, by: -1, inReplay: true)
            XCTAssertNotEqual(model.visibleReplaySections.map(\.sectionModel.service.name), original)
            model.moveVisibleTool(HostTool.urlParse.serviceName, by: 1, inReplay: true)
            model.setToolVisibility(HostTool.urlParse.serviceName, isVisible: false, inReplay: true)
            XCTAssertEqual(model.visibleReplaySections.count, original.count - 1)
            XCTAssertEqual(model.order, order)
            XCTAssertEqual(model.disabledTools, disabled)
            XCTAssertEqual(model.hiddenTools, hidden)
            XCTAssertEqual(model.savedToolPreferences, saved)
            XCTAssertEqual(draft.toolOverrides, overrides)
            XCTAssertEqual(model.visibleSections.map(\.sectionModel.service.hostTool), [.urlParse])
            draft.mode = .dismissed
            draft.prepareGuide(in: model)
            XCTAssertEqual(model.visibleReplaySections.map(\.sectionModel.service.name), original)
            XCTAssertEqual(model.order, order)
        }
    }

    func testBrowsingToolsBeforeLookupKeepsFiltersAndOrderLocalThroughTheFirstDemo() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let draft = HostPageState(defaults: defaults)
        let host = HostViewModel(defaults: defaults, demoCatalog: {
            let local = LocalDnsModel()
            return [UrlParsedModel(), CachedLocalLookupSpy(local.dataFeed, service: local.service)]
        })
        host.sections = host.sections.filter {
            [.urlParse, .localDNS].contains($0.sectionModel.service.hostTool)
        }
        let original = host.order
        let second = try XCTUnwrap(original.dropFirst().first)
        draft.prepareGuide(in: host)
        draft.mode = .browsing
        let preview = draft.results(in: host, demo: true)
        let first = try XCTUnwrap(preview.first)
        XCTAssertTrue(preview.allSatisfy(\.isReplay))
        XCTAssertFalse(host.willReplayDemo)
        XCTAssertFalse(draft.usesReplay(in: host))
        first.isExpanded = false
        XCTAssertTrue(host.collapsedReplayTools.contains(first.id))
        host.moveVisibleTool(first.sectionModel.service.name, by: 1, inReplay: first.isReplay)
        host.setToolVisibility(first.sectionModel.service.name, isVisible: false, inReplay: first.isReplay)
        XCTAssertEqual(draft.results(in: host, demo: true).map(\.sectionModel.service.name), [second])
        XCTAssertEqual(draft.results(in: host, demo: false).map(\.sectionModel.service.name), original)
        await host.query(url: CachedLookupPolicy.inputURL("example.com"), useDemoFallback: true)
        XCTAssertEqual(host.resultSections.map(\.sectionModel.service.name), Array(original.reversed()))
        XCTAssertEqual(draft.results(in: host, demo: true).map(\.sectionModel.service.name), [second])
        XCTAssertEqual(draft.results(in: host, demo: false).map(\.sectionModel.service.name), original)
        XCTAssertEqual(defaults.stringArray(forKey: HostViewModel.orderKey), original)
        XCTAssertEqual(defaults.stringArray(forKey: HostViewModel.hiddenToolsKey), [])
    }

    func testManageToolsPreservesPreviewOrderVisibilityAndExpansion() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults)
        let dnsName = HostTool.localDNS.serviceName
        host.setToolEnabled(dnsName, isEnabled: false)
        let personal = host.order
        host.previewDemoTools()
        let first = try XCTUnwrap(host.visibleReplaySections.first)
        let name = first.sectionModel.service.name
        first.isExpanded = false
        host.moveVisibleTool(name, by: 1, inReplay: true)
        host.setToolVisibility(name, isVisible: false, inReplay: true)
        var expected = personal
        expected.swapAt(0, 1)
        host.setToolEnabled(dnsName, isEnabled: true)
        XCTAssertEqual(host.replaySections?.map(\.sectionModel.service.name), expected + [dnsName])
        XCTAssertEqual(host.hiddenReplayTools, [name])
        XCTAssertFalse(first.isExpanded)
        XCTAssertEqual(host.order, personal + [dnsName])
        XCTAssertTrue(host.hiddenTools.isEmpty)
        host.setToolEnabled(dnsName, isEnabled: false)
        XCTAssertEqual(host.replaySections?.map(\.sectionModel.service.name), expected)
        XCTAssertEqual(host.hiddenReplayTools, [name])
        XCTAssertFalse(first.isExpanded)
    }

    func testOpeningGuideDuringPersonalExampleWaitsForIsolatedResults() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let draft = HostPageState(defaults: defaults)
        draft.mode = .dismissed
        let parser = UrlParsedModel()
        let spy = CachedLocalLookupSpy(parser.dataFeed, service: parser.service)
        let host = HostViewModel(defaults: defaults, demoCatalog: {
            let local = LocalDnsModel()
            return [UrlParsedModel(), CachedLocalLookupSpy(local.dataFeed, service: local.service)]
        })
        host.sections = [HostViewSection(model: host, sectionModel: spy)]
        host.hiddenTools = [parser.service.name]
        spy.beforeReturning = {
            XCTAssertTrue(host.isQuerying)
            draft.prepareGuide(in: host)
            draft.mode = .browsing
            XCTAssertTrue(draft.results(in: host, demo: true).isEmpty)
            XCTAssertFalse(host.willReplayDemo)
        }
        defer { spy.beforeReturning = nil }
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        await host.query(url: example) { draft.finishPersonalLookup(in: host, outcome: $0) }
        let saved = try XCTUnwrap(draft.results(in: host, demo: true).first)
        XCTAssertTrue(saved.isReplay)
        XCTAssertFalse(saved.sectionModel === spy)
        XCTAssertTrue(draft.hasExampleResults(in: host))
        XCTAssertTrue(host.willReplayDemo)
        host.setToolVisibility(saved.sectionModel.service.name, isVisible: false, inReplay: saved.isReplay)
        XCTAssertTrue(host.visibleReplaySections.isEmpty)
        XCTAssertEqual(host.hiddenTools, [parser.service.name])
        XCTAssertTrue(host.personalResults.isEmpty)
        host.setToolVisibility(parser.service.name, isVisible: true)
        XCTAssertEqual(host.personalResults.first?.id, saved.id)
        await host.query(url: example, useDemoFallback: true)
        XCTAssertEqual(host.visibleReplaySections.map(\.sectionModel.service.hostTool), [.urlParse, .localDNS])
        XCTAssertTrue(host.personalResults.first?.sectionModel === spy)
    }

    func testGuideAdoptsPendingFailureWithoutAlertingTwice() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults)
        let draft = HostPageState(defaults: defaults)
        draft.mode = .dismissed
        draft.onboarding.step = .personalize
        let local = LocalDnsModel()
        let lookup = CachedLocalLookupSpy(local.dataFeed, service: local.service)
        host.sections = [HostViewSection(model: host, sectionModel: lookup)]
        host.hiddenTools = [local.service.name]
        let timeout = URLError(.timedOut)
        let message = HostLookupFailure.timeout.errorDescription
        lookup.error = timeout
        lookup.beforeReturning = {
            draft.prepareGuide(in: host)
            draft.mode = .browsing
        }
        defer { lookup.beforeReturning = nil }
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        await host.query(url: example) { outcome, tools in
            draft.finishPersonalLookup(in: host, outcome: outcome)
            let visible = draft.results(in: host, demo: true)
            XCTAssertEqual(draft.onboarding.step, .explore)
            XCTAssertFalse(draft.hasExampleResults(in: host))
            XCTAssertEqual(visible.first?.sectionModel.failureMessage, message)
            XCTAssertNil(host.alertMessage(for: outcome, queried: tools, showing: visible))
            XCTAssertEqual(host.alertMessage(for: outcome, queried: tools, showing: []), message)
            // A new failure in the same service must not be masked by the previous snapshot.
            lookup.recordFailure(timeout, for: example)
            XCTAssertEqual(host.alertMessage(for: outcome, queried: tools, showing: visible), message)
        }
    }

    func testDisablingToolsDuringLookupKeepsTheirHistoryAndUnseenFailure() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults)
        let parser = UrlParsedModel()
        let local = LocalDnsModel()
        let lookup = CachedLocalLookupSpy(local.dataFeed, service: local.service)
        let selected = [parser.service.name, local.service.name]
        host.disabledTools = host.order.filter { !selected.contains($0) }
        host.sections = [parser, lookup].map { HostViewSection(model: host, sectionModel: $0) }
        lookup.error = URLError(.timedOut)
        lookup.beforeReturning = {
            XCTAssertTrue(host.isQuerying)
            for name in selected { host.setToolEnabled(name, isEnabled: false) }
        }
        defer { lookup.beforeReturning = nil }

        let address = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        var saved: HostDataGroup?
        await host.query(url: address) { outcome, tools in
            XCTAssertTrue(host.personalResults.isEmpty)
            XCTAssertEqual(tools.map(\.service.name), selected)
            let alert = host.alertMessage(for: outcome, queried: tools, showing: host.personalResults)
            XCTAssertEqual(alert, HostLookupFailure.timeout.errorDescription)
            saved = HostDataGroup(context: context, url: address, sections: tools)
        }
        let group = try XCTUnwrap(saved)
        XCTAssertEqual(group.resultCounts?.successes, 1)
        XCTAssertEqual(group.resultCounts?.failed, 1)
        XCTAssertEqual(group.results.first { $0.service == local.service.name }?.failure, .timeout)
        XCTAssertTrue(host.sections.isEmpty)
    }

    func testActionableLookupErrorsAlertEvenWithVisibleCards() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults)
        let tool = try XCTUnwrap(host.sections.first?.sectionModel)
        for code in [URLError.notConnectedToInternet, .networkConnectionLost, .badURL, .unsupportedURL] {
            let error = URLError(code)
            tool.recordFailure(error, for: nil)
            let reason: HostLookupFailure = [.badURL, .unsupportedURL].contains(code) ? .invalidURL : .offline
            let outcome = HostViewModel.QueryOutcome.completed([error, error, URLError(.timedOut)])
            let message = host.alertMessage(for: outcome, queried: [tool], showing: host.sections)
            XCTAssertEqual(message, reason.errorDescription)
            XCTAssertEqual(tool.failureMessage, reason.errorDescription)
        }
        let blocked = CachedLookupPolicy.unavailable
        let message = host.alertMessage(for: .blocked(blocked), queried: [], showing: [])
        XCTAssertEqual(message, blocked.localizedDescription)
        XCTAssertNil(host.alertMessage(for: .completed([]), queried: [], showing: []))
        let ignored: [Error] = [CancellationError(), MoreStoreKitError.NotPurchased]
        XCTAssertNil(host.alertMessage(for: .completed(ignored), queried: [tool], showing: []))
    }

    func testFirstDemoRevealsHiddenResultsWhenVisibleToolsFailOrReturnNoRecords() async throws {
        try await withFixture {
            for mode in [CacheTestProtocol.Mode.cacheHit, .expired, .emptyDNS] {
                let suite = UUID().uuidString
                let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
                defer { defaults.removePersistentDomain(forName: suite) }
                let hidden = [HostTool.urlParse.serviceName]
                defaults.set(hidden, forKey: HostViewModel.hiddenToolsKey)
                let host = HostViewModel(defaults: defaults, demoCatalog: { [UrlParsedModel(), WhoisXmlDnsSectionModel()] })
                host.sections = host.sections.filter { [.urlParse, .dns].contains($0.sectionModel.service.hostTool) }
                let draft = HostPageState(defaults: defaults)
                let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
                CacheTestProtocol.mode = mode
                await host.query(url: example, useDemoFallback: true)
                XCTAssertTrue(draft.hasExampleResults(in: host))
                let visible = draft.results(in: host, demo: true)
                let first = try XCTUnwrap(visible.first?.sectionModel)
                XCTAssertEqual(visible.map(\.sectionModel.service.hostTool),
                               mode == .cacheHit ? [.dns] : [.dns, .urlParse])
                XCTAssertEqual(first.failureMessage != nil, mode == .expired)
                XCTAssertEqual(first.hasNoRecords, mode == .emptyDNS)
                XCTAssertEqual(draft.results(in: host, demo: false).map(\.sectionModel.service.hostTool), [.dns])
                XCTAssertEqual(host.hiddenTools, hidden)
                XCTAssertEqual(defaults.stringArray(forKey: HostViewModel.hiddenToolsKey), hidden)
            }
        }
    }

    func testEmptyDNSStaysOnCaseStudyUntilRetryReturnsRecords() async throws {
        try await withFixture {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let host = HostViewModel(defaults: defaults, demoCatalog: { [WhoisXmlDnsSectionModel()] })
            let draft = HostPageState(defaults: defaults)
            let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
            draft.onboarding.step = .explore
            for mode in [CacheTestProtocol.Mode.emptyDNS, .cacheHit] {
                CacheTestProtocol.mode = mode
                let origin = draft.onboarding.navigationID
                await host.query(url: example, useDemoFallback: true)
                let card = try XCTUnwrap(host.visibleReplaySections.first?.sectionModel)
                XCTAssertTrue(card.isExampleAttempt)
                XCTAssertNil(card.lookupFailure)
                XCTAssertEqual(card.hasNoRecords, mode == .emptyDNS)
                XCTAssertEqual(draft.hasExampleResults(in: host), mode == .cacheHit)
                draft.onboarding.completeDemoLookup(
                    url: example, hasResults: draft.hasExampleResults(in: host), from: origin
                )
                XCTAssertEqual(draft.onboarding.step, mode == .cacheHit ? .email : .explore)
            }
        }
    }

    func testEmptyProviderCollectionsWaitForRecordsAndSurviveHistory() async throws {
        try await withFixture {
            let persistence = PersistenceController(inMemory: true)
            let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
            let fixtures: [(WhoisXMLHostAPI, String)] = [
                (.discovery, #"{"domainsCount":0,"domainsList":[]}"#),
                (.reverseWhois, #"{"domainsCount":0,"domainsList":[]}"#),
                (.subdomains, #"{"result":{"count":0,"records":[]}}"#),
                (.reverseIP, #"{"query":"example.com","result":[],"size":0}"#),
                (.reverseMX, #"{"query":"example.com","result":[],"size":0}"#),
                (.reverseNS, #"{"query":"example.com","result":[],"size":0}"#),
                (.reverseDNS, #"{"query":"example.com","result":[],"size":0}"#),
                (.sslCertificates, #"{"domain":"example.com","certificates":[],"count":0}"#),
                (.ipNetblocks, #"{"result":{"count":0,"inetnums":[]}}"#),
                (.ipNetblocks, #"{"result":{"count":0,"records":[]}}"#),
            ]
            for (serviceAPI, response) in fixtures {
                let suite = UUID().uuidString
                let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
                defer { defaults.removePersistentDomain(forName: suite) }
                let host = HostViewModel(defaults: defaults, demoCatalog: {
                    [WhoisXMLLookupSectionModel(api: serviceAPI)]
                })
                let draft = HostPageState(defaults: defaults)
                draft.onboarding.step = .explore
                for empty in [true, false] {
                    let json = empty ? response : serviceAPI.demoJSON
                    CacheTestProtocol.responseOverrides = [serviceAPI.serviceID: Data(json.utf8)]
                    let origin = draft.onboarding.navigationID
                    await host.query(url: example, useDemoFallback: true)
                    let card = try XCTUnwrap(host.visibleReplaySections.first?.sectionModel)
                    XCTAssertNil(card.lookupFailure, serviceAPI.name)
                    XCTAssertEqual(card.hasNoRecords, empty, serviceAPI.name)
                    XCTAssertEqual(draft.hasExampleResults(in: host), !empty, serviceAPI.name)
                    draft.onboarding.completeDemoLookup(
                        url: example, hasResults: draft.hasExampleResults(in: host), from: origin
                    )
                    XCTAssertEqual(draft.onboarding.step, empty ? .explore : .email, serviceAPI.name)
                    try assertProviderHistory(card, original: json, empty: empty, in: persistence)
                }
            }
        }
    }

    private func assertProviderHistory(_ card: HostSectionModel, original json: String, empty: Bool,
                                       in persistence: PersistenceController) throws {
        let context = persistence.container.viewContext
        let address = try XCTUnwrap(card.latestQueriedUrl)
        let group = try XCTUnwrap(HostDataGroup(context: context, url: address, sections: [card]))
        try context.save()
        XCTAssertEqual(group.resultCounts?.failed, 0)
        let result = try XCTUnwrap(group.results.first)
        let restored = try XCTUnwrap(HostSectionModel.configure(with: result, group: group))
        XCTAssertEqual(restored.hasNoRecords, empty)
        XCTAssertEqual(restored.isExampleResult, !empty)
        XCTAssertEqual(restored.latestData, card.latestData)
        let copied = try XCTUnwrap(card.dataToCopy?.data(using: .utf8))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: copied) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
    }

    func testFirstDemoReordersFailuresAndSkipsExcludedToolsWithoutChangingPreferences() async throws {
        try await withFixture {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let host = HostViewModel(defaults: defaults, demoCatalog: {
                let local = LocalDnsModel()
                return [CachedLocalLookupSpy(local.dataFeed, service: local.service), WhoisXmlDnsSectionModel(),
                        WhoisXmlReputationSectionModel(), UrlParsedModel()]
            })
            host.sections = host.sections.filter { [.localDNS, .dns, .reputation, .urlParse].contains($0.sectionModel.service.hostTool) }
            let draft = HostPageState(defaults: defaults)
            let order = host.order
            var options = HostToolPreferences()
            try options.set("0", for: .reputation, option: XCTUnwrap(HostTool.reputation.options.first { $0.id == "enabled" }))
            CacheTestProtocol.mode = .expired
            await host.query(url: CachedLookupPolicy.inputURL("example.com"), toolOverrides: options, useDemoFallback: true)
            let initial = draft.results(in: host, demo: true)
            XCTAssertEqual(initial.map(\.sectionModel.service.hostTool), [.localDNS, .dns, .urlParse])
            XCTAssertTrue(initial.allSatisfy(\.isReplay))
            let dns = try XCTUnwrap(initial.first { $0.sectionModel.service.hostTool == .dns })
            XCTAssertNotNil(dns.sectionModel.failureMessage)
            let basic = try XCTUnwrap(initial.first?.sectionModel)
            basic.content = [.row(title: "Address", content: "192.0.2.1")]
            XCTAssertTrue(HostOnboardingStep.email.resultSection(in: initial)?.sectionModel === basic)
            host.moveVisibleTool(HostTool.urlParse.serviceName, by: -1, inReplay: true)
            XCTAssertEqual(draft.results(in: host, demo: true).map(\.sectionModel.service.hostTool), [.localDNS, .urlParse, .dns])
            dns.isExpanded = false
            host.setToolVisibility(HostTool.dns.serviceName, isVisible: false, inReplay: true)
            XCTAssertEqual(host.order, order)
            XCTAssertTrue(host.hiddenTools.isEmpty)
            XCTAssertTrue(host.sections.allSatisfy { $0.sectionModel.failureMessage == nil })
            let requestCount = CacheTestProtocol.requests.count
            draft.mode = .dismissed
            draft.prepareGuide(in: host)
            draft.mode = .browsing
            let reopened = draft.results(in: host, demo: true)
            XCTAssertEqual(reopened.map(\.sectionModel.service.hostTool), [.localDNS, .dns, .urlParse])
            XCTAssertTrue(reopened.allSatisfy(\.isExpanded))
            XCTAssertTrue(reopened.contains { $0.sectionModel === dns.sectionModel })
            XCTAssertEqual(CacheTestProtocol.requests.count, requestCount)
        }
    }

    func testFailedOnlyDemoStaysOnCaseStudyAndRecoversOnRetry() async throws {
        try await withFixture {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let host = HostViewModel(defaults: defaults, demoCatalog: { [WhoisXmlDnsSectionModel()] })
            host.sections = host.sections.filter { $0.sectionModel.service.hostTool == .dns }
            host.hiddenTools = [HostTool.dns.serviceName]
            let draft = HostPageState(defaults: defaults)
            draft.onboarding.step = .explore
            let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))

            @MainActor
            func runDemo() async {
                let origin = draft.onboarding.navigationID
                await host.query(url: example, useDemoFallback: true)
                draft.onboarding.completeDemoLookup(
                    url: example, hasResults: draft.hasExampleResults(in: host), from: origin
                )
            }

            CacheTestProtocol.mode = .expired
            await runDemo()
            let failed = try XCTUnwrap(draft.results(in: host, demo: true).first?.sectionModel)
            XCTAssertTrue(failed.isExampleAttempt)
            XCTAssertNotNil(failed.failureMessage)
            XCTAssertFalse(draft.hasExampleResults(in: host))
            XCTAssertEqual(draft.onboarding.step, .explore)
            XCTAssertTrue(host.visibleSections.isEmpty)

            CacheTestProtocol.mode = .cacheHit
            await runDemo()
            XCTAssertEqual(draft.onboarding.step, .email)
            XCTAssertNil(host.visibleReplaySections.first?.sectionModel.failureMessage)
            XCTAssertTrue(host.visibleSections.isEmpty)

            CacheTestProtocol.mode = .expired
            await runDemo()
            XCTAssertEqual(draft.onboarding.step, .explore)
            XCTAssertNotNil(host.visibleReplaySections.first?.sectionModel.failureMessage)
        }
    }

    func testPersonalFailureClearsDataAndRecoversInTheSameCard() async throws {
        try await withFixture {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let host = HostViewModel(defaults: defaults)
            host.sections = host.sections.filter { $0.sectionModel.service.hostTool == .dns }
            let card = try XCTUnwrap(host.sections.first?.sectionModel)
            let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
            await host.query(url: example)
            XCTAssertNotNil(card.dataToCopy)
            CacheTestProtocol.mode = .expired
            await host.query(url: example)
            XCTAssertNotNil(card.failureMessage)
            XCTAssertTrue(card.content.isEmpty)
            XCTAssertNil(card.dataToCopy)
            XCTAssertNil(card.latestData)

            let draft = HostPageState(defaults: defaults)
            draft.onboarding.step = .connections
            draft.prepareGuide(in: host)
            XCTAssertEqual(draft.onboarding.step, .explore)
            let snapshot = try XCTUnwrap(draft.results(in: host, demo: true).first?.sectionModel)
            XCTAssertFalse(snapshot === card)
            XCTAssertEqual(snapshot.failureMessage, card.failureMessage)
            CacheTestProtocol.mode = .cacheHit
            await host.query(url: example)
            XCTAssertNil(card.failureMessage)
            XCTAssertNotNil(card.latestData)
            XCTAssertNotNil(snapshot.failureMessage)
            XCTAssertFalse(snapshot.isExampleResult)
        }
    }

    func testDemoRerunReplacesOldRowsEvenWhenTheDNSCacheExpires() async throws {
        try await withFixture {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let host = HostViewModel(defaults: defaults, demoCatalog: { [UrlParsedModel(), WhoisXmlDnsSectionModel()] })
            let draft = HostPageState(defaults: defaults)
            host.sections = host.sections.filter { [.urlParse, .dns].contains($0.sectionModel.service.hostTool) }
            let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
            let personal = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
            await host.query(url: example, useDemoFallback: true)
            XCTAssertEqual(draft.results(in: host, demo: true).count, 2)
            draft.rememberExample(in: host)
            var excluded = HostToolPreferences()
            try excluded.set("0", for: .dns, option: XCTUnwrap(HostTool.dns.options.first { $0.id == "enabled" }))
            await host.query(url: personal, toolOverrides: excluded)
            XCTAssertEqual(draft.results(in: host, demo: true).count, 2)
            await host.query(url: example, toolOverrides: excluded, useDemoFallback: true)
            let rows = draft.results(in: host, demo: true)
            let dns = try XCTUnwrap(HostOnboardingStep.email.resultSection(in: rows)?.sectionModel)
            XCTAssertTrue(host.resultSections.contains { $0.sectionModel === dns })
            XCTAssertTrue(try XCTUnwrap(dns.querySettings).isEnabled)

            CacheTestProtocol.mode = .expired
            await host.query(url: example, useDemoFallback: true) { outcome in
                XCTAssertFalse(outcome.errors.isEmpty)
            }
            let retried = draft.results(in: host, demo: true)
            XCTAssertEqual(retried.map(\.sectionModel.service.hostTool), [.dns, .urlParse])
            let failed = try XCTUnwrap(HostOnboardingStep.email.resultSection(in: retried)?.sectionModel)
            XCTAssertNotNil(failed.failureMessage)
            XCTAssertFalse(failed.isExampleResult)
            XCTAssertNil(failed.dataToCopy)
            XCTAssertNil(failed.latestData)
            XCTAssertTrue(failed.content.isEmpty)
            draft.rememberExample(in: host)
            await host.query(url: personal, toolOverrides: excluded)
            XCTAssertTrue(draft.results(in: host, demo: true).first?.sectionModel === failed)
            CacheTestProtocol.mode = .cacheHit
            await host.query(url: example, useDemoFallback: true)
            let recovered = try XCTUnwrap(HostOnboardingStep.email.resultSection(in: draft.results(in: host, demo: true)))
            XCTAssertNil(recovered.sectionModel.failureMessage)
            XCTAssertTrue(recovered.sectionModel.isExampleResult)
        }
    }

    func testReopeningAfterReplayUsesFreshExampleWithoutExpiredDNS() async throws {
        try await withFixture {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let host = HostViewModel(defaults: defaults, demoCatalog: { [UrlParsedModel(), WhoisXmlDnsSectionModel()] })
            let draft = HostPageState(defaults: defaults)
            host.sections = host.sections.filter { [.urlParse, .dns].contains($0.sectionModel.service.hostTool) }
            let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
            await host.query(url: example, useDemoFallback: true)
            await host.query(url: example, useDemoFallback: true)
            XCTAssertNotNil(HostOnboardingStep.email.resultSection(in: draft.results(in: host, demo: true)))
            draft.onboarding = HostOnboardingFlow { url, topic, paid in
                if paid { return try await HostOnboardingFlow.queryExample(url: url, topic: topic, paid: true) }
                return HostOnboardingQuerySnapshot(facts: [], source: "Local fixture", checkedAt: .now)
            }
            draft.onboarding.step = .email
            await draft.onboarding.loadComparison()
            guard case .loaded = draft.onboarding.paidResult else { return XCTFail("Expected initial DNS data") }

            draft.mode = .dismissed
            CacheTestProtocol.mode = .expired
            await host.query(url: example) { outcome in
                guard case let .completed(errors) = outcome else { return XCTFail("Lookup was blocked") }
                XCTAssertFalse(errors.isEmpty)
            }
            let live = try XCTUnwrap(host.visibleSections.first { $0.sectionModel.service.hostTool == .urlParse })
            draft.mode = .browsing
            XCTAssertFalse(draft.usesReplay(in: host))
            let reopened = draft.results(in: host, demo: true)
            XCTAssertEqual(reopened.map(\.sectionModel.service.hostTool), [.dns, .urlParse])
            XCTAssertTrue(reopened.last?.sectionModel === live.sectionModel)
            XCTAssertNotNil(HostOnboardingStep.email.resultSection(in: reopened)?.sectionModel.failureMessage)
            await draft.onboarding.loadComparison()
            guard case .unavailable = draft.onboarding.paidResult else { return XCTFail("Expanded guide reused expired DNS") }

            draft.rememberExample(in: host)
            await host.query(url: example)
            let saved = draft.results(in: host, demo: true)
            XCTAssertEqual(saved.map(\.sectionModel.service.hostTool), [.dns, .urlParse])
            XCTAssertNotNil(saved.first?.sectionModel.failureMessage)
        }
    }

    func testRerunningDemoInvalidatesFullScreenComparisonsAcrossTopics() async throws {
        try await withFixture {
            let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
            let flow = HostOnboardingFlow { url, topic, paid in
                if paid { return try await HostOnboardingFlow.queryExample(url: url, topic: topic, paid: true) }
                return HostOnboardingQuerySnapshot(facts: [], source: "Local fixture", checkedAt: .now)
            }
            flow.step = .explore
            flow.completeDemoLookup(url: example, hasResults: true, from: flow.navigationID)
            for step in [HostOnboardingStep.certificates, .email] {
                flow.step = step
                await flow.loadComparison()
                guard case .loaded = flow.paidResult else { return XCTFail("Expected a cached comparison for \(step)") }
            }
            let previousTask = flow.comparisonTaskID
            CacheTestProtocol.mode = .expired
            // A partial run still produces a local Parse URL row.
            flow.completeDemoLookup(url: example, hasResults: true, from: flow.navigationID)
            XCTAssertEqual(flow.step, .email)
            XCTAssertNotEqual(flow.comparisonTaskID, previousTask)
            guard case .idle = flow.paidResult, case .idle = flow.freeResult else {
                return XCTFail("The open page must drop both sides of the previous comparison")
            }
            for step in [HostOnboardingStep.email, .certificates] {
                flow.step = step
                await flow.loadComparison()
                guard case .unavailable = flow.paidResult else {
                    return XCTFail("The guide reused an expired comparison for \(step)")
                }
            }
        }
    }

    func testGuideKeepsTheWholeDemoAcrossPartialPersonalLookups() async throws {
        try await withFixture {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let host = HostViewModel(defaults: defaults)
            let draft = HostPageState(defaults: defaults)
            host.sections = host.sections.filter { [.urlParse, .dns].contains($0.sectionModel.service.hostTool) }
            let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
            let personal = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
            await host.query(url: example, useDemoFallback: true)
            var excluded = HostToolPreferences()
            try excluded.set("0", for: .dns, option: XCTUnwrap(HostTool.dns.options.first { $0.id == "enabled" }))
            for url in [example, personal] {
                draft.rememberExample(in: host)
                await host.query(url: url, toolOverrides: excluded)
                let rows = draft.results(in: host, demo: true)
                XCTAssertEqual(rows.count, 2)
                XCTAssertEqual(HostOnboardingStep.email.resultSection(in: rows)?.sectionModel.latestQueriedUrl, example)
            }
            draft.onboarding.step = .personalize
            draft.mode = .dismissed
            draft.prepareGuide(in: host)
            XCTAssertEqual(draft.onboarding.step, .explore)
            XCTAssertFalse(draft.hasExampleResults(in: host))
            draft.restartOnboarding(in: host)
            XCTAssertEqual(draft.onboarding.step, .welcome)
            await host.query(url: example, toolOverrides: excluded)
            draft.onboarding.step = .connections
            draft.prepareGuide(in: host)
            XCTAssertTrue(draft.hasExampleResults(in: host))
            XCTAssertEqual(draft.onboarding.step, .connections)
        }
    }

    func testBlockedLookupCannotMakePaidResultsEligibleForTheGuide() async throws {
        try await withFixture {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let host = HostViewModel(defaults: defaults)
            host.sections = host.sections.filter { $0.sectionModel.service.hostTool == .reputation }
            let result = try XCTUnwrap(host.sections.first?.sectionModel)
            var full = HostToolPreferences()
            try full.set("full", for: .reputation, option: XCTUnwrap(HostTool.reputation.options.first { $0.id == "mode" }))
            result.latestQueriedUrl = CachedLookupPolicy.inputURL("example.com")
            result.querySettings = full.configuration(for: .reputation)
            result.latestData = Data("full".utf8)
            result.content = [.row(title: "Mode", content: "full")]

            await host.query(url: CachedLookupPolicy.inputURL("example.net")) { outcome in
                guard case .blocked = outcome else { return XCTFail("The fixture has no credit balance") }
            }
            XCTAssertEqual(result.querySettings, full.configuration(for: .reputation))
            XCTAssertFalse(HostPageState(defaults: defaults).hasExampleResults(in: host))
            XCTAssertTrue(CacheTestProtocol.requests.isEmpty)
        }
    }

    func testOnboardingFailedCacheDoesNotFallBackToPaidLookup() async throws {
        let storage = UnavailableCacheTestLedger()
        try await withFixture(storage: storage) {
            CacheTestProtocol.mode = .expired
            do {
                _ = try await HostOnboardingFlow.queryExample(url: URL(string: "https://example.com/")!, topic: .dns, paid: true)
                XCTFail("An expired response must remain unavailable")
            } catch {}
            XCTAssertEqual(CacheTestProtocol.requests.count, 2, "Only the cache handshake and free request may run")
            XCTAssertEqual(storage.calls, 0)
        }
    }

    func testOnboardingRejectsPaidURLsBeforeDispatch() async throws {
        try await withFixture {
            do {
                _ = try await HostOnboardingFlow.queryExample(url: URL(string: "https://google.com/")!, topic: .dns, paid: true)
                XCTFail("Onboarding may only query the free example")
            } catch {}
            XCTAssertTrue(CacheTestProtocol.requests.isEmpty)
        }
    }

    func testInvalidURLsBlockAllToolsBeforeWalletOrProviderAccess() async throws {
        let ledger = UnavailableCacheTestLedger()
        try await withFixture(storage: ledger) {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = HostViewModel(defaults: defaults)
            model.sections = model.sections.filter {
                [.dns, .freeWhois, .sslCertificates].contains($0.sectionModel.service.hostTool)
            }
            XCTAssertEqual(model.sections.count, 3)
            let draft = HostPageState(defaults: defaults)
            for input in ["htps://example.com", "https://example.com%20/", "https://example.com:99999",
                          "https://192.168.1.999", "http://999.0.0.1:80/path", "https://https//example.com",
                          "https://HTTP//example.org", "https://192.168.1.%39%39%39",
                          "https://example.com:9999999999999999999999", "https://[fe80::1%25en0%20]/"] {
                draft.text = input
                XCTAssertNil(draft.lookupRequest(demo: false, preferences: .init()).url, input)

                // Direct callers must hit the same gate as the query bar.
                let address = try XCTUnwrap(URL(string: input))
                XCTAssertNil(CachedLookupPolicy.target(for: address), input)
                var result: HostViewModel.QueryOutcome?
                await model.query(url: address) { outcome, tools in
                    result = outcome
                    XCTAssertTrue(tools.isEmpty, input)
                }
                guard case let .blocked(error) = result else {
                    return XCTFail("Expected an invalid URL for \(input)")
                }
                XCTAssertEqual(HostLookupFailure(error), .invalidURL, input)
            }
            XCTAssertFalse(model.hasStartedLookup)
            XCTAssertFalse(model.isQuerying)
            XCTAssertFalse(StoreKitModel.shared.hasCheckedEntitlements)
            XCTAssertEqual(ledger.calls, 0)
            XCTAssertTrue(CacheTestProtocol.requests.isEmpty)
        }
    }

    func testNumericHostsAndMissingSchemeColons() {
        for input in ["192.168.1.999", "256.0.0.1", "10.0.256.1", "10.256.0.1", "192.168.1.999.",
                      "192.168.1", "192.168.1.1.2", "127.0.00.1", "https//example.com", "HTTP//example.org",
                      "  HtTpS//example.com/path?q=1  ", "https//example.org/../../path",
                      "https://http/foo/..//example.com"] {
            XCTAssertNil(CachedLookupPolicy.inputURL(input), input)
        }
        for input in ["0.0.0.0", "255.255.255.255", "https://192.0.2.1:8080/path", "192.0.2.1.example.org",
                      "http://localhost//status", "https://https/status", "example.org/https//example.com"] {
            XCTAssertNotNil(CachedLookupPolicy.inputURL(input), input)
        }
    }

    func testIPv6ScopeIsValidatedAfterDecoding() throws {
        for suffix in ["", "en0%20", "en%09", "en%0A", "en%00", "en%2F0", "en%5D", "en0%25en1"] {
            let input = "https://[fe80::1%25\(suffix)]/"
            XCTAssertNil(CachedLookupPolicy.inputURL(input), input)
            XCTAssertNil(CachedLookupPolicy.supportedHost(for: URL(string: input)), input)
        }
        for scope in ["en0", "12", "bridge-1.2", "%65n0"] {
            let input = "https://[fe80::1%25\(scope)]:8080/a%20b"
            let address = try XCTUnwrap(CachedLookupPolicy.inputURL(input), input)
            XCTAssertEqual(CachedLookupPolicy.supportedHost(for: address), address.host, input)
            XCTAssertEqual(address.port, 8080)
        }
        XCTAssertNotNil(CachedLookupPolicy.inputURL("http://[::ffff:192.0.2.1]/"))
    }

    func testExactAllowlistAndInputNormalization() {
        let invalid = ["https://", "https:///path", "/path", "not a domain", "htps://example.com",
                       "ftp://example.com", "https://%20/", "https://example.com%0A", "https://a%00.com",
                       "https://bad%2Fhost", "https://bad%40host", "https://bad%3Ahost", "https://bad..host",
                       "https://[bad:host]/", "https://example.com:", "https://example.com:0",
                       "https://example.com:65536", "https://[::1]:65536/"]
        for value in invalid {
            XCTAssertNil(CachedLookupPolicy.inputURL(value), value)
        }
        let valid = ["localhost", "127.0.0.1", "https://[::1]:8080/path", "http://example.net",
                     "HtTpS://example.net", "https://example.org:65535/a%20b", "http://localhost:1",
                     "https://bücher.de", "https://example.org.", "_dmarc.example.org",
                     "https://user:pass@example.org:443/?q=a%20b", "https://[2001:db8::1]/"]
        for value in valid {
            XCTAssertNotNil(CachedLookupPolicy.inputURL(value), value)
        }
        XCTAssertEqual(Set(CachedLookupPolicy.exampleInputs.compactMap {
            CachedLookupPolicy.target(for: CachedLookupPolicy.inputURL($0))?.absoluteString
        }), CachedLookupPolicy.targets, "Every onboarding example must use the free cache")
        XCTAssertEqual(CachedLookupPolicy.exampleInputs, ["example.com"])
        XCTAssertEqual(CachedLookupPolicy.targets, ["https://example.com/"])
        XCTAssertEqual(CachedLookupPolicy.lifetime, 7_776_000)
        for value in ["example.com", "https://example.com", "https://EXAMPLE.COM:443/"] {
            XCTAssertNotNil(CachedLookupPolicy.target(for: CachedLookupPolicy.inputURL(value)), value)
        }
        XCTAssertEqual(CachedLookupPolicy.target(for: CachedLookupPolicy.inputURL("  "))?.absoluteString, "https://example.com/")
        for value in ["google.com", "apple.com", "amazon.com", "zac.gorak.us", "https://zac.gorak.us/ios", "http://example.com", "https://www.example.com", "https://example.com/path", "https://example.com/?q=1", "https://example.com/#fragment", "https://user@example.com", "https://example.com:8443"] {
            XCTAssertNil(CachedLookupPolicy.target(for: CachedLookupPolicy.inputURL(value)), value)
        }
    }

    func testCachedTransportKeepsNormalRequestAndOptsInWithTTLHeader() throws {
        let endpoint = WhoisXml.Endpoint(host: "www.whoisxmlapi.com", path: "/whoisserver/WhoisService",
                                         queryItems: [URLQueryItem(name: "domainName", value: "example.com")],
                                         serviceName: "WHOIS", serviceId: "1", token: "personal-fixture", authenticationKey: "apiKey")
        let liveKey = endpoint.cacheKey
        let liveRequest = try XCTUnwrap(endpoint.request)
        XCTAssertNil(liveRequest.value(forHTTPHeaderField: "x-gateway-cache-ttl"))
        endpoint.serverCacheTarget = URL(string: "https://example.com/")
        let request = try XCTUnwrap(endpoint.request)
        XCTAssertEqual(request.url, liveRequest.url)
        XCTAssertEqual(request.url?.path, "/whoisserver/WhoisService")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-cache-ttl"), "7776000")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertNil(request.value(forHTTPHeaderField: "x-gateway-service-token"))
        XCTAssertNotEqual(endpoint.cacheKey, liveKey)
        XCTAssertFalse(endpoint.cacheKey.contains("personal-fixture"))
    }

    func testCachedPOSTPreservesTheProviderPathAndBody() throws {
        let endpoint = try XCTUnwrap(WhoisXMLHostService(.reverseWhois).endpoint(["domain": "example.com"]) as? GatewayDataFeedEndpoint)
        let original = try XCTUnwrap(endpoint.request)
        endpoint.serverCacheTarget = URL(string: "https://example.com/")
        let cached = try XCTUnwrap(endpoint.request)
        XCTAssertEqual(cached.url, original.url)
        XCTAssertEqual(cached.url?.path, "/api/v2")
        XCTAssertEqual(cached.httpMethod, "POST")
        XCTAssertEqual(cached.httpBody, original.httpBody)
        XCTAssertEqual(cached.value(forHTTPHeaderField: "x-gateway-cache-ttl"), "7776000")
    }

    func testAllDefaultToolsRunAtZeroBalanceWithoutICloudOrProviderBalanceRequests() async throws {
        let storage = UnavailableCacheTestLedger()
        try await withFixture(storage: storage) {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = HostViewModel(defaults: defaults)
            XCTAssertFalse(model.hasStartedLookup)
            XCTAssertTrue(model.disabledTools.isEmpty)
            XCTAssertEqual(model.sections.count, HostTool.allCases.count)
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
            let target = URL(string: "https://example.com/")!
            XCTAssertEqual(sections.count, CreditCatalog.serviceCharges.count)
            XCTAssertEqual(model.estimatedCreditCost(for: target), 0)
            XCTAssertGreaterThan(model.estimatedCreditCost(for: URL(string: "https://google.com")), 0)
            for section in sections { XCTAssertTrue(section.canQuery(url: target), section.service.name) }
            for _ in 0 ..< 2 {
                var completed = false
                await model.query(url: target) { outcome in
                    guard case let .completed(errors) = outcome else { return XCTFail("Cached queries must not require the wallet") }
                    XCTAssertTrue(errors.isEmpty, errors.map(\.localizedDescription).joined(separator: "\n"))
                    completed = true
                }
                XCTAssertTrue(completed)
                XCTAssertTrue(model.hasStartedLookup)
            }
            let lookups = CacheTestProtocol.requests.filter { $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") != nil }
            for section in sections {
                XCTAssertGreaterThanOrEqual(lookups.filter { $0.value(forHTTPHeaderField: "x-gateway-service-id") == section.service.creditServiceID }.count, 2,
                                            "Every new query must consult the server, including \(section.service.name)")
            }
            XCTAssertTrue(lookups.allSatisfy { $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") == "7776000" })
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
                endpoint.serverCacheTarget = URL(string: "https://example.com/")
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
                "domain": "example.com", "url": URL(string: "https://example.com/")!,
                "toolSettings": HostToolPreferences().configuration(for: .vpnProxy),
            ])
            let dns = try XCTUnwrap(CacheTestProtocol.requests.first { $0.value(forHTTPHeaderField: "x-gateway-service-id") == "26" })
            let items = URLComponents(url: dns.url!, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(items?.first { $0.name == "type" }?.value, "_all")
            XCTAssertTrue(CacheTestProtocol.requests.allSatisfy { $0.url?.path == "/_gateway/cache" || $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") == "7776000" })
            XCTAssertEqual(storage.calls, 0)
        }
    }

    func testCachedQueryCannotUseAnEndpointWithoutTheServerCacheContract() async throws {
        try await withFixture {
            let service = DirectCacheTestService(name: "direct", description: "", id: "1")
            do {
                let _: JSONAny = try await service.query(["domain": "example.com", "url": URL(string: "https://example.com/")!])
                XCTFail("A direct endpoint must not receive free lookup dispatch")
            } catch {}
            XCTAssertTrue(CacheTestProtocol.requests.isEmpty)
        }
    }

    func testRejectedFillCanRetryWithoutWalletAccessOrLiveFallback() async throws {
        let storage = UnavailableCacheTestLedger()
        try await withFixture(storage: storage) {
            let service = WhoisXMLService(name: "cache retry", description: "", id: "1")
            let input: [String: Any?] = ["domain": "example.com", "url": URL(string: "https://example.com/")!]
            CacheTestProtocol.mode = .failure
            do {
                let _: JSONAny = try await service.query(input)
                XCTFail("Expected an uncached fill failure")
            } catch {}
            CacheTestProtocol.mode = .cacheHit
            let _: JSONAny = try await service.query(input)
            XCTAssertEqual(storage.calls, 0)
            XCTAssertEqual(CacheTestProtocol.requests.filter { $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") != nil }.count, 2)
            XCTAssertTrue(CacheTestProtocol.requests.allSatisfy { $0.url?.path == "/_gateway/cache" || $0.value(forHTTPHeaderField: "x-gateway-cache-ttl") == "7776000" })
        }
    }

    func testUnconfirmedExpiredWrongTTLAndUnavailableResponsesNeverDeliverFreeData() async throws {
        try await withFixture {
            let service = WhoisXMLService(name: "cache test", description: "", id: "1")
            for mode in [CacheTestProtocol.Mode.unconfirmed, .expired, .wrongTTL, .failure] {
                CacheTestProtocol.mode = mode
                do {
                    let _: JSONAny = try await service.query(["domain": "example.com", "url": URL(string: "https://example.com/")!])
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
        let tregSession = Treg.session
        let tregKey = Treg.current.userKey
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
        Treg.session = session
        Treg.current.userKey = nil
        WhoisXml.current.userKey = nil
        GoogleWebRisk.current.userKey = nil
        CacheTestProtocol.reset()
        defer {
            session.invalidateAndCancel()
            WhoisXml.session = whoisSession
            GoogleWebRisk.session = googleSession
            Treg.session = tregSession
            Treg.current.userKey = tregKey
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
    var beforeReturning: (() -> Void)?
    var error: Error?

    override func query(url: URL? = nil) async throws -> Data {
        queryCount += 1
        latestQueriedUrl = url
        latestQueryDate = .now
        let data = Data("{}".utf8)
        latestData = data
        if let host = url?.host { content = [.row(title: "Host", content: host)] }
        beforeReturning?()
        if let error { throw error }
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
    enum Mode { case cacheHit, emptyDNS, unsupported, legacy, unconfirmed, expired, wrongTTL, failure }
    private static let lock = NSLock()
    private static var recorded = [URLRequest]()
    static var mode = Mode.cacheHit
    static var responseOverrides = [String: Data]()
    static var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return recorded }
    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        recorded = []
        mode = .cacheHit
        responseOverrides = [:]
    }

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
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-gateway-cache-ttl"), "7776000")
            headers["x-gateway-cache-status"] = Self.mode == .unconfirmed ? nil : "HIT"
            let expiration = Int(Date.now.timeIntervalSince1970) + (Self.mode == .expired ? -1 : 600)
            headers["x-gateway-cache-expires-at"] = String(expiration)
            headers["x-gateway-cache-fetched-at"] = String(expiration - (Self.mode == .wrongTTL ? 604_800 : 7_776_000))
            let audit = #"{"createdDate":"2026-01-01","updatedDate":"2026-01-01"}"#
            if let override = Self.responseOverrides[tool] {
                data = override
            } else if tool == "1" {
                data = Data("{\"WhoisRecord\":{\"audit\":\(audit),\"registryData\":{\"audit\":\(audit),\"domainName\":\"example.com\",\"parseCode\":0,\"rawText\":\"\",\"whoisServer\":\"\"}}}".utf8)
            } else if tool == "26" {
                let addresses = Self.mode == .emptyDNS ? [] : ["192.0.2.2", "192.0.2.1"]
                let records = addresses.map {
                    ["type": 1, "dnsType": "A", "name": "example.com", "ttl": 300,
                     "rRsetType": 1, "rawText": $0, "address": $0] as [String: Any]
                }
                let recordsJSON = String(data: try! JSONSerialization.data(withJSONObject: records), encoding: .utf8)!
                data = Data("{\"DNSData\":{\"domainName\":\"example.com\",\"types\":[1],\"dnsTypes\":\"_all\",\"audit\":\(audit),\"dnsRecords\":\(recordsJSON)}}".utf8)
            } else if let api = TregHostAPI.allCases.first(where: { $0.serviceID == tool }) {
                data = Data(api.demoJSON.utf8)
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
