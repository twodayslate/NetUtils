import XCTest
@testable import ec3730

@MainActor
final class HostToolSettingsTests: XCTestCase {
    func testOnboardingGoalPersistsLocallyAndReplayKeepsTheAnswer() throws {
        let suite = "HostOnboardingGoal.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved = preferences(.reputation, ["mode": "full"])
        defaults.set(saved.rawValue, forKey: HostToolPreferences.defaultsKey)
        let draft = HostPageState(defaults: defaults)
        XCTAssertEqual(draft.onboarding.step, .welcome)
        XCTAssertNil(draft.onboarding.goal)
        draft.onboarding.goal = .research
        draft.onboarding.advance()
        XCTAssertEqual(draft.onboarding.step, .explore)
        XCTAssertEqual(HostPageState(defaults: defaults).onboarding.goal, .research)
        XCTAssertEqual(defaults.string(forKey: HostToolPreferences.defaultsKey), saved.rawValue)
        XCTAssertEqual(draft.text, "")

        draft.restartOnboarding(in: HostViewModel(defaults: defaults))
        XCTAssertEqual(draft.onboarding.step, .welcome)
        XCTAssertEqual(draft.onboarding.goal, .research)
        draft.onboarding.goal = nil
        XCTAssertNil(HostPageState(defaults: defaults).onboarding.goal)
        defaults.set("unknown-future-goal", forKey: HostOnboardingPreferences.goalKey)
        XCTAssertNil(HostPageState(defaults: defaults).onboarding.goal)
    }

    func testEachOnboardingGoalKeepsEveryInvestigationAndConsistentProgress() throws {
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        let routes: [(HostOnboardingGoal?, [HostOnboardingStep])] = [
            (.troubleshoot, [.certificates, .infrastructure, .email, .connections]),
            (.investigate, [.email, .certificates, .infrastructure, .connections]),
            (.research, [.infrastructure, .connections, .certificates, .email]),
            (.learn, [.email, .certificates, .infrastructure, .connections]),
            (nil, [.email, .certificates, .infrastructure, .connections]),
        ]
        for (goal, route) in routes {
            let flow = HostOnboardingFlow()
            flow.goal = goal
            XCTAssertEqual(flow.stepNumber, 1)
            flow.advance()
            XCTAssertEqual(flow.stepNumber, 2)
            flow.advance()
            XCTAssertEqual(flow.step, .explore, "Continue must not run or bypass the manual demo")
            flow.completeDemoLookup(url: example, hasResults: true, from: flow.navigationID)
            for (index, investigation) in route.enumerated() {
                XCTAssertEqual(flow.step, investigation)
                XCTAssertEqual(flow.stepNumber, index + 3)
                XCTAssertEqual(flow.nextStep == .personalize, index == 3)
                flow.previewsPaidData = true
                flow.advance()
                XCTAssertFalse(flow.previewsPaidData)
            }
            XCTAssertEqual(flow.step, .personalize)
            XCTAssertEqual(flow.stepNumber, 7)
            XCTAssertNil(flow.nextStep)
            for investigation in route.reversed() {
                flow.goBack()
                XCTAssertEqual(flow.step, investigation)
            }
            flow.goBack()
            XCTAssertEqual(flow.step, .explore)
            flow.goBack()
            XCTAssertEqual(flow.step, .welcome)
            XCTAssertEqual(flow.goal, goal)
        }
    }

    func testCompletedGuideStaysClosedAcrossLaunchesAndCanBeReplayed() throws {
        let suite = "HostGuideCompletion.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let draft = HostPageState(defaults: defaults)
        draft.onboarding.step = .personalize
        draft.completeOnboarding()
        XCTAssertEqual(draft.mode, .browsing, "Completion keeps the PiP available in this session")
        XCTAssertEqual(HostPageState(defaults: defaults).mode, .dismissed)
        draft.mode = .dismissed
        draft.mode = .browsing
        XCTAssertEqual(HostPageState(defaults: defaults).mode, .dismissed, "Opening the PiP must not forget completion")

        defaults.set(true, forKey: HostOnboardingPreferences.showFullKey)
        let replay = HostPageState(defaults: defaults)
        replay.restartOnboarding(in: HostViewModel(defaults: defaults))
        defaults.set(false, forKey: HostOnboardingPreferences.showFullKey)
        XCTAssertEqual(replay.onboarding.step, .welcome)
        XCTAssertEqual(replay.mode, .guided)
        XCTAssertEqual(HostPageState(defaults: defaults).mode, .guided, "Explicit replay clears completion and dismissal")
    }

