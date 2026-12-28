import Combine
import Foundation
import SwiftUI

@MainActor
class HostViewModel: ObservableObject {
    enum QueryOutcome {
        case blocked(Error)
        case completed([Error])

        var errors: [Error] {
            switch self {
            case let .blocked(error): return [error]
            case let .completed(errors): return errors
            }
        }
    }

    @Published var sections: [HostViewSection] {
        didSet {
            order = sections.map(\.sectionModel.service.name)
        }
    }

    // Preserve the existing preference key: hiding previously disabled a tool.
    static var disabledToolsKey = "hostviewmodel.hidden"
    static let knownWhoisServicesKey = "hostviewmodel.knownWhoisServices"
    static var hiddenToolsKey = "hostviewmodel.hiddenTools"
    /** The key used to determine the section order */
    static var orderKey = "hostviewmodel.order"

    @Published var order: [String] {
        didSet {
            defaults.set(order, forKey: Self.orderKey)
        }
    }

    @Published var disabledTools: [String] {
        didSet {
            defaults.set(disabledTools, forKey: Self.disabledToolsKey)
            generateEnabledSections()
        }
    }

    /// Presentation only; hidden tools remain enabled for lookups and history.
    @Published var hiddenTools: [String] {
        didSet {
            defaults.set(hiddenTools, forKey: Self.hiddenToolsKey)
        }
    }

    var visibleSections: [HostViewSection] {
        sections.filter { !hiddenTools.contains($0.sectionModel.service.name) }
    }

    // Keep an explicit demo separate from personal requests, even when both
    // target example.com. Each new demo replaces its entire set of rows.
    private(set) var hasPersonalLookup = false
    @Published private(set) var basicLookup: HostBasicLookup?
    private(set) var hasRunDemo = false
    private(set) var lastLookupWasDemo = false
    @Published var replaySections: [HostViewSection]?
    @Published var hiddenReplayTools = [String]()
    @Published var collapsedReplayTools = Set<String>()
    private let demoCatalog: @MainActor () -> [HostSectionModel]
    private var demoTools: [HostSectionModel]?

    /// Before there is an example, the guide still needs its own filter and order.
    private var previewingTools: Bool { replaySections != nil && demoTools == nil }

    func previewDemoTools() {
        demoTools = nil
        updatePreviewTools()
        hiddenReplayTools = hiddenTools
        collapsedReplayTools.removeAll()
    }

    private func updatePreviewTools(preferredOrder: [String]? = nil) {
        replaySections = orderedTools(sections.map(\.sectionModel), preferredOrder: preferredOrder).map {
            HostViewSection(model: self, sectionModel: $0, isReplay: true)
        }
    }

    var willReplayDemo: Bool { hasRunDemo || defaults.bool(forKey: HostOnboardingPreferences.ranDemoKey) }

    var visibleReplaySections: [HostViewSection] {
        (replaySections ?? []).filter { !hiddenReplayTools.contains($0.sectionModel.service.name) }
    }

    /// An eligible example adopted from a personal lookup counts as the first demo too.
    func presentDemo(_ tools: [HostSectionModel], hidden: [String] = [], preferredOrder: [String]? = nil) {
        demoTools = tools
        resetDemoPresentation(hidden: hidden, preferredOrder: preferredOrder)
        hasRunDemo = true
        defaults.set(true, forKey: HostOnboardingPreferences.ranDemoKey)
    }

    /// Rebuild from the original catalog order. Disabled tools have no entry in the personal order.
    func resetDemoPresentation(hidden: [String] = [], preferredOrder: [String]? = nil) {
        guard let demoTools else { return }
        replaySections = orderedTools(demoTools, preferredOrder: preferredOrder).map {
            HostViewSection(model: self, sectionModel: $0, isReplay: true)
        }
        hiddenReplayTools = hidden
        collapsedReplayTools.removeAll()
    }

    var resultSections: [HostViewSection] {
        if lastLookupWasDemo, let replaySections { return replaySections }
        return sections
    }

    var visibleResultSections: [HostViewSection] {
        if lastLookupWasDemo, replaySections != nil { return visibleReplaySections }
        return visibleSections
    }

