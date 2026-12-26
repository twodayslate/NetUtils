import SwiftUI
import UIKit
import XCTest
@testable import ec3730

final class HostResultRowsTests: XCTestCase {
    @MainActor
    func testEmptyResponsesStayInHistoryWithoutCountingAsFailuresOrGuideData() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        let local = LocalDnsModel()
        let discovery = WhoisXMLLookupSectionModel(api: .discovery)
        XCTAssertFalse(local.hasNoRecords)
        _ = try local.configure(addresses: [])
        _ = try discovery.configure(with: Data(#"{"domainsList":[]}"#.utf8))
        let group = try XCTUnwrap(HostDataGroup(context: context, url: example, sections: [local, discovery]))
        try context.save()
        XCTAssertEqual(group.resultCounts?.successes, 2)
        XCTAssertEqual(group.resultCounts?.failed, 0)
        for result in group.results {
            let card = try XCTUnwrap(HostSectionModel.configure(with: result, group: group))
            XCTAssertTrue(card.hasNoRecords)
            XCTAssertTrue(card.isExampleAttempt)
            XCTAssertFalse(card.isExampleResult)
            XCTAssertNil(card.failureMessage)
            XCTAssertEqual(card.latestData, result.data)
        }
        local.recordFailure(URLError(.timedOut), for: example)
        XCTAssertFalse(local.hasNoRecords)
    }

    @MainActor
    func testPreloadedExampleCanAdvanceWithoutRepeatingTheDemo() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults)
        let draft = HostPageState(defaults: defaults)
        XCTAssertFalse(draft.hasExampleResults(in: host))
        let parser = try XCTUnwrap(host.sections.compactMap { $0.sectionModel as? UrlParsedModel }.first)
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        _ = try parser.configure(url: example)
        parser.latestQueriedUrl = example
        XCTAssertTrue(draft.hasExampleResults(in: host))
        parser.latestQueriedUrl = CachedLookupPolicy.inputURL("example.net")
        XCTAssertFalse(draft.hasExampleResults(in: host))
    }

    @MainActor
    func testReopeningGuideReusesEligibleLiveResultsAfterAnEarlierDemo() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults, demoCatalog: { [UrlParsedModel()] })
        host.sections = host.sections.filter { $0.sectionModel.service.hostTool == .urlParse }
        let draft = HostPageState(defaults: defaults)
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        await host.query(url: example, useDemoFallback: true)
        draft.mode = .dismissed
        await host.query(url: CachedLookupPolicy.inputURL("example.com/other"))
        XCTAssertFalse(draft.hasExampleResults(in: host))
        await host.query(url: example)
        draft.mode = .browsing
        XCTAssertTrue(draft.hasExampleResults(in: host))
        let live = try XCTUnwrap(host.visibleSections.first?.sectionModel)
        XCTAssertTrue(draft.results(in: host, demo: true).first?.sectionModel === live)

        draft.rememberExample(in: host)
        await host.query(url: CachedLookupPolicy.inputURL("example.net"))
        XCTAssertEqual(draft.results(in: host, demo: true).first?.sectionModel.latestQueriedUrl, example)
        XCTAssertEqual(live.latestQueriedUrl?.host, "example.net")
    }

    @MainActor
    func testSavedExampleKeepsItsOwnActionsAndCollapsedGroups() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults)
        host.sections = host.sections.filter { $0.sectionModel.service.hostTool == .urlParse }
        let draft = HostPageState(defaults: defaults)
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("https://example.com/"))
        let personal = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net/personal"))
        await host.query(url: example)
        let parser = try XCTUnwrap(host.sections.first)
        let group = HostResultRowID(section: parser.id, path: [3])
        parser.sectionModel.collapsedGroups.insert(group)
        let original = parser.sectionModel.dataToCopy
        draft.rememberExample(in: host)
        await host.query(url: personal)

        let saved = try XCTUnwrap(draft.results(in: host, demo: true).first)
        let live = try XCTUnwrap(draft.results(in: host, demo: false).first)
        XCTAssertEqual(saved.id, live.id)
        XCTAssertNotEqual(saved.resultID, live.resultID)
        XCTAssertEqual(saved.sectionModel.dataToCopy, original)
        XCTAssertNotEqual(live.sectionModel.dataToCopy, original)
        XCTAssertEqual(saved.sectionModel.collapsedGroups, [group])
        XCTAssertTrue(live.sectionModel.collapsedGroups.isEmpty)
        saved.sectionModel.collapsedGroups.remove(group)
        live.sectionModel.collapsedGroups.insert(group)
        XCTAssertTrue(saved.sectionModel.collapsedGroups.isEmpty)
        await host.query(url: personal)
        XCTAssertTrue(live.sectionModel.collapsedGroups.isEmpty)
    }

    @MainActor
    func testBackRestoresTemporaryParserWithoutEnablingPersonalTools() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let names = HostSectionModel.availableModels().map(\.service.name)
        defaults.set(names, forKey: HostViewModel.disabledToolsKey)
        let host = HostViewModel(defaults: defaults, demoCatalog: { [UrlParsedModel()] })
        let draft = HostPageState(defaults: defaults)
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        await host.query(url: example, useDemoFallback: true)
        let fallback = try XCTUnwrap(host.visibleReplaySections.first?.sectionModel)
        draft.rememberExample(in: host)
        await host.query(url: CachedLookupPolicy.inputURL("example.net"))
        XCTAssertTrue(host.resultSections.isEmpty)
        XCTAssertTrue(draft.results(in: host, demo: false).isEmpty)
        XCTAssertTrue(draft.hasExampleResults(in: host))
        let restored = draft.results(in: host, demo: true)
        XCTAssertEqual(restored.count, 1)
        XCTAssertTrue(restored.first?.sectionModel === fallback)
        let parser = try XCTUnwrap(restored.first)
        XCTAssertTrue(parser.isReplay)
        host.setToolVisibility(parser.sectionModel.service.name, isVisible: false, inReplay: parser.isReplay)
        XCTAssertTrue(draft.results(in: host, demo: true).isEmpty)
        XCTAssertTrue(host.hiddenTools.isEmpty)
        XCTAssertTrue(draft.usesReplay(in: host))
        host.setToolVisibility(parser.sectionModel.service.name, isVisible: true, inReplay: true)
        XCTAssertTrue(draft.hasExampleResults(in: host))
        XCTAssertEqual(host.disabledTools, names)
        draft.mode = .dismissed
        XCTAssertFalse(draft.hasExampleResults(in: host))
    }

    @MainActor
    func testClosingReplayRestoresPersonalControlsOverLatestResults() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults, demoCatalog: { [UrlParsedModel()] })
        host.sections = host.sections.filter { $0.sectionModel.service.hostTool == .urlParse }
        let draft = HostPageState(defaults: defaults)
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        await host.query(url: example, useDemoFallback: true)
        await host.query(url: example, useDemoFallback: true)
        let replay = try XCTUnwrap(host.visibleReplaySections.first)
        host.setToolVisibility(replay.sectionModel.service.name, isVisible: false, inReplay: true)
        XCTAssertTrue(draft.results(in: host, demo: true).isEmpty)
        draft.mode = .dismissed
        let parser = try XCTUnwrap(draft.results(in: host, demo: false).first)
        XCTAssertTrue(parser.sectionModel === replay.sectionModel)
        XCTAssertFalse(parser.isReplay)
        host.setToolVisibility(parser.sectionModel.service.name, isVisible: false, inReplay: parser.isReplay)
        XCTAssertEqual(defaults.stringArray(forKey: HostViewModel.hiddenToolsKey), [parser.sectionModel.service.name])
        await host.query(url: CachedLookupPolicy.inputURL("example.net"))
        XCTAssertTrue(draft.results(in: host, demo: false).isEmpty)
        XCTAssertFalse(draft.hasExampleResults(in: host))
    }

    @MainActor
    func testRepeatingDemoPreservesPersonalResultsIncludingAfterDismissal() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults, demoCatalog: { [UrlParsedModel()] })
        host.sections = host.sections.filter { $0.sectionModel.service.hostTool == .urlParse }
        let draft = HostPageState(defaults: defaults)
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        let personal = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
        await host.query(url: example, useDemoFallback: true)
        draft.rememberExample(in: host)
        await host.query(url: personal)
        let original = try XCTUnwrap(host.resultSections.first?.sectionModel)
        for _ in 0 ..< 2 {
            await host.query(url: example, useDemoFallback: true)
            XCTAssertEqual(host.resultSections.first?.sectionModel.latestQueriedUrl, example, "History uses the actual request")
            XCTAssertEqual(draft.results(in: host, demo: true).first?.sectionModel.latestQueriedUrl, example)
            XCTAssertTrue(draft.results(in: host, demo: false).first?.sectionModel === original)
            XCTAssertEqual(original.latestQueriedUrl, personal)
        }
        draft.mode = .dismissed
        XCTAssertEqual(draft.results(in: host, demo: false).first?.sectionModel.latestQueriedUrl, personal)
        let replacement = try XCTUnwrap(CachedLookupPolicy.inputURL("example.org"))
        await host.query(url: replacement)
        XCTAssertEqual(host.resultSections.first?.sectionModel.latestQueriedUrl, replacement)
        XCTAssertEqual(draft.results(in: host, demo: false).first?.sectionModel.latestQueriedUrl, replacement)
    }

    @MainActor
    func testGuideChecksFreeCacheEligibilityForEachTool() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults)
        let draft = HostPageState(defaults: defaults)
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        let reputation = try XCTUnwrap(host.sections.first { $0.sectionModel.service.hostTool == .reputation })
        host.sections = host.sections.filter { $0.sectionModel.service.hostTool == .urlParse }
        await host.query(url: example)
        // Seed a hosted result alongside the real local parser without spending credits.
        let tool = reputation.sectionModel
        tool.latestQueriedUrl = example
        tool.querySettings = HostToolPreferences().configuration(for: .reputation)
        tool.latestData = Data("fast".utf8)
        tool.content = [.row(title: "Mode", content: "fast")]
        host.sections.append(reputation)
        draft.rememberExample(in: host)

        var full = HostToolPreferences()
        try full.set("full", for: .reputation, option: XCTUnwrap(HostTool.reputation.options.first { $0.id == "mode" }))
        tool.querySettings = full.configuration(for: .reputation)
        tool.latestData = Data("full".utf8)
        tool.content = [.row(title: "Mode", content: "full")]
        let restored = try XCTUnwrap(draft.results(in: host, demo: true).first { $0.id == reputation.id })
        XCTAssertEqual(restored.sectionModel.latestData, Data("fast".utf8))
        XCTAssertEqual(draft.results(in: host, demo: false).last?.sectionModel.latestData, Data("full".utf8))
        let fresh = HostPageState(defaults: defaults)
        XCTAssertEqual(fresh.results(in: host, demo: true).map(\.sectionModel.service.hostTool), [.urlParse])
    }

    @MainActor
    func testGuideRestoresOnlyTheFreeExampleWithoutReplacingPersonalResults() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults)
        host.sections = host.sections.filter { $0.sectionModel.service.hostTool == .urlParse }
        let draft = HostPageState(defaults: defaults)
        for input in ["http://example.com", "example.com/other", "example.com?q=1", "example.net"] {
            await host.query(url: CachedLookupPolicy.inputURL(input))
            draft.rememberExample(in: host)
            XCTAssertTrue(draft.results(in: host, demo: true).isEmpty, input)
        }

        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        await host.query(url: example)
        draft.rememberExample(in: host)
        let personal = try XCTUnwrap(CachedLookupPolicy.inputURL("example.net"))
        await host.query(url: personal)
        let restored = try XCTUnwrap(draft.results(in: host, demo: true).first?.sectionModel)
        XCTAssertEqual(restored.latestQueriedUrl, example)
        XCTAssertEqual(try JSONDecoder().decode(URL.self, from: XCTUnwrap(restored.latestData)), example)
        XCTAssertEqual(draft.results(in: host, demo: false).first?.sectionModel.latestQueriedUrl, personal)
        host.setToolVisibility(HostTool.urlParse.serviceName, isVisible: false, inReplay: true)
        XCTAssertTrue(draft.results(in: host, demo: true).isEmpty)
        XCTAssertTrue(host.hiddenTools.isEmpty)
        host.setToolVisibility(HostTool.urlParse.serviceName, isVisible: true, inReplay: true)
        XCTAssertEqual(draft.results(in: host, demo: true).count, 1)
        draft.mode = .dismissed
        XCTAssertTrue(draft.results(in: host, demo: true).isEmpty)
    }

    @MainActor
    func testGuideMatchesPopulatedVisibleSectionsWithoutEnablingTools() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults)
        let basic = try XCTUnwrap(host.sections.first { $0.sectionModel.service.hostTool == .localDNS })
        let detailed = try XCTUnwrap(host.sections.first { $0.sectionModel.service.hostTool == .ipNetblocks })
        let step = HostOnboardingStep.infrastructure
        XCTAssertNil(step.resultSection(in: host.visibleResultSections))
        basic.sectionModel.content = [.row(title: "Address", content: "192.0.2.1")]
        XCTAssertEqual(step.resultSection(in: host.visibleResultSections), basic)
        detailed.sectionModel.content = [.row(title: "Network", content: "192.0.2.0/24")]
        XCTAssertEqual(step.resultSection(in: host.visibleResultSections), detailed)
        host.setToolVisibility(HostTool.ipNetblocks.serviceName, isVisible: false)
        XCTAssertEqual(step.resultSection(in: host.visibleResultSections), basic)
        XCTAssertNil(HostOnboardingStep.certificates.resultSection(in: host.visibleResultSections))
        XCTAssertNil(HostOnboardingStep.personalize.resultSection(in: host.visibleResultSections))
        XCTAssertEqual(host.hiddenTools, [HostTool.ipNetblocks.serviceName])
    }

    @MainActor
    func testGuideClearanceFollowsTheCardEvenWithoutAMatchingSection() throws {
        var configuration = HostResultsList(sections: [], preamble: nil, header: { _ in AnyView(EmptyView()) },
                                            lookupURL: nil, toolOverrides: .init(), demoSheet: DemoSheet(),
                                            bottomOverlayHeight: 0, bottomEdgeInteraction: UIScrollEdgeElementContainerInteraction(),
                                            guideStep: .personalize, guidePin: .top, guideHeight: 120)
        let controller = HostResultsController()
        controller.update(configuration, selectedScreen: .constant(.host))
        let table = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UITableView }.first)
        XCTAssertGreaterThanOrEqual(table.contentInset.top, configuration.guideHeight)
        XCTAssertEqual(table.contentInset.bottom, 0)
        configuration.guidePin = .bottom
        configuration.guideStep = .email
        controller.update(configuration, selectedScreen: .constant(.host))
        XCTAssertGreaterThanOrEqual(table.contentInset.bottom, configuration.guideHeight)
        XCTAssertLessThan(table.contentInset.top, configuration.guideHeight)
        configuration.guideHeight = 0
        controller.update(configuration, selectedScreen: .constant(.host))
        XCTAssertEqual(table.contentInset, .zero)
    }

    @MainActor
    func testExpandingOnboardingRemovesResultsAndRestoresTheSameTable() throws {
        var configuration = HostResultsList(sections: [], preamble: nil, header: { _ in AnyView(EmptyView()) },
                                            lookupURL: nil, toolOverrides: .init(), demoSheet: DemoSheet(),
                                            bottomOverlayHeight: 0, bottomEdgeInteraction: UIScrollEdgeElementContainerInteraction())
        let controller = HostResultsController()
        controller.update(configuration, selectedScreen: .constant(.host))
        let table = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UITableView }.first)
        configuration.isCoveredByOnboarding = true
        controller.update(configuration, selectedScreen: .constant(.host))
        XCTAssertNil(table.superview)
        configuration.isCoveredByOnboarding = false
        controller.update(configuration, selectedScreen: .constant(.host))
        XCTAssertTrue(table.superview === controller.view)
    }

    @MainActor
    func testPendingResultSurvivesReordering() async throws {
        try await assertPendingResultSurvivesSectionChange { $0.reverse() }
    }

    @MainActor
    func testPendingResultSurvivesHidingAnotherTool() async throws {
        try await assertPendingResultSurvivesSectionChange { $0.removeLast() }
    }

    func testDuplicateRecordsKeepDistinctIdentitiesAcrossContentUpdates() {
        let records = Array(repeating: CopyCellType.row(title: "Record", content: "example.com"), count: 500)
        let original = HostResultRow.flattened([.multiple(title: "Domains", contents: records)], section: "discovery", collapsed: [])
        XCTAssertEqual(original.count, 501)
        XCTAssertEqual(Set(original.map(\.id)).count, 501)

        var changed = records
        changed[250] = .row(title: "Record", content: "updated.example.com")
        let updated = HostResultRow.flattened([.multiple(title: "Domains", contents: changed)], section: "discovery", collapsed: [])
        XCTAssertEqual(original.map(\.id), updated.map(\.id), "Updating a value must reconfigure its cell without replacing its identity")
        let anotherCard = HostResultRow.flattened([.multiple(title: "Domains", contents: records)], section: "reverse-whois", collapsed: [])
        XCTAssertTrue(Set(original.map(\.id)).isDisjoint(with: anotherCard.map(\.id)))
    }

    func testCollapsingParentPreservesNestedExpansionAndSiblingIdentities() {
        let contents: [CopyCellType] = [
            .multiple(title: "Outer", contents: [
                .row(title: "First", content: "a"),
                .multiple(title: "Inner", contents: [.row(title: "Nested", content: "b")]),
            ]),
            .row(title: "Sibling", content: "c"),
        ]
        let outer = HostResultRowID(section: "card", path: [0])
        let inner = HostResultRowID(section: "card", path: [0, 1])
        let expanded = HostResultRow.flattened(contents, section: "card", collapsed: [])
        XCTAssertEqual(expanded.map(\.depth), [0, 1, 1, 2, 0])
        let nestedCollapsed = HostResultRow.flattened(contents, section: "card", collapsed: [inner])
        XCTAssertEqual(nestedCollapsed.map(\.id.path), [[0], [0, 0], [0, 1], [1]])
        let parentCollapsed = HostResultRow.flattened(contents, section: "card", collapsed: [outer, inner])
        XCTAssertEqual(parentCollapsed.map(\.id.path), [[0], [1]])
        XCTAssertEqual(parentCollapsed.last?.id, expanded.last?.id)
        let reopened = HostResultRow.flattened(contents, section: "card", collapsed: [inner])
        XCTAssertEqual(reopened.map(\.id), nestedCollapsed.map(\.id))
    }

    @MainActor
    private func assertPendingResultSurvivesSectionChange(_ change: (inout [HostViewSection]) -> Void,
                                                          file: StaticString = #filePath, line: UInt = #line) async throws {
        let host = try HostViewModel(defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
        let first = LocalDnsModel()
        first.content = [.row(title: "Address", content: "192.0.2.1")]
        let second = UrlParsedModel()
        second.content = [.row(title: "Host", content: "example.com")]
        let sections = [first, second].map { HostViewSection(model: host, sectionModel: $0) }
        let keys = [first, second].map { HostViewSection.expansionKey($0) }
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) }
        }
        for key in keys { UserDefaults.standard.set(true, forKey: key) }
        var configuration = HostResultsList(sections: sections, preamble: nil, header: { _ in AnyView(EmptyView()) },
                                            lookupURL: nil, toolOverrides: .init(), demoSheet: DemoSheet(),
                                            bottomOverlayHeight: 0, bottomEdgeInteraction: UIScrollEdgeElementContainerInteraction())
        let controller = HostResultsController()
        controller.update(configuration, selectedScreen: .constant(.host))
        let table = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UITableView }.first)
        await waitForPendingUpdates()
        XCTAssertEqual(table.numberOfRows(inSection: 0), 2, file: file, line: line)

        // Change the sections before ReceiveOn delivers the result notification.
        first.content = [.row(title: "Address", content: "192.0.2.2"), .row(title: "Address", content: "192.0.2.3")]
        change(&configuration.sections)
        controller.update(configuration, selectedScreen: .constant(.host))
        await waitForPendingUpdates()
        let index = try XCTUnwrap(configuration.sections.firstIndex { $0.sectionModel === first })
        XCTAssertEqual(table.numberOfRows(inSection: index), 3,
                       "Both new addresses must appear below the header", file: file, line: line)
    }

    @MainActor
    private func waitForPendingUpdates() async {
        let updated = expectation(description: "Queued result notifications and table refresh complete")
        // Content delivery schedules a second main-queue block to refresh the table.
        DispatchQueue.main.async {
            DispatchQueue.main.async { updated.fulfill() }
        }
        await fulfillment(of: [updated], timeout: 2)
    }
}