    func testEmptyDemoUsesLocalResultsWithoutChangingDisabledTools() async throws {
        let suite = "HostEmptyDemo.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let names = HostSectionModel.availableModels().map(\.service.name)
        defaults.set(names, forKey: HostViewModel.disabledToolsKey)
        defaults.set(names, forKey: HostViewModel.hiddenToolsKey)
        let saved = preferences(.reputation, ["mode": "full"])
        defaults.set(saved.rawValue, forKey: HostToolPreferences.defaultsKey)
        let model = HostViewModel(defaults: defaults, demoCatalog: { [UrlParsedModel()] })
        let order = model.order
        XCTAssertTrue(model.sections.isEmpty)

        await model.query(url: URL(string: "https://example.com/"), useDemoFallback: true) { outcome in
            guard case let .completed(errors) = outcome else { return XCTFail("The local demo needs no balance") }
            XCTAssertTrue(errors.isEmpty)
        }
        let result = try XCTUnwrap(model.resultSections.first?.sectionModel)
        XCTAssertTrue(result is UrlParsedModel)
        XCTAssertEqual(result.latestQueriedUrl?.host, "example.com")
        XCTAssertNotNil(result.latestData)
        XCTAssertEqual(model.visibleResultSections.count, 1, "The demo remains visible even if URL parsing was hidden")
        XCTAssertTrue(model.sections.isEmpty)
        XCTAssertEqual(model.disabledTools, names)
        XCTAssertEqual(model.hiddenTools, names)
        XCTAssertEqual(model.order, order)
        XCTAssertEqual(model.savedToolPreferences, saved)

        XCTAssertTrue(try XCTUnwrap(model.visibleResultSections.first).isReplay)
        model.setToolVisibility(result.service.name, isVisible: false, inReplay: true)
        XCTAssertTrue(model.visibleResultSections.isEmpty, "Hide must also dismiss a temporary result")
        XCTAssertEqual(model.hiddenTools, names)
        await model.query(url: URL(string: "https://example.com/"), useDemoFallback: true)
        XCTAssertFalse(model.resultSections.first?.sectionModel === result)
        XCTAssertEqual(model.visibleResultSections.count, 1)
        model.setToolVisibility(result.service.name, isVisible: false, inReplay: true)
        XCTAssertTrue(model.visibleResultSections.isEmpty)
        await model.query(url: URL(string: "https://example.com/"), useDemoFallback: true)

        await model.query(url: URL(string: "https://example.net/"))
        XCTAssertTrue(model.resultSections.isEmpty, "Personal requests must clear the temporary demo result")
        await model.query(url: URL(string: "https://example.net/"), useDemoFallback: true)
        XCTAssertTrue(model.resultSections.isEmpty, "Fallback is restricted to the allowlisted example")
    }

    func testDemoRerunAfterRelaunchStartsVisibleAndExpandedWithoutChangingSavedTools() async throws {
        let suite = "HostRerun.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let names = HostSectionModel.availableModels().map(\.service.name)
        defaults.set(names, forKey: HostViewModel.disabledToolsKey)
        defaults.set(names, forKey: HostViewModel.hiddenToolsKey)
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        let original = HostViewModel(defaults: defaults, demoCatalog: { [UrlParsedModel()] })
        await original.query(url: example, useDemoFallback: true)
        let relaunched = HostViewModel(defaults: defaults, demoCatalog: { [UrlParsedModel()] })
        XCTAssertTrue(relaunched.willReplayDemo)
        for _ in 0 ..< 2 {
            await relaunched.query(url: example, useDemoFallback: true)
            let section = try XCTUnwrap(relaunched.visibleReplaySections.first)
            XCTAssertTrue(section.isExpanded)
            section.isExpanded = false
            XCTAssertFalse(section.isExpanded)
            relaunched.setToolVisibility(section.sectionModel.service.name, isVisible: false, inReplay: true)
            XCTAssertTrue(relaunched.visibleReplaySections.isEmpty)
            XCTAssertEqual(relaunched.disabledTools, names)
            XCTAssertEqual(relaunched.hiddenTools, names)
        }
    }