    private static func shouldReport(_ error: Error) -> Bool {
        !(error is CancellationError) && error as? MoreStoreKitError != .NotPurchased
    }

    /// Input and connection problems need action even when a tool also explains them inline.
    func alertMessage(for outcome: QueryOutcome, queried tools: [HostSectionModel],
                      showing results: [HostViewSection]) -> String? {
        let errors = outcome.errors.filter { Self.shouldReport($0) }
        guard !errors.isEmpty else { return nil }
        let reasons = errors.map(HostLookupFailure.init)
        if reasons.contains(.offline) { return HostLookupFailure.offline.errorDescription }
        if reasons.contains(.invalidURL) { return HostLookupFailure.invalidURL.errorDescription }
        if case let .blocked(error) = outcome { return error.localizedDescription }

        let shown = Set(results.compactMap(\.sectionModel.failureID))
        let messages = tools.compactMap { tool -> String? in
            guard let id = tool.failureID, !shown.contains(id) else { return nil }
            return tool.failureMessage
        }
        return messages.isEmpty ? nil : Set(messages).sorted().joined(separator: "\n")
    }

    /// Until the first personal lookup, keep the latest example data on screen
    /// using the user's enabled tools, order, visibility and header actions.
    var personalResults: [HostViewSection] {
        if let extra = basicLookup?.results, !extra.isEmpty {
            // One-off results are visible until the next personal lookup, but never
            // become scheduled, enabled or part of the next estimate.
            let added = extra.map { HostViewSection(model: self, sectionModel: $0, isAdditional: true) }
            return added + movableSections(inReplay: false)
        }
        guard !hasPersonalLookup, !previewingTools, let replaySections else { return visibleSections }
        let results = Dictionary(uniqueKeysWithValues: replaySections.map { ($0.sectionModel.service.name, $0.sectionModel) })
        return visibleSections.map { section in
            var displayed = section
            if let result = results[section.sectionModel.service.name] { displayed.sectionModel = result }
            return displayed
        }
    }

    private let defaults: UserDefaults

    var savedToolPreferences: HostToolPreferences { HostToolPreferences.load(from: defaults) }

    init(defaults: UserDefaults = .standard,
         demoCatalog: @escaping @MainActor () -> [HostSectionModel] = { HostSectionModel.availableModels() }) {
        self.defaults = defaults
        self.demoCatalog = demoCatalog
        let availableNames = Set(HostSectionModel.availableModels().map(\.service.name))
        order = (defaults.stringArray(forKey: Self.orderKey) ?? []).filter { availableNames.contains($0) }
        var disabled = (defaults.stringArray(forKey: Self.disabledToolsKey) ?? []).filter { availableNames.contains($0) }
        let hidden = (defaults.stringArray(forKey: Self.hiddenToolsKey) ?? []).filter { availableNames.contains($0) }
        hiddenTools = hidden
        defaults.set(hidden, forKey: Self.hiddenToolsKey)
        // Migrate the old opt-in default once. A partially enabled catalog is a customized selection.
        let previouslyOptIn = Set(defaults.stringArray(forKey: Self.knownWhoisServicesKey) ?? [])
            .intersection(WhoisXMLHostAPI.allCases.map(\.name))
        if !previouslyOptIn.isEmpty, previouslyOptIn.isSubset(of: Set(disabled)) {
            disabled.removeAll { previouslyOptIn.contains($0) }
        }
        // Keep an existing Basic selection free when the paid catalog grows.
        let tregMigrationKey = "host.tregToolsIntroduced.v1"
        if !defaults.bool(forKey: tregMigrationKey) {
            let previousPaidTools = HostTool.allCases.filter { $0.isPaid && TregHostAPI(rawValue: $0.rawValue) == nil }
            let preferences = HostToolPreferences.load(from: defaults)
            if previousPaidTools.allSatisfy({ disabled.contains($0.serviceName) || !preferences.configuration(for: $0).isEnabled }) {
                for name in TregHostAPI.allCases.map(\.name) where !disabled.contains(name) {
                    disabled.append(name)
                }
            }
            defaults.set(true, forKey: tregMigrationKey)
        }
        disabledTools = disabled
        defaults.set(disabled, forKey: Self.disabledToolsKey)
        defaults.removeObject(forKey: Self.knownWhoisServicesKey)
        sections = []
        generateEnabledSections()
    }

