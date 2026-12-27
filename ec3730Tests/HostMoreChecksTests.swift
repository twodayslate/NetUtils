import XCTest
@testable import ec3730

@MainActor
final class HostMoreChecksTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let suite = UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    func testPromptsOnFirstFourthAndSeventhLookupAcrossRelaunches() throws {
        let defaults = try makeDefaults()
        var presented = [Int]()
        for number in 1 ... 8 {
            let prompts = HostPageState(defaults: defaults).checkPrompts
            if prompts.recordEligibleLookup() {
                prompts.didPresent()
                presented.append(number)
            }
        }
        XCTAssertEqual(presented, [1, 4, 7])
        let prompts = HostCheckPrompts(defaults: defaults)
        prompts.didPresent() // Manually reopened.
        XCTAssertFalse(prompts.recordEligibleLookup())
        XCTAssertFalse(prompts.recordEligibleLookup())
        XCTAssertTrue(prompts.recordEligibleLookup())
        XCTAssertTrue(prompts.recordEligibleLookup(), "An interrupted presentation should stay due")
    }

    func testOnlyVisibleBasicResultsForTheCurrentHostQualify() async throws {
        let model = try HostViewModel(defaults: makeDefaults())
        let address = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
        let parser = UrlParsedModel()
        let resolver = LocalDnsModel()
        model.sections = [parser, resolver].map { HostViewSection(model: model, sectionModel: $0) }
        func lookup(_ tools: [HostSectionModel]) -> HostBasicLookup? {
            HostBasicLookup(url: address, tools: tools,
                            visible: model.visibleSections, preferences: .init())
        }
        try await parser.query(url: address)
        XCTAssertNil(lookup([parser]))
        resolver.latestQueriedUrl = address
        _ = try resolver.configure(addresses: [])
        XCTAssertNil(lookup([parser, resolver]))
        _ = try resolver.configure(addresses: ["192.0.2.1"])
        model.hiddenTools = [resolver.service.name]
        XCTAssertNil(lookup([parser, resolver]))
        model.hiddenTools = []
        XCTAssertNotNil(lookup([resolver]))
        XCTAssertNil(lookup([resolver, WhoisXmlDnsSectionModel()]))
        let demo = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        resolver.latestQueriedUrl = demo
        XCTAssertNil(lookup([resolver]))
        XCTAssertNil(HostBasicLookup(url: demo, tools: [resolver],
                                     visible: model.visibleSections, preferences: .init()))
        resolver.recordFailure(URLError(.notConnectedToInternet), for: address)
        XCTAssertNil(lookup([resolver]))
    }

    func testLocalTargetsDoNotOfferHostedChecks() throws {
        let model = try HostViewModel(defaults: makeDefaults())
        let resolver = LocalDnsModel()
        model.sections = [HostViewSection(model: model, sectionModel: resolver)]
        for host in ["localhost", "demo.LOCALHOST.", "printer", "server.local", "router.home.arpa",
                     "127.0.0.2", "[::1]", "[::ffff:127.0.0.1]", "192.168.2.5", "10.1.0.1",
                     "172.31.1.1", "169.254.0.1", "[fe80::1]", "[fd00::2]"] {
            let url = try XCTUnwrap(CachedLookupPolicy.inputURL(host), host)
            resolver.latestQueriedUrl = url
            _ = try resolver.configure(addresses: ["127.0.0.1"])
            XCTAssertNil(HostBasicLookup(url: url, tools: [resolver], visible: model.visibleSections,
                                         preferences: .init()), host)
        }
        for host in ["localhost.example.net", "172.32.0.1", "[2001:db8::1]"] {
            XCTAssertFalse(HostBasicLookup.isLocalTarget(try XCTUnwrap(CachedLookupPolicy.inputURL(host))), host)
        }
    }

    func testDelayedOfferRechecksTheOriginalResultsAfterFiltering() async throws {
        let model = try HostViewModel(defaults: makeDefaults())
        let address = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
        let resolver = HostToolLookupSpy()
        let parser = UrlParsedModel()
        model.sections = [resolver, parser].map { HostViewSection(model: model, sectionModel: $0) }
        await model.query(url: address)
        let lookup = try XCTUnwrap(model.basicLookup)
        XCTAssertTrue(lookup.hasVisibleResult(in: model.visibleSections))

        model.hiddenTools = [resolver.service.name]
        XCTAssertFalse(lookup.hasVisibleResult(in: model.visibleSections), "Only the URL parser remains")
        model.hiddenTools = []
        XCTAssertTrue(lookup.hasVisibleResult(in: model.visibleSections))

        let replacement = LocalDnsModel()
        replacement.latestQueriedUrl = address
        _ = try replacement.configure(addresses: ["192.0.2.1"])
        model.sections = [HostViewSection(model: model, sectionModel: replacement)]
        XCTAssertFalse(lookup.hasVisibleResult(in: model.visibleSections))
    }

    func testGoalSelectsOneApplicableCheckWithoutOverwritingPreferences() throws {
        let defaults = try makeDefaults()
        let model = HostViewModel(defaults: defaults)
        let resolver = LocalDnsModel()
        model.sections = [HostViewSection(model: model, sectionModel: resolver)]
        _ = try resolver.configure(addresses: ["192.0.2.1"])
        let options = HostToolPreferences(
            rawValue: #"{"dns":{"enabled":"0","type":"A"},"sslCertificates":{"enabled":"0","withChain":"0"}}"#
        )
        defaults.set(options.rawValue, forKey: HostToolPreferences.defaultsKey)
        func lookup(_ host: String) throws -> HostBasicLookup {
            let address = try XCTUnwrap(CachedLookupPolicy.inputURL(host))
            resolver.latestQueriedUrl = address
            return try XCTUnwrap(HostBasicLookup(url: address, tools: [resolver],
                                                 visible: model.visibleSections, preferences: options))
        }
        let basic = try lookup("example.net")
        let certificate = try XCTUnwrap(basic.recommendation(for: .troubleshoot))
        XCTAssertEqual(certificate.configuration.tool, .sslCertificates)
        XCTAssertTrue(certificate.configuration.isEnabled)
        XCTAssertEqual(certificate.configuration.values["withChain"], "0")
        let email = try XCTUnwrap(basic.recommendation(for: .investigate))
        XCTAssertEqual(email.configuration.tool, .dns)
        XCTAssertTrue(email.configuration.isEnabled)
        XCTAssertEqual(email.configuration.values["type"], "MX,TXT")
        XCTAssertEqual(basic.recommendation(for: .research)?.configuration.tool, .ipNetblocks)
        XCTAssertNil(basic.recommendation(for: .learn))
        XCTAssertNil(basic.recommendation(for: nil))
        XCTAssertEqual(try lookup("192.0.2.1").remaining.map(\.configuration.tool), [.ipNetblocks])
        XCTAssertEqual(try lookup("[2001:db8::1]").remaining.map(\.configuration.tool), [.ipNetblocks])
        XCTAssertEqual(model.savedToolPreferences, options)
    }

    func testPackCoversSelectedRequestIncludingExistingBalance() {
        XCTAssertEqual(CreditCatalog.packCovering(cost: 40, balance: 0)?.credits, 500)
        XCTAssertEqual(CreditCatalog.packCovering(cost: 4160, balance: 0)?.credits, 10000)
        XCTAssertEqual(CreditCatalog.packCovering(cost: 4160, balance: 3660)?.credits, 500)
        XCTAssertEqual(CreditCatalog.packCovering(cost: 40, balance: -500)?.credits, 10000)
        XCTAssertNil(CreditCatalog.packCovering(cost: 40, balance: 40))
        XCTAssertNil(CreditCatalog.packCovering(cost: 0, balance: -1))
        XCTAssertNil(CreditCatalog.packCovering(cost: 10, balance: .min))
    }
}