    func testDemoWithEveryToolExcludedPreservesInclusionAndAvoidsDuplicateRows() async throws {
        let suite = "HostExcludedDemo.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: defaults, demoCatalog: { [UrlParsedModel()] })
        var options = HostToolPreferences()
        for tool in HostTool.allCases {
            try options.set("0", for: tool, option: XCTUnwrap(tool.options.first { $0.id == "enabled" }))
        }
        let saved = model.savedToolPreferences
        let selection = model.sections.map(\.id)
        await model.query(url: URL(string: "https://example.com/"), toolOverrides: options, useDemoFallback: true) { outcome in
            guard case let .completed(errors) = outcome else { return XCTFail("Excluded hosted tools must not require credits") }
            XCTAssertTrue(errors.isEmpty)
        }
        XCTAssertEqual(model.resultSections.count, 1)
        XCTAssertEqual(model.visibleResultSections.count, 1)
        let fallback = try XCTUnwrap(model.visibleReplaySections.first?.sectionModel)
        XCTAssertNotNil(fallback.latestData)
        XCTAssertTrue(model.sections.allSatisfy { $0.sectionModel.latestData == nil })
        XCTAssertEqual(model.sections.map(\.id), selection)
        XCTAssertEqual(model.savedToolPreferences, saved)
        XCTAssertTrue(HostTool.allCases.allSatisfy { !options.configuration(for: $0).isEnabled })

        let local = UrlParsedModel()
        model.sections = [HostViewSection(model: model, sectionModel: local)]
        await model.query(url: URL(string: "https://example.com/"), useDemoFallback: true)
        XCTAssertFalse(model.resultSections.first?.sectionModel === fallback, "An enabled selection uses its own results")
        XCTAssertFalse(model.resultSections.first?.sectionModel === local)
        XCTAssertNotNil(model.resultSections.first?.sectionModel.latestData)
        XCTAssertNil(local.latestData)
    }

    func testDemoRequestKeepsPersonalTargetAndNextLookupOptionsSeparate() throws {
        let suite = "HostDemoRequest.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let draft = HostPageState(defaults: defaults)
        draft.text = "example.net"
        let saved = preferences(.reputation, ["mode": "full"])
        draft.toolOverrides = preferences(.whois, ["freshness": "live"])
        try draft.toolOverrides.set("0", for: .dns, option: XCTUnwrap(HostTool.dns.options.first { $0.id == "enabled" }))

        let demo = draft.lookupRequest(demo: true, preferences: saved)
        XCTAssertEqual(demo.url?.host, "example.com")
        XCTAssertTrue(demo.isDemo)
        XCTAssertFalse(demo.options.configuration(for: .dns, inheriting: saved).isEnabled)
        for tool in HostTool.allCases {
            let configuration = demo.options.configuration(for: tool, inheriting: saved)
            XCTAssertNotNil(CachedLookupPolicy.target(for: demo.url, configuration: configuration), tool.rawValue)
        }

        let personal = draft.lookupRequest(demo: false, preferences: saved)
        XCTAssertEqual(personal.url?.host, "example.net")
        XCTAssertFalse(personal.isDemo)
        XCTAssertEqual(personal.options.configuration(for: .reputation, inheriting: saved).values["mode"], "full")
        XCTAssertEqual(personal.options.configuration(for: .whois, inheriting: saved).values["freshness"], "live")
        XCTAssertFalse(personal.options.configuration(for: .dns, inheriting: saved).isEnabled)
    }

    func testDismissedGuideStaysClosedUntilExplicitReplay() throws {
        let suite = "HostGuideReplay.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(3, forKey: HostOnboardingPreferences.replayKey)
        let draft = HostPageState(defaults: defaults)
        XCTAssertEqual(draft.mode, .guided)
        draft.mode = .dismissed
        let reopened = HostPageState(defaults: defaults)
        XCTAssertEqual(reopened.mode, .dismissed)
        XCTAssertEqual(reopened.onboardingReplay, 3)
        reopened.restartOnboarding(in: HostViewModel(defaults: defaults))
        XCTAssertEqual(reopened.mode, .guided)
        XCTAssertEqual(reopened.onboarding.step, .welcome)
        XCTAssertEqual(HostPageState(defaults: defaults).mode, .guided)
    }

    func testDemoChecksCacheEligibilityAgainBeforeDispatch() throws {
        let suite = "HostDemoDispatch.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let draft = HostPageState(defaults: defaults)
        let model = HostViewModel(defaults: defaults)
        let demo = draft.lookupRequest(demo: true, preferences: model.savedToolPreferences)
        XCTAssertTrue(demo.qualifiesForFreeDemo(in: model))
        defaults.set(preferences(.reputation, ["mode": "full"]).rawValue, forKey: HostToolPreferences.defaultsKey)
        XCTAssertFalse(demo.qualifiesForFreeDemo(in: model), "A stale estimate must never allow a paid demo")
        XCTAssertTrue(draft.lookupRequest(demo: true, preferences: model.savedToolPreferences).qualifiesForFreeDemo(in: model))
        model.applyToolPreset(freeOnly: true)
        XCTAssertTrue(demo.qualifiesForFreeDemo(in: model))
        draft.text = "example.net"
        XCTAssertFalse(draft.lookupRequest(demo: false, preferences: model.savedToolPreferences).qualifiesForFreeDemo(in: model))
    }