    static var shared: HostViewModel = {
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("UI-Testing"), arguments.contains("Host-Local-Demo") {
                if arguments.contains("Host-Demo-Empty-Discovery") {
                    return HostViewModel(demoCatalog: { [HostDemoFixtureDiscovery()] })
                }
                let model = HostViewModel(demoCatalog: { [UrlParsedModel(), HostDemoFixtureDNS()] })
                if arguments.contains("Host-Fixture-DNS"),
                   let index = model.sections.firstIndex(where: { $0.sectionModel is LocalDnsModel }) {
                    model.sections[index] = HostViewSection(model: model, sectionModel: HostDemoFixtureDNS())
                }
                return model
            }
        #endif
        return HostViewModel()
    }()

    func setToolVisibility(_ name: String, isVisible: Bool, inReplay: Bool = false) {
        if inReplay {
            if isVisible {
                hiddenReplayTools.removeAll { $0 == name }
            } else if !hiddenReplayTools.contains(name) {
                hiddenReplayTools.append(name)
            }
            return
        }
        if isVisible {
            hiddenTools.removeAll { $0 == name }
        } else if !hiddenTools.contains(name) {
            hiddenTools.append(name)
        }
    }

    func setToolEnabled(_ name: String, isEnabled: Bool) {
        if isEnabled {
            disabledTools.removeAll { $0 == name }
        } else if !disabledTools.contains(name) {
            disabledTools.append(name)
        }
    }

    func applyToolPreset(freeOnly: Bool) {
        guard !isQuerying else { return }
        var preferences = savedToolPreferences
        preferences.includeAllTools()
        defaults.set(preferences.rawValue, forKey: HostToolPreferences.defaultsKey)
        let available = HostSectionModel.availableModels()
        disabledTools = available.filter { freeOnly && $0.service.creditServiceID != nil }.map(\.service.name)
        let included = Set(sections.map(\.sectionModel.service.name))
        hiddenTools.removeAll { included.contains($0) }
        if previewingTools { hiddenReplayTools = [] }
    }

    /// Credit cost can be zero even when hosted tools still provide their full data.
    func hasPaidTools(toolOverrides: HostToolPreferences = .init()) -> Bool {
        sections.contains {
            $0.sectionModel.service.creditServiceID != nil
                && configuration(for: $0.sectionModel, overrides: toolOverrides)?.isEnabled != false
        }
    }

    func offersToolChoices(creditBalance: Int?, toolOverrides: HostToolPreferences = .init()) -> Bool {
        (creditBalance ?? 0) <= 0 || !hasPaidTools(toolOverrides: toolOverrides)
    }

    /// An additional result is pinned above the list and replaces its saved tool for this lookup.
    func movableSections(inReplay: Bool) -> [HostViewSection] {
        if inReplay { return visibleReplaySections }
        guard let extra = basicLookup?.results, !extra.isEmpty else { return visibleSections }
        return visibleSections.filter { !extra.contains($0.sectionModel) }
    }

    func moveVisibleTool(_ name: String, by offset: Int, inReplay: Bool = false) {
        var visible = movableSections(inReplay: inReplay)
        guard offset != 0, let index = visible.firstIndex(where: { $0.sectionModel.service.name == name }),
              visible.indices.contains(index + offset) else { return }

        // A drag can cross multiple rows. Keep hidden and temporarily replaced tools in their slots.
        var ordered = inReplay ? replaySections ?? [] : sections
        let movable = Set(visible)
        let slots = ordered.indices.filter { movable.contains(ordered[$0]) }
        let moved = visible.remove(at: index)
        visible.insert(moved, at: index + offset)
        for (slot, section) in zip(slots, visible) { ordered[slot] = section }
        if inReplay { replaySections = ordered } else { sections = ordered }
    }