extension HostResultRowsTests {
    @MainActor
    func testGuideHighlightsEmptyResponsesAfterPopulatedResultsAndBeforePendingTools() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = HostViewModel(defaults: defaults)
        let cases: [(HostOnboardingStep, (detailed: HostTool, basic: HostTool))] = [
            (.email, (.dns, .localDNS)), (.certificates, (.sslCertificates, .familyDNS)),
            (.infrastructure, (.ipNetblocks, .localDNS)), (.connections, (.discovery, .freeWhois)),
        ]
        for (step, tools) in cases {
            let detailed = try XCTUnwrap(host.sections.first {
                $0.sectionModel.service.hostTool == tools.detailed
            })
            let basic = try XCTUnwrap(host.sections.first { $0.sectionModel.service.hostTool == tools.basic })
            detailed.sectionModel.reset()
            basic.sectionModel.reset()
            XCTAssertNil(step.resultSection(in: [detailed, basic]))
            detailed.sectionModel.latestData = Data("[]".utf8)
            XCTAssertEqual(step.resultSection(in: [detailed, basic]), detailed)
            basic.sectionModel.content = [.row(title: "Result", content: "Available")]
            XCTAssertEqual(step.resultSection(in: [detailed, basic]), basic)
            detailed.sectionModel.recordFailure(URLError(.timedOut), for: nil)
            XCTAssertEqual(step.resultSection(in: [detailed, basic]), basic)
            basic.sectionModel.reset()
            basic.sectionModel.latestData = Data("[]".utf8)
            XCTAssertEqual(step.resultSection(in: [detailed, basic]), detailed)
            XCTAssertEqual(step.resultSection(in: [basic]), basic, "Hidden tools cannot be highlighted")
            detailed.sectionModel.reset()
            XCTAssertEqual(step.resultSection(in: [detailed, basic]), basic)
        }
    }
}