    func testOnboardingAdvancesOnlyAfterACompletedExampleLookup() throws {
        let flow = HostOnboardingFlow()
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        XCTAssertEqual(flow.step, .welcome)
        flow.completeDemoLookup(url: example, hasResults: true, from: flow.navigationID)
        XCTAssertEqual(flow.step, .welcome, "A lookup must not bypass the goal question")
        flow.advance()
        XCTAssertEqual(flow.step, .explore)
        flow.completeDemoLookup(url: example, hasResults: false, from: flow.navigationID)
        XCTAssertEqual(flow.step, .explore, "Failed lookups must stay on the demo page")
        let personal = try XCTUnwrap(URL(string: "https://customer.example"))
        flow.completeDemoLookup(url: personal, hasResults: true, from: flow.navigationID)
        XCTAssertEqual(flow.step, .explore, "Only the example.com demo advances onboarding")
        flow.completeDemoLookup(url: example, hasResults: true, from: flow.navigationID)
        XCTAssertEqual(flow.step, .email)
        XCTAssertFalse(flow.previewsPaidData, "Show the basic results before inviting the paid preview")
        flow.step = .personalize
        flow.completeDemoLookup(url: example, hasResults: true, from: flow.navigationID)
        XCTAssertEqual(flow.step, .personalize, "Repeating the demo must not rewind later steps")
    }

    func testDemoCompletionRespectsBackToWelcomeAndReturningToTheCaseStudy() throws {
        let flow = HostOnboardingFlow()
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        flow.advance()
        let origin = flow.navigationID
        flow.goBack()
        XCTAssertFalse(flow.completeDemoLookup(url: example, hasResults: true, from: origin))
        XCTAssertEqual(flow.step, .welcome)
        flow.advance()
        XCTAssertFalse(flow.completeDemoLookup(url: example, hasResults: true, from: origin))
        XCTAssertEqual(flow.step, .explore)
    }

    func testDemoRetryRefreshesComparisonsWithoutUndoingPiPBack() throws {
        let flow = HostOnboardingFlow()
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        flow.step = .email
        let origin = flow.navigationID
        flow.goBack()
        let comparison = flow.comparisonTaskID
        XCTAssertFalse(flow.completeDemoLookup(url: example, hasResults: true, from: origin))
        XCTAssertEqual(flow.step, .explore)
        XCTAssertNotEqual(flow.comparisonTaskID, comparison)
    }

    func testOnboardingQueriesPreserveFreeToolsAndUseTheSameExample() async throws {
        let suite = "HostOnboardingQueries.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: defaults)
        model.applyToolPreset(freeOnly: true)
        let selection = model.disabledTools
        let preferences = model.savedToolPreferences
        var calls = [String]()
        let flow = HostOnboardingFlow { url, topic, paid in
            calls.append("\(url.absoluteString)|\(topic.rawValue)|\(paid)")
            return HostOnboardingQuerySnapshot(facts: [HostOnboardingFact(id: "host", title: "Host", value: url.host!)],
                                               source: paid ? "Hosted query" : "Free query", checkedAt: .now)
        }

        await flow.loadComparison()
        XCTAssertEqual(Set(calls), ["https://example.com/|dns|false", "https://example.com/|dns|true"])
        flow.step = .certificates
        await flow.loadComparison()
        for state in [flow.freeResult, flow.paidResult] {
            guard case let .loaded(snapshot) = state else { return XCTFail("Expected real query results") }
            XCTAssertEqual(snapshot.facts.first?.value, "example.com")
        }
        XCTAssertEqual(calls.count, 4)
        flow.previewsPaidData.toggle()
        await flow.loadComparison()
        XCTAssertEqual(calls.count, 4, "Switching the preview or returning with Back reuses recent results")
        XCTAssertEqual(model.disabledTools, selection)
        XCTAssertEqual(model.savedToolPreferences, preferences)
        XCTAssertFalse(model.hasPaidTools())
        XCTAssertFalse(model.hasStartedLookup)
        XCTAssertFalse(model.isQuerying)
    }

    func testOnboardingComparisonRejectsNonFreeTargets() async {
        var calls = 0
        let flow = HostOnboardingFlow { _, _, _ in
            calls += 1
            throw URLError(.badURL)
        }
        for input in ["google.com", "apple.com", "amazon.com", "zac.gorak.us", "http://example.com", "example.com/other", "example.com?q=1", "user:pass@example.com"] {
            flow.exampleInput = input
            await flow.loadComparison()
            guard case .unavailable = flow.freeResult, case .unavailable = flow.paidResult else {
                return XCTFail("Only allowlisted free examples may run")
            }
        }
        XCTAssertEqual(calls, 0)
    }