    private func orderedTools(_ tools: [HostSectionModel],
                              preferredOrder: [String]? = nil) -> [HostSectionModel] {
        var remaining = tools
        let ordered = (preferredOrder ?? order).compactMap { name -> HostSectionModel? in
            guard let index = remaining.firstIndex(where: { $0.service.name == name }) else { return nil }
            return remaining.remove(at: index)
        }
        return ordered + remaining
    }

    private func generateEnabledSections() {
        let enabled = HostSectionModel.availableModels().filter { !disabledTools.contains($0.service.name) }
        let existing = Dictionary(uniqueKeysWithValues: sections.map { ($0.sectionModel.service.name, $0) })
        sections = orderedTools(enabled).map {
            existing[$0.service.name] ?? HostViewSection(model: self, sectionModel: $0)
        }
        // Keep the guide's temporary order, filters and expansion when Manage Tools changes the catalog.
        if previewingTools {
            updatePreviewTools(preferredOrder: replaySections?.map(\.sectionModel.service.name))
        }
    }

    @Published var isQuerying: Bool = false
    /// Keep the start page visible until a lookup actually passes the credit check.
    @Published private(set) var hasStartedLookup = false

    private var latestRequestID: UUID?
    private var queryTasks = [Task<Error?, Never>]()

    var estimatedCreditCost: Int { estimatedCreditCost(for: nil) }

    func configuration(for section: HostSectionModel, overrides: HostToolPreferences = .init()) -> HostToolConfiguration? {
        guard let tool = section.service.hostTool else { return nil }
        return overrides.configuration(for: tool, inheriting: HostToolPreferences.load(from: defaults))
    }

    func estimatedCreditCost(for url: URL?, toolOverrides: HostToolPreferences = .init()) -> Int {
        sections.reduce(0) { total, section in
            total + section.sectionModel.creditCost(for: url, configuration: configuration(for: section.sectionModel, overrides: toolOverrides))
        }
    }

    func usesFreeCache(for url: URL?, toolOverrides: HostToolPreferences = .init()) -> Bool {
        let hostedTools = sections.map(\.sectionModel).filter {
            $0.service.creditServiceID != nil && configuration(for: $0, overrides: toolOverrides)?.isEnabled != false
        }
        return !hostedTools.isEmpty && hostedTools.allSatisfy {
            $0.usesFreeCache(for: url, configuration: configuration(for: $0, overrides: toolOverrides))
        }
    }

    func query(url: URL? = nil, toolOverrides: HostToolPreferences = .init(), useDemoFallback: Bool = false,
               completion block: ((QueryOutcome) -> Void)? = nil) async {
        await query(url: url, toolOverrides: toolOverrides, useDemoFallback: useDemoFallback) { outcome, _ in
            block?(outcome)
        }
    }