    func testOnboardingComparisonClearsOldResultsAndRetriesFailures() async {
        var failedCertificateRequests = Set<Bool>()
        let flow = HostOnboardingFlow { url, topic, paid in
            if topic == .security, failedCertificateRequests.insert(paid).inserted {
                throw URLError(.notConnectedToInternet)
            }
            return HostOnboardingQuerySnapshot(facts: [HostOnboardingFact(id: "host", title: "Host", value: url.host!)],
                                               source: "Query", checkedAt: .now)
        }
        await flow.loadComparison()
        flow.step = .certificates
        guard case .idle = flow.freeResult, case .idle = flow.paidResult else {
            return XCTFail("Changing topics must immediately remove the previous topic's fields")
        }
        await flow.loadComparison()
        guard case .unavailable = flow.freeResult, case .unavailable = flow.paidResult else {
            return XCTFail("Failed queries must not show demonstration data")
        }
        flow.retryComparison()
        await flow.loadComparison()
        for state in [flow.freeResult, flow.paidResult] {
            guard case let .loaded(snapshot) = state else { return XCTFail("Retry should use the selected example") }
            XCTAssertEqual(snapshot.facts.first?.value, "example.com")
        }
    }

    func testOnboardingComparisonDiscardsSupersededRequests() async {
        var pending = [CheckedContinuation<HostOnboardingQuerySnapshot, Error>]()
        let flow = HostOnboardingFlow { _, topic, _ in
            if topic == .dns {
                return try await withCheckedThrowingContinuation { pending.append($0) }
            }
            return HostOnboardingQuerySnapshot(facts: [HostOnboardingFact(id: "topic", title: "Topic", value: topic.rawValue)],
                                               source: "Query", checkedAt: .now)
        }
        let first = Task { await flow.loadComparison() }
        while pending.count < 2 { await Task.yield() }
        flow.step = .certificates
        await flow.loadComparison()
        for continuation in pending {
            continuation.resume(returning: HostOnboardingQuerySnapshot(facts: [HostOnboardingFact(id: "topic", title: "Topic", value: "dns")],
                                                                       source: "Query", checkedAt: .now))
        }
        await first.value
        for state in [flow.freeResult, flow.paidResult] {
            guard case let .loaded(snapshot) = state else { return XCTFail("Expected the latest topic's results") }
            XCTAssertEqual(snapshot.facts.first?.value, "security")
        }
    }

    func testOnboardingVisitsEveryInvestigationBeforePersonalizing() async throws {
        var calls = [HostOnboardingTopic]()
        let flow = HostOnboardingFlow { _, topic, _ in
            calls.append(topic)
            return HostOnboardingQuerySnapshot(facts: [], source: "Test response", checkedAt: .now)
        }
        flow.advance()
        XCTAssertEqual(flow.step, .explore)
        flow.advance()
        XCTAssertEqual(flow.step, .explore, "The demo step requires a completed manual lookup")
        let example = try XCTUnwrap(CachedLookupPolicy.inputURL("example.com"))
        flow.completeDemoLookup(url: example, hasResults: true, from: flow.navigationID)
        let stories: [(HostOnboardingStep, HostOnboardingTopic)] = [
            (.email, .dns), (.certificates, .security), (.infrastructure, .infrastructure), (.connections, .connections),
        ]
        for (step, topic) in stories {
            XCTAssertEqual(flow.step, step)
            XCTAssertEqual(flow.topic, topic)
            XCTAssertFalse(flow.previewsPaidData, "Every story starts with the basic result")
            await flow.loadComparison()
            flow.previewsPaidData = true
            flow.advance()
        }
        XCTAssertEqual(flow.step, .personalize)
        XCTAssertEqual(calls.count, 8)
        flow.advance()
        XCTAssertEqual(flow.step, .personalize)
        flow.goBack()
        XCTAssertEqual(flow.step, .connections)
        await flow.loadComparison()
        XCTAssertEqual(calls.count, 8, "Back reuses that story's recent response")
        for (step, topic) in stories.reversed().dropFirst() {
            flow.goBack()
            XCTAssertEqual(flow.step, step)
            XCTAssertEqual(flow.topic, topic)
        }
        flow.goBack()
        XCTAssertEqual(flow.step, .explore)
    }

    func testOnboardingStoriesSelectProviderFactsAndHandleEmptyResults() throws {
        let email = Data(#"[{"type":15,"dnsType":"MX","name":"example.com","ttl":300,"rRsetType":15,"rawText":"0 .","host":"."},{"type":16,"dnsType":"TXT","name":"example.com","ttl":300,"rRsetType":16,"rawText":"v=spf1 -all","strings":["unrelated-verification-token","v=spf1 -all"]}]"#.utf8)
        XCTAssertEqual(try HostOnboardingFlow.paidFacts(in: email, topic: .dns).map(\.value),
                       ["Accepts no email (null MX: 0 .)", "No authorized senders (v=spf1 -all)"])
        let certificate = Data(#"{"auditCreated":"ignore me","certificates":[{"chainHierarchy":"root","subject":{"commonName":"Root CA"}},{"chainHierarchy":"end-user","subject":{"commonName":"example.com"},"issuer":{"organization":"Fixture Organization","commonName":"Fixture Issuer"},"validTo":"2027-02-01 UTC","extensions":{"subjectAlternativeNames":{"dnsNames":["example.com","*.example.com"]}}}]}"#.utf8)
        XCTAssertEqual(try HostOnboardingFlow.paidFacts(in: certificate, topic: .security).map(\.value),
                       ["example.com\n*.example.com", "Fixture Issuer", "2027-02-01 UTC"])
        let network = Data(#"{"result":{"count":1,"inetnums":[{"netname":"FIXTURE-NET","inetnum":"192.0.2.0 - 192.0.2.255","as":{"name":"Fixture Provider"},"adminContact":[{"name":"Do not display contact"}]}]}}"#.utf8)
        XCTAssertEqual(try HostOnboardingFlow.paidFacts(in: network, topic: .infrastructure).map(\.value),
                       ["FIXTURE-NET", "192.0.2.0 - 192.0.2.255", "Fixture Provider"])
        let discovery = Data(#"{"domainsCount":8,"domainsList":["example.com","a.example.com","A.EXAMPLE.COM","unrelated.com","b.example.com","c.example.com","d.example.com","example.com.unrelated.com"],"nextPageSearchAfter":"ignore me"}"#.utf8)
        XCTAssertEqual(try HostOnboardingFlow.paidFacts(in: discovery, topic: .connections).map(\.value),
                       ["a.example.com", "b.example.com", "c.example.com"])
        for (topic, payload) in [(HostOnboardingTopic.dns, "[]"),
                                 (.security, "{\"certificates\":[]}"),
                                 (.infrastructure, "{\"result\":{\"count\":0,\"inetnums\":[]}}"),
                                 (.connections, "{\"domainsCount\":0,\"domainsList\":[]}")] {
            XCTAssertTrue(try HostOnboardingFlow.paidFacts(in: Data(payload.utf8), topic: topic).isEmpty)
        }
    }

    func testOnboardingEstimateMatchesEnabledToolsWithCustomOptions() throws {
        let suite = "HostOnboardingEstimate.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved = preferences(.whois, ["freshness": "live"])
        defaults.set(saved.rawValue, forKey: HostToolPreferences.defaultsKey)
        let model = HostViewModel(defaults: defaults)
        model.applyToolPreset(freeOnly: true)
        var overrides = preferences(.reputation, ["mode": "full", "enabled": "0"])
        let flow = HostOnboardingFlow()
        flow.prepareTools()

        let estimate = try XCTUnwrap(flow.allToolsEstimate(preferences: model.savedToolPreferences, overrides: overrides))
        XCTAssertFalse(model.hasPaidTools())
        XCTAssertEqual(model.savedToolPreferences.configuration(for: .whois).values["freshness"], "live")
        model.applyToolPreset(freeOnly: false)
        overrides.includeAllTools()
        XCTAssertEqual(estimate, model.estimatedCreditCost(for: nil, toolOverrides: overrides))
        XCTAssertGreaterThan(estimate, 0, "The free example must not zero the paid estimate")
        XCTAssertFalse(model.hasStartedLookup)
    }

    func testFreeExamplesUseStandardRequestsWithoutChangingSavedOptionsOrToolInclusion() throws {
        let suite = "HostFreeExampleTests.\(UUID())"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let saved = HostToolPreferences(rawValue: #"{"whois":{"freshness":"live"},"dns":{"type":"MX","enabled":"0"},"localDNS":{"addressFamily":"ipv4"}}"#)
        storage.set(saved.rawValue, forKey: HostToolPreferences.defaultsKey)
        let model = HostViewModel(defaults: storage)
        var overrides = preferences(.reputation, ["mode": "full", "enabled": "0"])
        XCTAssertGreaterThan(model.estimatedCreditCost(for: CachedLookupPolicy.inputURL("example.com"), toolOverrides: overrides), 0)

        overrides.useDefaultRequestSettings(inheriting: saved)

        for tool in HostTool.allCases {
            XCTAssertTrue(overrides.configuration(for: tool, inheriting: saved).usesDefaultRequestSettings, tool.rawValue)
        }
        XCTAssertFalse(overrides.configuration(for: .dns, inheriting: saved).isEnabled)
        XCTAssertFalse(overrides.configuration(for: .reputation, inheriting: saved).isEnabled)
        XCTAssertEqual(HostToolPreferences.load(from: storage), saved)
        for input in CachedLookupPolicy.exampleInputs {
            XCTAssertEqual(model.estimatedCreditCost(for: CachedLookupPolicy.inputURL(input), toolOverrides: overrides), 0, input)
        }

        model.applyToolPreset(freeOnly: true)
        XCTAssertFalse(model.hasPaidTools(toolOverrides: overrides), "Trying an example must respect the free-only selection")
    }

    func testFreePresetPersistsAndKeepsRequestOptionsAndFreeResults() throws {
        let suite = "HostToolPresetTests.\(UUID())"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let saved = preferences(.localDNS, ["enabled": "0", "addressFamily": "ipv4"])
        storage.set(saved.rawValue, forKey: HostToolPreferences.defaultsKey)
        let model = HostViewModel(defaults: storage)
        let local = try XCTUnwrap(model.sections.first { $0.sectionModel.service.hostTool == .localDNS }?.sectionModel as? LocalDnsModel)
        let data = try local.configure(addresses: ["192.0.2.1"])
        model.hiddenTools = [HostTool.localDNS.serviceName]

        model.applyToolPreset(freeOnly: true)

        XCTAssertEqual(Set(model.sections.compactMap(\.sectionModel.service.hostTool)), [.localDNS, .freeWhois, .familyDNS, .urlParse])
        XCTAssertFalse(model.hasPaidTools())
        XCTAssertEqual(model.estimatedCreditCost, 0)
        XCTAssertFalse(model.hiddenTools.contains(HostTool.localDNS.serviceName))
        XCTAssertTrue(model.savedToolPreferences.configuration(for: .localDNS).isEnabled)
        XCTAssertEqual(model.savedToolPreferences.configuration(for: .localDNS).values["addressFamily"], "ipv4")
        XCTAssertEqual(local.latestData, data)
        XCTAssertTrue(model.sections.contains { $0.sectionModel === local })
        let restored = HostViewModel(defaults: storage)
        XCTAssertEqual(restored.disabledTools, model.disabledTools)
        XCTAssertFalse(restored.hasPaidTools())

        model.applyToolPreset(freeOnly: false)
        XCTAssertTrue(model.disabledTools.isEmpty)
        XCTAssertTrue(model.hasPaidTools())
        XCTAssertEqual(model.sections.count, HostTool.allCases.count)
        XCTAssertTrue(model.sections.contains { $0.sectionModel === local })
        XCTAssertEqual(local.latestData, data)
    }

    func testMissingPaidDataFollowsInclusionRatherThanCostOrVisibility() throws {
        let suite = "HostToolCoverageTests.\(UUID())"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: storage)
        XCTAssertEqual(model.estimatedCreditCost(for: URL(string: "https://example.com")), 0)
        XCTAssertTrue(model.hasPaidTools(), "Cached paid services still provide their data")
        model.hiddenTools = model.sections.map(\.sectionModel.service.name)
        XCTAssertTrue(model.hasPaidTools(), "Hidden tools still run")
        var overrides = HostToolPreferences()
        for tool in HostTool.allCases where tool.isPaid {
            let option = try XCTUnwrap(tool.options.first { $0.id == "enabled" })
            overrides.set("0", for: tool, option: option)
        }
        XCTAssertFalse(model.hasPaidTools(toolOverrides: overrides))
        let enabled = try XCTUnwrap(HostTool.whois.options.first { $0.id == "enabled" })
        overrides.set("1", for: .whois, option: enabled)
        XCTAssertTrue(model.hasPaidTools(toolOverrides: overrides))
        overrides.includeAllTools()
        XCTAssertFalse(overrides.hasOverrides(for: .whois))
        XCTAssertTrue(model.hasPaidTools(toolOverrides: overrides))
    }

    func testToolChoicesFollowCreditsAndEnabledPaidTools() throws {
        let suite = "HostToolChoices.\(UUID())"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let model = HostViewModel(defaults: storage)
        XCTAssertTrue(model.offersToolChoices(creditBalance: nil))
        XCTAssertTrue(model.offersToolChoices(creditBalance: 0))
        XCTAssertFalse(model.offersToolChoices(creditBalance: 1))

        // Free example pricing and visibility do not change which tools are enabled.
        XCTAssertEqual(model.estimatedCreditCost(for: URL(string: "https://example.com")), 0)
        model.hiddenTools = model.sections.map(\.sectionModel.service.name)
        XCTAssertFalse(model.offersToolChoices(creditBalance: 1))

        model.applyToolPreset(freeOnly: true)
        for balance in [nil, 0, 1, 10000] as [Int?] {
            XCTAssertTrue(model.offersToolChoices(creditBalance: balance))
        }
        XCTAssertTrue(HostViewModel(defaults: storage).offersToolChoices(creditBalance: 10000))

        model.applyToolPreset(freeOnly: false)
        var overrides = HostToolPreferences()
        for tool in HostTool.allCases where tool.isPaid {
            let enabled = try XCTUnwrap(tool.options.first { $0.id == "enabled" })
            overrides.set("0", for: tool, option: enabled)
        }
        XCTAssertTrue(model.offersToolChoices(creditBalance: 1, toolOverrides: overrides))
        let enabled = try XCTUnwrap(HostTool.whois.options.first { $0.id == "enabled" })
        overrides.set("1", for: .whois, option: enabled)
        XCTAssertFalse(model.offersToolChoices(creditBalance: 1, toolOverrides: overrides))
        XCTAssertTrue(model.offersToolChoices(creditBalance: 0, toolOverrides: overrides))
    }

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
                                   CloudflareFamilyDNS.lookupService, URLParsedFeed.lookupService] + WhoisXml.additionalServices + Treg.current.services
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
        XCTAssertEqual(model.estimatedCreditCost, 4250)
        let full = preferences(.reputation, ["mode": "full"])
        XCTAssertEqual(model.estimatedCreditCost(for: URL(string: "https://example.net"), toolOverrides: full), 5810)
        XCTAssertEqual(model.estimatedCreditCost(for: URL(string: "https://example.com"), toolOverrides: full), 2340)
        let section = try XCTUnwrap(model.sections.first { $0.sectionModel.service.hostTool == .reputation })
        section.sectionModel.querySettings = full.configuration(for: .reputation)
        XCTAssertEqual(model.estimatedCreditCost, 4250)
        storage.set(full.rawValue, forKey: HostToolPreferences.defaultsKey)
        XCTAssertEqual(model.estimatedCreditCost, 5810)
        XCTAssertEqual(model.estimatedCreditCost(for: nil, toolOverrides: preferences(.reputation, ["enabled": "0"])), 3470)
    }

    func testFreeCacheRequiresFactoryRequestOptionsForEveryTool() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/"))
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
        let url = try XCTUnwrap(URL(string: "https://example.com/"))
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
            let url = URL(string: "https://example.com/")!
            let full = self.preferences(.reputation, ["mode": "full"]).configuration(for: .reputation)
            let _: SettingsTestResponse = try await WhoisXml.reputationService.query(["domain": "example.com", "url": url, "toolSettings": full])
            XCTAssertEqual(wallet.balance, 7660)

            // A setting with no price uplift must also leave the free shared cache.
            let rdap = self.preferences(.whois, ["rdap": "1"]).configuration(for: .whois)
            let _: SettingsTestResponse = try await WhoisXml.whoisService.query(["domain": "example.com", "url": url, "toolSettings": rdap])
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
        let suite = "HostDirectWhoisExclusion.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = FreeWhois.LookupService { _ in
            XCTFail("A tool excluded from the query must not contact its WHOIS server")
            return nil
        }
        let section = FreeWhoisSectionModel(FreeWhois.current, service: service)
        _ = try section.configure(with: XCTUnwrap(loadJson(filename: "FreeWhoisSectionModel")))
        let model = HostViewModel(defaults: defaults)
        model.sections = [HostViewSection(model: model, sectionModel: section)]
        let saved = HostToolPreferences.load(from: defaults)
        await model.query(url: URL(string: "https://example.com"), toolOverrides: preferences(.freeWhois, ["enabled": "0"])) { outcome in
            guard case let .completed(errors) = outcome else { return XCTFail("A free tool must not require credits") }
            XCTAssertTrue(errors.isEmpty)
        }
        XCTAssertEqual(service.hostTool, .freeWhois)
        XCTAssertFalse(model.disabledTools.contains(service.name))
        XCTAssertEqual(HostToolPreferences.load(from: defaults), saved)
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