    /// Keep the tools that ran with their outcome, even if the user changed the catalog mid-lookup.
    func query(url: URL? = nil, toolOverrides: HostToolPreferences = .init(), useDemoFallback: Bool = false,
               completion block: (QueryOutcome, [HostSectionModel]) -> Void) async {
        guard CachedLookupPolicy.supportedHost(for: url) != nil else {
            block(.blocked(HostLookupFailure.invalidURL), [])
            return
        }
        cancel()
        let requestID = UUID()
        latestRequestID = requestID
        isQuerying = true
        let savedDefaults = HostToolPreferences.load(from: defaults)
        let isDemo = useDemoFallback && CachedLookupPolicy.target(for: url) != nil
        let replay = isDemo && willReplayDemo
        let options = replay ? HostToolPreferences.demoReplay : toolOverrides
        // All demo controls are temporary, including when no personal tool is hidden.
        let personalSections = sections
        let tools: [HostSectionModel]
        if isDemo {
            let enabled = Set(personalSections.map(\.sectionModel.service.name))
            tools = demoCatalog().filter { replay || enabled.contains($0.service.name) }
        } else {
            tools = personalSections.map(\.sectionModel)
        }
        // A blocked lookup must not relabel existing data with the attempted settings.
        let requests = tools.map { tool in
            let settings = tool.service.hostTool.map {
                options.configuration(for: $0, inheriting: savedDefaults)
            }
            return (model: tool, settings: settings)
        }.filter { !isDemo || $0.settings?.isEnabled != false }
        func creditCost() -> Int {
            requests.reduce(0) { $0 + $1.model.creditCost(for: url, configuration: $1.settings) }
        }
        // Validate the actual catalog before any wallet or provider work.
        if isDemo, requests.contains(where: {
            $0.settings?.isEnabled != false && $0.model.service.creditServiceID != nil
                && !$0.model.usesFreeCache(for: url, configuration: $0.settings)
        }) {
            isQuerying = false
            latestRequestID = nil
            block(.blocked(CachedLookupPolicy.unavailable), [])
            return
        }
        let store = StoreKitModel.shared
        if creditCost() > 0 {
            if !store.hasCheckedEntitlements { await store.refreshEntitlements() }
            await store.wallet.refresh()
        }
        guard latestRequestID == requestID else { return }

        let cost = creditCost()
        if cost > 0, (store.creditBalance ?? 0) < cost {
            isQuerying = false
            latestRequestID = nil
            let error: Error = store.creditBalance == nil ? CreditError.unavailable
                : CreditError.insufficientBalance(required: cost, available: store.creditBalance ?? 0)
            block(.blocked(error), [])
            return
        }

        for request in requests {
            request.model.querySettings = request.settings
        }
        // Even on the first run, an empty selection needs a demo-only parser.
        // Use the same temporary controls as a replay, including after Back.
        let initialHidden = previewingTools ? hiddenReplayTools : hiddenTools
        lastLookupWasDemo = isDemo
        if isDemo {
            if requests.isEmpty {
                let local = UrlParsedModel()
                local.querySettings = HostToolPreferences().configuration(for: .urlParse)
                presentDemo([local])
            } else {
                let usePreview = !replay && previewingTools
                let previewOrder = usePreview ? replaySections?.map(\.sectionModel.service.name) : nil
                presentDemo(requests.map(\.model), hidden: replay ? [] : initialHidden,
                            preferredOrder: previewOrder)
            }
        } else {
            hasPersonalLookup = true
            basicLookup = nil
        }
        hasStartedLookup = true
        let querySections = isDemo ? resultSections : personalSections
        let tasks: [Task<Error?, Never>] = querySections.map { section in
            Task {
                guard !Task.isCancelled, self.latestRequestID == requestID else { return nil }
                guard section.sectionModel.querySettings?.isEnabled != false else {
                    section.sectionModel.reset()
                    return nil
                }
                do {
                    _ = try await section.sectionModel.query(url: url)
                    return nil
                } catch {
                    guard !Task.isCancelled, self.latestRequestID == requestID else { return nil }
                    if Self.shouldReport(error) {
                        section.sectionModel.recordFailure(error, for: url)
                    }
                    return error
                }
            }
        }
        queryTasks = tasks

        var errors = [Error]()
        for task in tasks {
            if let error = await task.value {
                errors.append(error)
            }
        }
        // Only the current lookup may finish the UI state or save its results to history.
        guard latestRequestID == requestID else { return }
        // If the visible tools failed or were excluded, the only usable example
        // may be hidden. Reveal it in this guide without changing saved filters.
        if isDemo, !replay, !hiddenReplayTools.isEmpty, hiddenReplayTools == initialHidden,
           !visibleReplaySections.contains(where: \.sectionModel.isExampleResult) {
            let successes = querySections.filter(\.sectionModel.isExampleResult)
            let reveal = Set((successes.isEmpty ? querySections : successes).map(\.sectionModel.service.name))
            hiddenReplayTools.removeAll { reveal.contains($0) }
        }
        latestRequestID = nil
        queryTasks.removeAll()
        if !isDemo, let address = url {
            basicLookup = HostBasicLookup(url: address, tools: querySections.map(\.sectionModel),
                                          visible: visibleSections, preferences: savedDefaults)
        }
        isQuerying = false
        block(.completed(errors), querySections.map(\.sectionModel))
    }

    func cancel() {
        latestRequestID = nil
        for task in queryTasks {
            task.cancel()
        }
        queryTasks.removeAll()
        isQuerying = false
    }
}
