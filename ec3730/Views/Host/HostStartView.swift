import SwiftUI

enum HostOnboardingPreferences {
    static let showFullKey = "host.onboarding.showFull"
    static let replayKey = "host.onboarding.replay"
    static let ranDemoKey = "host.onboarding.ranDemo"
    static let dismissedKey = "host.onboarding.dismissed"
    static let completedKey = "host.onboarding.completed"
    static let goalKey = "host.onboarding.goal"
}

enum HostOnboardingStep: Int, CaseIterable {
    case welcome, explore, email, certificates, infrastructure, connections, personalize

    var title: LocalizedStringResource {
        switch self {
        case .welcome: "Your goal"
        case .explore: "A Case Study"
        case .email: "Email"
        case .certificates: "Certificates"
        case .infrastructure: "Infrastructure"
        case .connections: "Subdomains"
        case .personalize: "Enter your domain"
        }
    }

    var topic: HostOnboardingTopic? {
        switch self {
        case .email: .dns
        case .certificates: .security
        case .infrastructure: .infrastructure
        case .connections: .connections
        case .welcome, .explore, .personalize: nil
        }
    }

    /// Prefer the investigation's detailed result, then the basic comparison if available.
    @MainActor
    func resultSection(in sections: [HostViewSection]) -> HostViewSection? {
        let tools: [HostTool] = switch self {
        case .welcome, .personalize: []
        case .explore: [.urlParse]
        case .email: [.dns, .localDNS]
        case .certificates: [.sslCertificates, .familyDNS]
        case .infrastructure: [.ipNetblocks, .localDNS]
        case .connections: [.discovery, .subdomains, .freeWhois]
        }
        var fallback: HostViewSection?
        for tool in tools {
            let name = tool.serviceName
            guard let section = sections.first(where: { $0.sectionModel.service.name == name }) else { continue }
            if !section.sectionModel.content.isEmpty { return section }
            if fallback == nil,
               section.sectionModel.hasNoRecords || section.sectionModel.lookupFailure != nil {
                fallback = section
            }
        }
        return fallback
    }
}

enum HostOnboardingGoal: String, CaseIterable, Identifiable {
    case troubleshoot, investigate, research, learn
    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .troubleshoot: "Fix a website or connection"
        case .investigate: "Check a domain or email"
        case .research: "Research domains"
        case .learn: "Learn and explore"
        }
    }

    var detail: LocalizedStringResource {
        switch self {
        case .troubleshoot: "Check DNS, HTTPS, and hosting."
        case .investigate: "Look into links and senders."
        case .research: "Map providers and related hosts."
        case .learn: "See what internet data can tell you."
        }
    }

    var icon: String {
        switch self {
        case .troubleshoot: "wrench.and.screwdriver"
        case .investigate: "shield.lefthalf.filled"
        case .research: "point.3.connected.trianglepath.dotted"
        case .learn: "sparkles"
        }
    }

    var investigations: [HostOnboardingStep] {
        switch self {
        case .troubleshoot: [.certificates, .infrastructure, .email, .connections]
        case .investigate, .learn: [.email, .certificates, .infrastructure, .connections]
        case .research: [.infrastructure, .connections, .certificates, .email]
        }
    }

    var demoIntroduction: LocalizedStringResource {
        switch self {
        case .troubleshoot: "Start with example.com to see how certificate, network, and email checks can help explain a website issue. Then use the same approach on your own domain."
        case .investigate: "Start with example.com to see which clues help you investigate an unfamiliar domain or sender. Compare basic results with the context paid tools add."
        case .research: "Start with example.com to explore its network provider, known subdomains, and other connections. See what paid tools add to a domain's footprint."
        case .learn: "Explore example.com one clue at a time. We'll explain what basic tools reveal and how paid tools help you dig deeper."
        }
    }

    func benefit(for topic: HostOnboardingTopic) -> LocalizedStringResource {
        switch (self, topic) {
        case (.troubleshoot, .security): "A browser warning can point to HTTPS configuration. Inspect certificate names and expiration to learn what to check on your own website."
        case (.troubleshoot, .infrastructure): "Before contacting support, identify the network provider and allocation behind a domain."
        case (.troubleshoot, .dns): "Mail problems can point to DNS setup. Inspect the mail servers and sender policy to understand which records to check."
        case (.troubleshoot, .connections): "A website can rely on several hostnames. Discover known subdomains to decide which services to check next."
        case (.investigate, .dns): "An unexpected sender deserves a closer look. Check the domain's mail servers and sender policy for clues."
        case (.investigate, .security): "A padlock alone does not establish trust. Inspect the certificate's names, issuer, and expiration for more context."
        case (.investigate, .infrastructure): "Learn which network provides the infrastructure behind an unfamiliar domain."
        case (.investigate, .connections): "Explore known subdomains to build context around a domain you're investigating."
        case (.research, .infrastructure): "Go beyond an IP address to identify the network allocation and infrastructure provider."
        case (.research, .connections): "Discover known subdomains to map more of a domain's footprint."
        case (.research, .security): "Inspect certificate names, issuer, and expiration to understand how the domain uses HTTPS."
        case (.research, .dns): "Mail servers and sender policies reveal another part of a domain's setup."
        case (.learn, _): topic.benefit
        }
    }

    var personalTitle: LocalizedStringResource {
        switch self {
        case .troubleshoot: "Diagnose your own domain"
        case .investigate: "Investigate a domain you care about"
        case .research: "Build a fuller domain picture"
        case .learn: "Keep exploring with your own domain"
        }
    }

    var personalMessage: LocalizedStringResource {
        switch self {
        case .troubleshoot: "Use certificate, network, and email details to investigate an issue on your own domain. Add credits or subscribe to use paid tools, then review the estimate before Lookup."
        case .investigate: "Bring more context to your next domain or email investigation. Add credits or subscribe for email policies, certificate details, network information, and known subdomains."
        case .research: "Build on basic registration and address data with network allocations, known subdomains, certificates, and email policies. Add credits or subscribe to research your own domains."
        case .learn: "Try these investigations on a domain you care about. Add credits or subscribe to explore beyond basic results, and review the estimate before each lookup."
        }
    }
}

enum HostOnboardingTopic: String, CaseIterable, Identifiable {
    case dns, security, infrastructure, connections
    var id: Self { self }

    var question: LocalizedStringResource {
        switch self {
        case .dns: "Would you trust an email from this domain?"
        case .security: "What can HTTPS tell you?"
        case .infrastructure: "Who provides the infrastructure?"
        case .connections: "What else exists under this domain?"
        }
    }

    var benefit: LocalizedStringResource {
        switch self {
        case .dns: "An IP address shows where a domain resolves. Reveal its mail servers and sender policy to investigate how it uses email."
        case .security: "A DNS filtering result is one security signal. Reveal the certificate to inspect its hostnames, issuer, and expiration."
        case .infrastructure: "An IP address is a starting point. Reveal its network allocation to learn about the organization providing the infrastructure."
        case .connections: "Registration describes the main domain. Reveal known subdomains to explore more of its footprint."
        }
    }

    var revealTitle: LocalizedStringResource {
        switch self {
        case .dns: "Reveal Email Policies"
        case .security: "Reveal Certificate Details"
        case .infrastructure: "Reveal Network Details"
        case .connections: "Reveal Known Subdomains"
        }
    }

    var takeaway: LocalizedStringResource {
        switch self {
        case .dns: "MX records describe incoming mail. An SPF policy describes authorized senders. Use these checks to investigate an unexpected sender or review your own email setup."
        case .security: "Check certificate coverage and expiration on your own domains. A valid certificate does not establish that a website is trustworthy."
        case .infrastructure: "Network allocation can identify a shared provider. It does not establish who owns the website or the physical location of its servers."
        case .connections: "Known subdomains can help you find services to investigate. Discovery results can be incomplete or historical; they do not establish that a service is currently reachable."
        }
    }
}

struct HostOnboardingFact: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let value: String
}

struct HostOnboardingQuerySnapshot: Sendable {
    let facts: [HostOnboardingFact]
    let source: String
    let checkedAt: Date
}

enum HostOnboardingQueryState {
    case idle, loading, unavailable
    case loaded(HostOnboardingQuerySnapshot)
}

/// Uses isolated models and the existing zero-credit example-query path.
@MainActor @Observable
final class HostOnboardingFlow {
    typealias Lookup = @MainActor @Sendable (URL, HostOnboardingTopic, Bool) async throws -> HostOnboardingQuerySnapshot

    private struct Comparison: Hashable {
        let input: String
        let topic: HostOnboardingTopic
    }

    var goal: HostOnboardingGoal? {
        didSet { defaults?.set(goal?.rawValue, forKey: HostOnboardingPreferences.goalKey) }
    }

    var step: HostOnboardingStep = .welcome {
        didSet {
            guard step != oldValue else { return }
            didNavigate()
            previewsPaidData = false
            invalidateComparison()
        }
    }

    /// Identifies a visit, even when the reader leaves and returns to the same page.
    @ObservationIgnored private(set) var navigationID = UUID()

    func didNavigate() {
        navigationID = UUID()
    }

    var topic: HostOnboardingTopic { step.topic ?? .dns }

    var exampleInput = CachedLookupPolicy.exampleInput {
        didSet { if exampleInput != oldValue { invalidateComparison() } }
    }

    var previewsPaidData = false
    private(set) var freeResult: HostOnboardingQueryState = .idle
    private(set) var paidResult: HostOnboardingQueryState = .idle
    private(set) var availableTools = [HostSectionModel]()
    private var reloadGeneration = 0
    @ObservationIgnored private let lookup: Lookup?
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var latestRequestID: UUID?
    @ObservationIgnored private var comparisons = [Comparison: (free: HostOnboardingQuerySnapshot, paid: HostOnboardingQuerySnapshot)]()

    init(defaults: UserDefaults? = nil, lookup: Lookup? = nil) {
        self.defaults = defaults
        self.lookup = lookup
        goal = defaults?.string(forKey: HostOnboardingPreferences.goalKey).flatMap(HostOnboardingGoal.init(rawValue:))
    }

    var steps: [HostOnboardingStep] {
        [.welcome, .explore] + (goal ?? .learn).investigations + [.personalize]
    }

    var stepNumber: Int { (steps.firstIndex(of: step) ?? 0) + 1 }
    var nextStep: HostOnboardingStep? { steps.dropFirst(stepNumber).first }

    var comparisonTaskID: String { "\(exampleInput)|\(topic.rawValue)|\(reloadGeneration)" }

    /// Refresh the comparisons even if the reader has moved on. Only the original
    /// page can advance or ask to show the results in PiP.
    @discardableResult
    func completeDemoLookup(url address: URL, hasResults: Bool, from origin: UUID) -> Bool {
        guard CachedLookupPolicy.target(for: address) != nil else { return false }
        clearComparisons()
        guard origin == navigationID else { return false }
        if !hasResults {
            if step.topic != nil { step = .explore }
        } else if step == .explore, let nextStep {
            step = nextStep
        }
        return true
    }

    func advance(reusingExampleResults: Bool = false) {
        guard step != .explore || reusingExampleResults, let next = nextStep else { return }
        step = next
    }

    func goBack() {
        guard let index = steps.firstIndex(of: step), index > 0 else { return }
        step = steps[index - 1]
    }

    func prepareTools() {
        guard availableTools.isEmpty else { return }
        availableTools = HostSectionModel.availableModels()
    }

    func retryComparison() {
        comparisons[Comparison(input: exampleInput, topic: topic)] = nil
        reloadComparison()
    }

    /// Back can reuse comparisons until a new demo starts or the guide closes.
    func clearComparisons() {
        comparisons.removeAll()
        reloadComparison()
    }

    private func reloadComparison() {
        invalidateComparison()
        reloadGeneration += 1
    }

    private func invalidateComparison() {
        latestRequestID = nil
        freeResult = .idle
        paidResult = .idle
    }

    func loadComparison() async {
        let comparison = Comparison(input: exampleInput, topic: topic)
        let requestID = UUID()
        latestRequestID = requestID
        guard let url = CachedLookupPolicy.inputURL(comparison.input),
              let target = CachedLookupPolicy.target(for: url) else {
            freeResult = .unavailable
            paidResult = .unavailable
            return
        }
        // Reuse a recent comparison when going Back.
        if let cached = comparisons[comparison],
           Date.now.timeIntervalSince(min(cached.free.checkedAt, cached.paid.checkedAt)) < 300 {
            freeResult = .loaded(cached.free)
            paidResult = .loaded(cached.paid)
            return
        }
        freeResult = .loading
        paidResult = .loading
        async let free: Void = loadSide(url: target, topic: comparison.topic, paid: false, requestID: requestID)
        async let paid: Void = loadSide(url: target, topic: comparison.topic, paid: true, requestID: requestID)
        _ = await (free, paid)
        guard !Task.isCancelled, latestRequestID == requestID,
              case let .loaded(freeSnapshot) = freeResult,
              case let .loaded(paidSnapshot) = paidResult else { return }
        comparisons[comparison] = (freeSnapshot, paidSnapshot)
    }

    private func loadSide(url: URL, topic: HostOnboardingTopic, paid: Bool, requestID: UUID) async {
        let result: HostOnboardingQueryState
        do {
            let snapshot: HostOnboardingQuerySnapshot
            if let lookup {
                snapshot = try await lookup(url, topic, paid)
            } else {
                snapshot = try await Self.queryExample(url: url, topic: topic, paid: paid)
            }
            result = .loaded(snapshot)
        } catch {
            result = .unavailable
        }
        guard !Task.isCancelled, latestRequestID == requestID else { return }
        if paid { paidResult = result } else { freeResult = result }
    }

    static func queryExample(url: URL, topic: HostOnboardingTopic, paid: Bool) async throws -> HostOnboardingQuerySnapshot {
        // Reject every non-example URL before constructing or dispatching a lookup.
        guard let target = CachedLookupPolicy.target(for: url) else { throw CachedLookupPolicy.unavailable }
        let model: HostSectionModel = switch (topic, paid) {
        case (.dns, false): LocalDnsModel()
        case (.dns, true): WhoisXmlDnsSectionModel()
        case (.security, false): CloudflareFamilyDNSSectionModel()
        case (.security, true): WhoisXMLLookupSectionModel(api: .sslCertificates)
        case (.infrastructure, false): LocalDnsModel()
        case (.infrastructure, true): WhoisXMLLookupSectionModel(api: .ipNetblocks)
        case (.connections, false): FreeWhoisSectionModel()
        case (.connections, true): WhoisXMLLookupSectionModel(api: .discovery)
        }
        guard let tool = model.service.hostTool else { throw CachedLookupPolicy.unavailable }
        let configuration = HostToolPreferences().configuration(for: tool)
        guard CachedLookupPolicy.target(for: target, configuration: configuration) != nil,
              model.creditCost(for: target, configuration: configuration) == 0 else { throw CachedLookupPolicy.unavailable }
        model.querySettings = configuration
        let data = try await model.query(url: target)
        try Task.checkCancellation()
        let selected = try paid ? paidFacts(in: data, topic: topic) : Array(facts(in: model.content).prefix(3))
        return HostOnboardingQuerySnapshot(facts: Array(selected.prefix(3)), source: model.title + " · " + model.sourceName, checkedAt: .now)
    }

    /// Select story-relevant provider fields rather than audit metadata or certificate-chain records.
    static func paidFacts(in data: Data, topic: HostOnboardingTopic) throws -> [HostOnboardingFact] {
        if topic == .dns {
            let records = try JSONDecoder().decode([DNSRecords].self, from: data)
            let mailServers = records.filter { $0.dnsType.uppercased() == "MX" }.compactMap(\.host)
            let policies = records.flatMap { $0.strings ?? [] }.filter { $0.hasPrefix("v=spf1") }
            let mailSummary = mailServers == ["."] ? String(localized: "Accepts no email (null MX: 0 .)") : mailServers.joined(separator: "\n")
            let policySummary = policies == ["v=spf1 -all"] ? String(localized: "No authorized senders (v=spf1 -all)") : policies.joined(separator: "\n")
            return [
                fact("mx", title: "Mail Servers (MX)", value: mailSummary),
                fact("spf", title: "Sender Policy (SPF)", value: policySummary),
            ].compactMap { $0 }
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw DataFeedError.parse }
        switch topic {
        case .security:
            let certificates = object["certificates"] as? [[String: Any]] ?? []
            guard let certificate = certificates.first(where: { $0["chainHierarchy"] as? String == "end-user" }) ?? certificates.first else { return [] }
            let subject = certificate["subject"] as? [String: Any]
            let issuer = certificate["issuer"] as? [String: Any]
            let extensions = certificate["extensions"] as? [String: Any]
            let alternatives = extensions?["subjectAlternativeNames"] as? [String: Any]
            let names = (alternatives?["dnsNames"] as? [String])?.filter { !$0.isEmpty } ?? []
            return [
                fact("names", title: "Certificate Names", value: names.isEmpty ? subject?["commonName"] as? String : names.joined(separator: "\n")),
                fact("issuer", title: "Issued By", value: issuer?["commonName"] as? String ?? issuer?["organization"] as? String),
                fact("expires", title: "Certificate Expires", value: certificate["validTo"] as? String),
            ].compactMap { $0 }
        case .infrastructure:
            let result = object["result"] as? [String: Any]
            guard let network = (result?["inetnums"] as? [[String: Any]])?.first else { return [] }
            let allocation = network["as"] as? [String: Any]
            return [
                fact("network", title: "Network Name", value: network["netname"] as? String),
                fact("range", title: "Allocated IP Range", value: network["inetnum"] as? String),
                fact("provider", title: "Network Provider", value: allocation?["name"] as? String),
            ].compactMap { $0 }
        case .connections:
            guard let domains = object["domainsList"] as? [String] else { return [] }
            var seen = Set<String>()
            let subdomains = domains.filter {
                let hostname = $0.lowercased()
                return hostname.hasSuffix("." + CachedLookupPolicy.exampleInput) && seen.insert(hostname).inserted
            }
            return Array(subdomains.prefix(3)).enumerated().map {
                HostOnboardingFact(id: "domain-\($0.offset)", title: String(localized: "Discovered Hostname"), value: $0.element)
            }
        case .dns: return []
        }
    }

    private static func fact(_ id: String, title: LocalizedStringResource, value: String?) -> HostOnboardingFact? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return HostOnboardingFact(id: id, title: String(localized: title), value: value)
    }

    func allToolsEstimate(preferences: HostToolPreferences, overrides: HostToolPreferences) -> Int? {
        guard !availableTools.isEmpty else { return nil }
        var defaults = preferences
        var requests = overrides
        defaults.includeAllTools()
        requests.includeAllTools()
        // Estimate paid usage independently of the free example URL.
        return availableTools.reduce(0) { total, model in
            let configuration = model.service.hostTool.map { requests.configuration(for: $0, inheriting: defaults) }
            return total + model.creditCost(for: nil, configuration: configuration)
        }
    }

    private static func facts(in rows: [CopyCellType], path: String = "") -> [HostOnboardingFact] {
        rows.enumerated().flatMap { index, row -> [HostOnboardingFact] in
            let id = "\(path)/\(index)"
            switch row {
            case let .row(title, value, _):
                return [HostOnboardingFact(id: id, title: title, value: value)]
            case let .content(value, _):
                return [HostOnboardingFact(id: id, title: String(localized: "Domain"), value: value)]
            case let .multiple(title, children):
                return facts(in: children, path: id).map {
                    HostOnboardingFact(id: $0.id, title: title + " · " + $0.title, value: $0.value)
                }
            default: return []
            }
        }
    }
}

/// A goal, a manual demo, four investigations, and tools for the user's domain.
struct HostStartView: View {
    @Bindable var flow: HostOnboardingFlow
    var usesOnlyFreeTools = false
    var creditBalance: Int?
    var estimatedPaidCost: Int?
    var hasSubscription = false
    var isQuerying = false
    var hasExampleResults = false
    var enablePaidTools: () -> Void = {}
    var viewPlans: () -> Void = {}
    var focusDomain: () -> Void = {}
    var continueWithFreeTools: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch flow.step {
            case .welcome:
                HostWelcomeStep(flow: flow)
            case .explore:
                HostExploreStep(flow: flow, hasExampleResults: hasExampleResults)
            case .email, .certificates, .infrastructure, .connections:
                HostCompareStep(flow: flow)
                Button {
                    flow.advance()
                } label: {
                    Label {
                        Text(flow.nextStep == .personalize ? LocalizedStringResource("Check My Domain") : LocalizedStringResource("Next Investigation"))
                    } icon: { Image(systemName: "arrow.right") }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("host-onboarding-next")
            case .personalize:
                HostPersonalizeStep(goal: flow.goal, usesOnlyFreeTools: usesOnlyFreeTools, creditBalance: creditBalance,
                                    estimatedPaidCost: estimatedPaidCost, hasSubscription: hasSubscription,
                                    isQuerying: isQuerying, enablePaidTools: enablePaidTools,
                                    viewPlans: viewPlans, focusDomain: focusDomain,
                                    continueWithFreeTools: continueWithFreeTools)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: 480, alignment: .leading)
        .frame(maxWidth: .infinity)
        .task { flow.prepareTools() }
    }
}

struct HostOnboardingProgress: View {
    let step: HostOnboardingStep
    let steps: [HostOnboardingStep]
    let goBack: () -> Void
    let skip: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSkipConfirmation = false

    var body: some View {
        let stepNumber = (steps.firstIndex(of: step) ?? 0) + 1
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    // Animate the slot's width so the same step label slides beside Back.
                    ZStack {
                        if step != .welcome {
                            Button("Back", systemImage: "chevron.left", action: goBack)
                                .labelStyle(.iconOnly)
                                .font(.title2)
                                .frame(minWidth: 44, minHeight: 44)
                                .accessibilityIdentifier("host-onboarding-back")
                                .transition(.opacity)
                        }
                    }
                    .frame(width: step == .welcome ? 0 : 44, height: 44, alignment: .leading)
                    .padding(.trailing, step == .welcome ? 0 : 4)

                    Text("Step \(stepNumber) of \(steps.count)")
                        .font(.subheadline.bold())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.identity)
                        .accessibilityIdentifier("host-onboarding-progress")
                }

                Spacer(minLength: 0)

                if step != .welcome {
                    Button("Skip Guide") { showSkipConfirmation = true }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("host-onboarding-skip")
                        .confirmationDialog("Skip the guide?", isPresented: $showSkipConfirmation, titleVisibility: .visible) {
                            Button("Skip Guide", action: skip)
                            Button("Continue Guide", role: .cancel) {}
                        } message: {
                            Text("You can reopen the full guide anytime in Settings → Host → Show Onboarding Again.")
                        }
                        .transition(.opacity)
                }
            }
            .frame(minHeight: 44)

            HStack(spacing: 8) {
                ForEach(steps, id: \.self) { item in
                    Capsule().fill(steps.prefix(stepNumber).contains(item) ? Color.accentColor : Color.secondary.opacity(0.15))
                        .frame(height: 4)
                }
            }
            .accessibilityHidden(true)
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("host-onboarding-header")
        .animation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.88), value: step == .welcome)
    }
}

private struct HostWelcomeStep: View {
    @Bindable var flow: HostOnboardingFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("What brings you here?")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("host-start-title")
            Text("Choose your main goal. We’ll tailor the demo to you.")
                .foregroundStyle(.secondary)
            VStack(spacing: 10) {
                ForEach(HostOnboardingGoal.allCases) { goal in
                    HostOnboardingGoalButton(goal: goal, isSelected: flow.goal == goal) { flow.goal = goal }
                }
            }
        }
    }
}

struct HostWelcomeActions: View {
    @Bindable var flow: HostOnboardingFlow
    let transitionNamespace: Namespace.ID
    let continueGuide: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 4) {
            Button(action: continueGuide) {
                Label("Continue", systemImage: "arrow.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .glassEffectID("host-primary-action", in: transitionNamespace)
            .glassEffectTransition(reduceMotion ? .materialize : .identity)
            .matchedGeometryEffect(id: "host-primary-action-frame", in: transitionNamespace,
                                   properties: reduceMotion ? [] : .frame)
            .disabled(flow.goal == nil)
            .accessibilityIdentifier("host-onboarding-goal-continue")
            Button("Just show me around") {
                flow.goal = nil
                continueGuide()
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("host-onboarding-goal-skip")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }
}

private struct HostOnboardingGoalButton: View {
    let goal: HostOnboardingGoal
    let isSelected: Bool
    let select: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: select) {
            HStack(alignment: .top, spacing: 14) {
                if !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: goal.icon)
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .frame(width: 28)
                        .frame(minHeight: 28)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(goal.title).font(.headline).foregroundStyle(.primary)
                    Text(goal.detail).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.4))
                    .font(.title3)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .background(isSelected ? Color.accentColor.opacity(0.08) : Color(uiColor: .secondarySystemGroupedBackground),
                        in: .rect(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("host-onboarding-goal-\(goal.rawValue)")
    }
}

private struct HostExploreStep: View {
    let flow: HostOnboardingFlow
    let hasExampleResults: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("A Case Study")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("host-start-title")
                Text(verbatim: CachedLookupPolicy.exampleInput)
                    .font(.title3.monospaced().weight(.medium))
                    .foregroundStyle(.tint)
                    .accessibilityIdentifier("host-onboarding-demo-domain")
            }
            if hasExampleResults, let next = flow.nextStep {
                let continueLabel = Text("Continue to \(Text(next.title))")
                Label {
                    Text("Demo results ready")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Button {
                    flow.advance(reusingExampleResults: hasExampleResults)
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            continueLabel
                            Image(systemName: "arrow.right")
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        Text("Continue")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityLabel(continueLabel)
                .accessibilityIdentifier("host-onboarding-next")
            } else {
                let introduction: LocalizedStringResource = flow.goal?.demoIntroduction ?? """
                Start with example.com to see how Host works. Then compare basic results with \
                the extra intelligence paid tools provide.
                """
                Text(introduction)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("host-onboarding-demo-introduction")
            }
            Text("This demo costs no credits. Hosted results use a shared cache up to 90 days old. Paid lookups for your own domain use credits.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Divider()
            HostHowItWorks(hasExampleResults: hasExampleResults)
        }
        .padding(.bottom, 16)
    }
}

enum HostDemoLookupElement: Hashable {
    case button, bar
}

struct HostDemoLookupBounds: PreferenceKey {
    static var defaultValue: [HostDemoLookupElement: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [HostDemoLookupElement: Anchor<CGRect>],
                       nextValue: () -> [HostDemoLookupElement: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

/// Resolve both anchors outside the scroll view so the tip always meets the real Lookup button.
struct HostDemoLookupPrompt: View {
    static let height: CGFloat = 64
    let buttonFrame: CGRect
    let barFrame: CGRect
    let containerSize: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPresented = false
    @State private var arrowProgress: CGFloat = 0
    private let stickerEdge = Color(uiColor: .systemBackground)

    var body: some View {
        let direction: CGFloat = buttonFrame.midX >= containerSize.width / 2 ? 1 : -1
        let tip = CGPoint(x: buttonFrame.midX, y: buttonFrame.minY - 6)
        let start = CGPoint(x: tip.x - direction * 104, y: barFrame.minY - Self.height / 2)
        let captionWidth = max(0, (direction > 0 ? start.x : containerSize.width - start.x) - 24)
        let captionX = start.x - direction * (captionWidth / 2 + 8)
        let tailAlignment: Alignment = direction > 0 ? .trailing : .leading
        let tailAnchor: UnitPoint = direction > 0 ? .trailing : .leading
        let arrow = HostDemoLookupArrow(start: start, tip: tip, direction: direction)

        ZStack(alignment: .topLeading) {
            arrow.trim(from: 0, to: arrowProgress)
                .stroke(.background, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                .accessibilityHidden(true)
            arrow.trim(from: 0, to: arrowProgress)
                .stroke(.tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                .accessibilityHidden(true)
            if captionWidth > 0 {
                Text("Query for insights")
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .font(.system(.headline, design: .rounded, weight: .heavy))
                    .foregroundStyle(.tint)
                    .multilineTextAlignment(.center)
                    // Outline the lettering itself, like the white edge of the drawn arrow.
                    .shadow(color: stickerEdge, radius: 0, x: 2)
                    .shadow(color: stickerEdge, radius: 0, x: -2)
                    .shadow(color: stickerEdge, radius: 0, y: 2)
                    .shadow(color: stickerEdge, radius: 0, y: -2)
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
                    .padding(.vertical, 8)
                    .frame(width: captionWidth, alignment: tailAlignment)
                    .scaleEffect(reduceMotion || isPresented ? 1 : 0.9, anchor: tailAnchor)
                    .rotationEffect(.degrees(-4 * direction), anchor: tailAnchor)
                    .position(x: captionX, y: start.y)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityLabel("Tap Lookup to run the free example.com demo and continue.")
                    .accessibilityIdentifier("host-onboarding-query-instruction")
            }
        }
        .opacity(isPresented ? 1 : 0)
        .task {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.36, dampingFraction: 0.72)) {
                isPresented = true
            }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4).delay(0.08)) {
                arrowProgress = 1
            }
        }
    }
}

private struct HostDemoLookupArrow: Shape {
    let start: CGPoint
    let tip: CGPoint
    let direction: CGFloat

    func path(in _: CGRect) -> Path {
        let height = max(24, tip.y - start.y)
        let lastControl = CGPoint(x: tip.x + direction * 10, y: tip.y - 24)
        let dx = tip.x - lastControl.x
        let dy = tip.y - lastControl.y
        let length = hypot(dx, dy)
        let base = CGPoint(x: tip.x - dx / length * 15, y: tip.y - dy / length * 15)
        return Path { path in
            path.move(to: start)
            path.addCurve(to: CGPoint(x: tip.x - direction * 28, y: tip.y - height * 0.46),
                          control1: CGPoint(x: tip.x + direction * 16, y: start.y - 12),
                          control2: CGPoint(x: tip.x - direction * 95, y: tip.y - height * 0.18))
            path.addCurve(to: tip,
                          control1: CGPoint(x: tip.x + direction * 8, y: tip.y - height * 0.7),
                          control2: lastControl)
            path.move(to: CGPoint(x: base.x - dy / length * 8, y: base.y + dx / length * 8))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: base.x + dy / length * 8, y: base.y - dx / length * 8))
        }
    }
}

private struct HostCompareStep: View {
    @Bindable var flow: HostOnboardingFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(flow.topic.question)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("host-start-title")
            Text("Demo: \(CachedLookupPolicy.exampleInput)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("host-onboarding-example")
            Text(flow.goal?.benefit(for: flow.topic) ?? flow.topic.benefit)
                .font(.subheadline)
                .accessibilityIdentifier("host-onboarding-investigation-benefit")
            Text(flow.previewsPaidData
                ? "These extra fields come from paid tools. They’re included at no cost for this example.com demo."
                : "Start with the basic result, then reveal what the paid tool adds to this investigation.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Toggle(isOn: $flow.previewsPaidData) { Text(flow.topic.revealTitle) }
                .accessibilityIdentifier("host-onboarding-preview-paid")
            if flow.previewsPaidData {
                HostQueryComparisonCard(title: "Added by paid tools", input: flow.exampleInput,
                                        result: flow.paidResult, isPaid: true, retry: flow.retryComparison)
            } else {
                HostQueryComparisonCard(title: "Free tools", input: flow.exampleInput,
                                        result: flow.freeResult, isPaid: false, retry: flow.retryComparison)
            }
            if flow.previewsPaidData, case .loaded = flow.paidResult {
                Text(flow.topic.takeaway)
                    .font(.subheadline)
                    .accessibilityIdentifier("host-onboarding-takeaway")
            }
            Text("Real results for example.com. Hosted data uses a shared cache up to 90 days old. This example costs no credits and keeps your tool selection unchanged.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .task(id: flow.comparisonTaskID) { await flow.loadComparison() }
    }
}

private struct HostQueryComparisonCard: View {
    let title: LocalizedStringResource
    let input: String
    let result: HostOnboardingQueryState
    let isPaid: Bool
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label { Text(title) } icon: { Image(systemName: isPaid ? "sparkles" : "leaf") }
                .font(.headline)
                .foregroundStyle(.tint)
            Text(input).font(.subheadline.bold())
                .accessibilityIdentifier("host-onboarding-query-domain")
            switch result {
            case .idle, .loading:
                ProgressView("Loading query…")
                    .accessibilityIdentifier("host-onboarding-query-loading")
            case .unavailable:
                Text("This query is unavailable. Try again.")
                    .font(.subheadline)
                    .accessibilityIdentifier("host-onboarding-query-unavailable")
                Button("Retry", systemImage: "arrow.clockwise", action: retry)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("host-onboarding-query-retry")
            case let .loaded(snapshot):
                Text(snapshot.source).font(.caption).foregroundStyle(.secondary)
                if snapshot.facts.isEmpty {
                    Text("No matching records were returned for this investigation. Results vary by domain and provider.")
                        .font(.subheadline)
                        .accessibilityIdentifier("host-onboarding-query-empty")
                }
                ForEach(snapshot.facts) { fact in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(fact.title).font(.caption).foregroundStyle(.secondary)
                        Text(fact.value).font(.subheadline).lineLimit(3).textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("Checked \(snapshot.checkedAt, format: .dateTime.hour().minute())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("host-onboarding-query-checked")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isPaid ? Color.accentColor.opacity(0.06) : Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
    }
}

private struct HostPersonalizeStep: View {
    let goal: HostOnboardingGoal?
    let usesOnlyFreeTools: Bool
    let creditBalance: Int?
    let estimatedPaidCost: Int?
    let hasSubscription: Bool
    let isQuerying: Bool
    let enablePaidTools: () -> Void
    let viewPlans: () -> Void
    let focusDomain: () -> Void
    let continueWithFreeTools: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(goal?.personalTitle ?? LocalizedStringResource("Get answers for your domain"))
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("host-start-title")
            Text(goal?.personalMessage ?? LocalizedStringResource("Use the extra checks on a host you care about. Choose your tools, then review the estimate beside Lookup."))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("host-onboarding-personal-message")
            HostPaidToolsOffer(usesOnlyFreeTools: usesOnlyFreeTools, creditBalance: creditBalance,
                               isQuerying: isQuerying, enablePaidTools: enablePaidTools, viewPlans: viewPlans,
                               estimatedCost: estimatedPaidCost, hasSubscription: hasSubscription, showsBenefits: false)
            Button("Enter My Domain", systemImage: "text.cursor", action: focusDomain)
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("host-onboarding-enter-domain")
            Button("Use Basic Tools Only", systemImage: "leaf", action: continueWithFreeTools)
                .frame(minHeight: 44)
                .disabled(isQuerying)
                .accessibilityIdentifier("host-onboarding-continue-free")
            Text("Basic tools cover addresses, registration, URL details, and DNS filtering. Use credits to investigate email policies, certificates, network infrastructure, and known subdomains on your own domain.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

struct HostFreeExampleButton: View {
    let selectExample: (String) -> Void

    var body: some View {
        Button {
            selectExample(CachedLookupPolicy.exampleInput)
        } label: {
            Label("Try example.com for Free", systemImage: "globe")
        }
        .frame(minHeight: 44)
        .accessibilityLabel("Try example.com for Free")
        .accessibilityIdentifier("host-use-example")
        .accessibilityHint("Run example.com with standard tool options at no credit cost")
    }
}

enum HostOnboardingPin: Equatable {
    case top, bottom

    var title: LocalizedStringResource {
        switch self {
        case .top: "Pinned to Top"
        case .bottom: "Pinned to Bottom"
        }
    }
}

/// Drags independently of the results and snaps inside the navigation and query bars.
struct HostOnboardingOverlay: View {
    @Binding var pinnedEdge: HostOnboardingPin
    @Binding var cardHeight: CGFloat
    let columnWidth: CGFloat
    let transitionNamespace: Namespace.ID
    let flow: HostOnboardingFlow
    let usesOnlyFreeTools: Bool
    let hasExampleResults: Bool
    let isQuerying: Bool
    let selectExample: (String) -> Void
    let enterDomain: () -> Void
    let expand: () -> Void
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            // Host's layout already ends inside its navigation and lookup bars.
            let availableHeight = max(0, geometry.size.height - 16)

            HostOnboardingCompanion(pinnedEdge: $pinnedEdge, flow: flow,
                                    usesOnlyFreeTools: usesOnlyFreeTools,
                                    hasExampleResults: hasExampleResults,
                                    compactControls: availableHeight < 360,
                                    isQuerying: isQuerying, selectExample: selectExample, enterDomain: enterDomain,
                                    expand: expand, finish: finish)
                .frame(maxWidth: columnWidth > 0 ? columnWidth : 380, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                .matchedGeometryEffect(id: "host-onboarding", in: transitionNamespace,
                                       properties: reduceMotion ? [] : .frame)
                .modifier(HostOnboardingDragPosition(pinnedEdge: $pinnedEdge,
                                                     travel: max(0, availableHeight - cardHeight)))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }
}

/// Keep per-frame drag updates local to positioning, without rebuilding the guide's controls.
private struct HostOnboardingDragPosition: ViewModifier {
    @Binding var pinnedEdge: HostOnboardingPin
    let travel: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isDragging = false
    @State private var dragTranslation: CGFloat = 0

    func body(content: Content) -> some View {
        let restingOffset = pinnedEdge == .top ? 0 : travel
        let offset = min(max(restingOffset + dragTranslation, 0), travel)

        content
            .contentShape(.rect)
            .highPriorityGesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($isDragging) { _, isDragging, _ in isDragging = true }
                    .onChanged { value in
                        var transaction = Transaction(animation: nil)
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { dragTranslation = value.translation.height }
                    }
                    .onEnded { value in
                        let projectedOffset = restingOffset + value.predictedEndTranslation.height
                        // Reset the live offset in the same transaction as the pin, including same-edge drops.
                        withAnimation(snapAnimation) {
                            pinnedEdge = projectedOffset < travel / 2 ? .top : .bottom
                            dragTranslation = 0
                        }
                    }
            )
            .offset(y: offset - restingOffset)
            // Alignment places the card correctly on its first frame, before it is measured.
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: pinnedEdge == .top ? .topTrailing : .bottomTrailing)
            .animation(snapAnimation, value: pinnedEdge)
            .onChange(of: isDragging) { _, isDragging in
                // Cancelled gestures do not call onEnded.
                if !isDragging, dragTranslation != 0 {
                    withAnimation(snapAnimation) { dragTranslation = 0 }
                }
            }
    }

    private var snapAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)
    }
}

/// Keeps the next onboarding step available while exploring and comparing results.
struct HostOnboardingCompanion: View {
    @Binding var pinnedEdge: HostOnboardingPin
    let flow: HostOnboardingFlow
    let usesOnlyFreeTools: Bool
    let hasExampleResults: Bool
    var compactControls = false
    let isQuerying: Bool
    let selectExample: (String) -> Void
    let enterDomain: () -> Void
    let expand: () -> Void
    let finish: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showCloseConfirmation = false

    private var usesCompactControls: Bool { compactControls || dynamicTypeSize.isAccessibilitySize }
    private var step: HostOnboardingStep { flow.step }
    private var showsExample: Bool { !isQuerying && !hasExampleResults && step != .welcome && step != .personalize }
    private var showsDetails: Bool { step != .personalize || usesOnlyFreeTools }

    private var message: LocalizedStringResource {
        switch step {
        case .welcome: "Tell us what brings you here so we can tailor your guide."
        case .explore where isQuerying: "Waiting for lookup results…"
        case .explore: hasExampleResults ? "Explore the results for example.com." : "Run the free example.com lookup to start the case study."
        default: step.topic?.question ?? "Review your tools and credit estimate before Lookup."
        }
    }

    private var detailsTitle: LocalizedStringResource {
        switch step {
        case .welcome: "Personalize My Guide"
        case .explore: "View Case Study"
        case .personalize: "Review Paid Tools"
        default: "Compare Free & Paid"
        }
    }

    private var actionLayout: AnyLayout {
        usesCompactControls ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                if step != .welcome {
                    Button(action: flow.goBack) {
                        Image(systemName: "chevron.backward")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Previous page")
                    .accessibilityIdentifier("host-companion-back")
                }

                Button(action: expand) {
                    VStack(spacing: 2) {
                        Text("Step \(flow.stepNumber) of \(flow.steps.count)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                        Text(step.title)
                            .font(.headline)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Host Guide, \(Text(step.title)), step \(flow.stepNumber) of \(flow.steps.count)"))
                .accessibilityValue(Text(pinnedEdge.title))
                .accessibilityHint("Expand the full onboarding, or drag to pin it to the top or bottom")
                .accessibilityIdentifier("host-companion-guide")
                .accessibilityAction(named: Text("Pin to Top")) { pinnedEdge = .top }
                .accessibilityAction(named: Text("Pin to Bottom")) { pinnedEdge = .bottom }
                .contextMenu {
                    Button("Pin to Top", systemImage: "arrow.up.to.line") { pinnedEdge = .top }
                    Button("Pin to Bottom", systemImage: "arrow.down.to.line") { pinnedEdge = .bottom }
                }

                if let next = flow.nextStep, step != .explore || hasExampleResults {
                    Button {
                        if next == .personalize {
                            enterDomain()
                        } else {
                            flow.advance(reusingExampleResults: hasExampleResults)
                        }
                    } label: {
                        Image(systemName: "chevron.forward")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Next page")
                    .accessibilityHint(Text(next.title))
                    .accessibilityIdentifier("host-companion-next")
                }

                Divider().frame(height: 22).padding(.horizontal, 4)

                Button(action: expand) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 20, weight: .semibold))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Expand Onboarding")
                .accessibilityIdentifier("host-expand-onboarding")

                Button { showCloseConfirmation = true } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 20, weight: .semibold))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Close Guide")
                .accessibilityIdentifier("host-finish-onboarding")
                .confirmationDialog("Close the guide?", isPresented: $showCloseConfirmation, titleVisibility: .visible) {
                    Button("Close Guide", action: finish)
                    Button("Continue Guide", role: .cancel) {}
                } message: {
                    Text("You can reopen the full guide anytime in Settings → Host → Show Onboarding Again.")
                }
            }
            .font(.system(size: 18, weight: .semibold))

            if !usesCompactControls {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            if showsDetails || showsExample {
                actionLayout {
                    if showsDetails {
                        Button(action: expand) {
                            Label {
                                Text(detailsTitle)
                            } icon: { Image(systemName: "sparkles") }
                        }
                        .buttonStyle(.borderedProminent)
                        .frame(minHeight: 44)
                        .accessibilityLabel(Text(detailsTitle))
                        .accessibilityIdentifier("host-companion-paid-tools")
                    }
                    if showsExample {
                        HostFreeExampleButton(selectExample: selectExample)
                            .buttonStyle(.bordered)
                            .accessibilityHint("Runs example.com for free. Repeat the demo to try every tool.")
                    }
                }
                .labelStyle(HostCompanionLabelStyle())
            }
        }
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(.quaternary, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}

private struct HostCompanionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        ViewThatFits(in: .horizontal) {
            Label(configuration)
                .labelStyle(.titleAndIcon)
                .fixedSize()
            configuration.icon.font(.system(size: 20, weight: .semibold))
        }
        .frame(maxWidth: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// Connects the data benefits to the existing, live-priced purchase screen.
struct HostPaidToolsOffer: View {
    let usesOnlyFreeTools: Bool
    let creditBalance: Int?
    let isQuerying: Bool
    let enablePaidTools: () -> Void
    let viewPlans: () -> Void
    var estimatedCost: Int?
    var hasSubscription = false
    var showsBenefits = true

    private var canUseExistingCredits: Bool {
        if estimatedCost == 0 { return true }
        guard let creditBalance else { return false }
        return creditBalance >= max(1, estimatedCost ?? 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(usesOnlyFreeTools ? "See what the basics miss" : "Get the full picture")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("host-paid-tools-offer")
            Text("Go deeper with paid host intelligence.")
                .foregroundStyle(.secondary)

            if let creditBalance, creditBalance > 0 {
                Text("You have \(creditBalance.formatted()) credits ready to use.")
                    .font(.subheadline.bold())
            }
            if !usesOnlyFreeTools {
                Label("Paid tools are enabled", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityIdentifier("host-paid-tools-enabled")
            }

            if let estimatedCost {
                Text("All tools on a non-example host: up to \(estimatedCost.formatted()) credits with your current options. Choose fewer tools to reduce the estimate.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("host-onboarding-paid-estimate")
            }

            HostPaidToolsOfferActions(usesOnlyFreeTools: usesOnlyFreeTools, canUseExistingCredits: canUseExistingCredits,
                                      hasSubscription: hasSubscription, enablePaidTools: enablePaidTools, viewPlans: viewPlans)
                .disabled(isQuerying)

            if usesOnlyFreeTools {
                Text("Already have credits or your own API keys? Enable paid tools now. You can also compare their free example snapshots without spending credits.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if showsBenefits {
                HostPaidToolBenefit(title: "Understand DNS and email", systemImage: "server.rack",
                                    detail: "Inspect full DNS records and mail-server configuration.")
                HostPaidToolBenefit(title: "Add security context", systemImage: "exclamationmark.shield",
                                    detail: "Review reputation and threat signals beyond basic DNS filtering.")
                HostPaidToolBenefit(title: "Connect related hosts", systemImage: "point.3.connected.trianglepath.dotted",
                                    detail: "Explore related domains, certificates, and network infrastructure.")
            }

            Text("One balance for all paid tools. Buy credits as needed or subscribe for regular credit grants. Credits do not expire. Results vary by host and provider.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .background(Color.accentColor.opacity(0.06), in: .rect(cornerRadius: 24))
    }
}

private struct HostPaidToolsOfferActions: View {
    let usesOnlyFreeTools: Bool
    let canUseExistingCredits: Bool
    let hasSubscription: Bool
    let enablePaidTools: () -> Void
    let viewPlans: () -> Void

    private var plansTitle: LocalizedStringResource {
        hasSubscription ? "Buy More Credits" : "Buy Credits or Subscribe"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if usesOnlyFreeTools, canUseExistingCredits {
                Button("Enable Paid Tools", systemImage: "sparkles", action: enablePaidTools)
                    .frame(minHeight: 44)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("host-enable-paid-tools")
                Button(action: viewPlans) {
                    Label { Text(plansTitle) } icon: { Image(systemName: "creditcard") }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("host-onboarding-plans")
            } else {
                Button(action: viewPlans) {
                    Label { Text(plansTitle) } icon: { Image(systemName: "creditcard") }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("host-onboarding-plans")
                if usesOnlyFreeTools {
                    Button("Enable Paid Tools", systemImage: "sparkles", action: enablePaidTools)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("host-enable-paid-tools")
                }
            }
        }
    }
}

private struct HostPaidToolBenefit: View {
    let title: LocalizedStringResource
    let systemImage: String
    let detail: LocalizedStringResource

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.tint)
        }
        .accessibilityElement(children: .combine)
    }
}

struct HostOnboardingPlansView: View {
    let lookupCost: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            UIViewControllerView(DataFeedSubscriptionTableViewController(lookupCost: lookupCost, onPurchase: { dismiss() }))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("close-host-onboarding-plans")
                    }
                }
        }
    }
}

private struct HostHowItWorks: View {
    let hasExampleResults: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("How Host Works")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("host-how-it-works-title")

            if !hasExampleResults {
                HostGuideStep(title: "Run the free demo", systemImage: "paperplane",
                              detail: "Tap Lookup to check example.com. Repeat to try all tools for free. Enter your domain on the last page.")
                    .accessibilityIdentifier("host-guide-run-demo")
            }
            HostGuideStep(title: "Review tools and credits", systemImage: "slider.horizontal.3",
                          detail: "On the last page, choose tools and check the cost for your domain.")
            HostGuideStep(title: "Explore and revisit", systemImage: "clock.arrow.circlepath",
                          detail: "Tap a tool’s heading to expand its results. Touch and hold the heading for copy, share, and focus. Open History to revisit saved lookups.")

            HostGuideStep(title: "Compare the free example", systemImage: "pip",
                          detail: "Use the arrows in the floating guide to jump between results. Drag the guide to the top or bottom, or expand it to compare free and paid data.")

            Text("Filter Tools changes which cards you see. Hidden tools still run. Use Manage Tools to disable tools you don’t need.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

private struct HostGuideStep: View {
    let title: LocalizedStringResource
    let systemImage: String
    let detail: LocalizedStringResource

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(detail)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Host start") {
    HostStartView(flow: HostOnboardingFlow())
        .padding()
        .background(Color(uiColor: .systemGroupedBackground))
}

/// Leads with the value of paid tools, then explains coverage and credit costs.
struct HostToolOnboardingView: View {
    let isQuerying: Bool
    let usesOnlyFreeTools: Bool
    let creditBalance: Int?
    var estimatedPaidCost: Int?
    var hasSubscription = false
    let selectTools: (_ freeOnly: Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showsPlans = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HostToolUpgradeOffer(usesOnlyFreeTools: usesOnlyFreeTools, creditBalance: creditBalance,
                                         estimatedCost: estimatedPaidCost, hasSubscription: hasSubscription,
                                         isQuerying: isQuerying, enableTools: { apply(freeOnly: false) },
                                         viewPlans: { showsPlans = true })
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                HostPaidToolCoverageSection(estimatedCost: estimatedPaidCost)
                HostFreeToolSelectionSection(isQuerying: isQuerying, selectTools: { apply(freeOnly: true) })
            }
            .navigationTitle("Tools & Credits")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("close-host-tool-onboarding")
                }
            }
        }
        .sheet(isPresented: $showsPlans) {
            HostOnboardingPlansView(lookupCost: estimatedPaidCost ?? 0)
        }
    }

    private func apply(freeOnly: Bool) {
        selectTools(freeOnly)
        dismiss()
    }
}

private struct HostToolUpgradeOffer: View {
    let usesOnlyFreeTools: Bool
    let creditBalance: Int?
    let estimatedCost: Int?
    let hasSubscription: Bool
    let isQuerying: Bool
    let enableTools: () -> Void
    let viewPlans: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Go beyond basic lookups", systemImage: "sparkles")
                .font(.title2.bold())
                .foregroundStyle(.tint)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("host-tool-upgrade-offer")
            Text("Uncover DNS and email issues, investigate threat signals, and connect related domains with paid host intelligence.")
                .foregroundStyle(.secondary)

            if let creditBalance, creditBalance > 0 {
                Text("You have \(creditBalance.formatted()) credits ready to use.")
                    .font(.subheadline.bold())
            }

            HostToolUpgradeActions(usesOnlyFreeTools: usesOnlyFreeTools, creditBalance: creditBalance,
                                   estimatedCost: estimatedCost, hasSubscription: hasSubscription,
                                   enableTools: enableTools, viewPlans: viewPlans)
                .disabled(isQuerying)

            Text("One balance for every paid tool. Buy credits as needed, or subscribe for regular credit grants. Credits do not expire.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .background(Color.accentColor.opacity(0.06), in: .rect(cornerRadius: 24))
    }
}

private struct HostToolUpgradeActions: View {
    let usesOnlyFreeTools: Bool
    let creditBalance: Int?
    let estimatedCost: Int?
    let hasSubscription: Bool
    let enableTools: () -> Void
    let viewPlans: () -> Void

    private var canUseExistingCredits: Bool {
        if estimatedCost == 0 { return true }
        return (creditBalance ?? 0) >= max(1, estimatedCost ?? 1)
    }

    private var plansTitle: LocalizedStringResource {
        hasSubscription ? "Buy More Credits" : "Buy Credits or Subscribe"
    }

    private var enableTitle: LocalizedStringResource {
        usesOnlyFreeTools ? "Enable Paid Tools" : "Enable All Tools"
    }

    var body: some View {
        VStack(spacing: 8) {
            if usesOnlyFreeTools, canUseExistingCredits {
                Button(action: enableTools) {
                    Label { Text(enableTitle) } icon: { Image(systemName: "sparkles") }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("host-use-all-tools")
                Button(action: viewPlans) {
                    Text(plansTitle).frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("host-onboarding-plans")
            } else {
                Button(action: viewPlans) {
                    Label { Text(plansTitle) } icon: { Image(systemName: "creditcard") }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("host-onboarding-plans")
                Button(action: enableTools) {
                    Text(enableTitle).frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("host-use-all-tools")
            }
        }
    }
}

private struct HostFreeToolSelectionSection: View {
    let isQuerying: Bool
    let selectTools: () -> Void

    var body: some View {
        Section {
            Label("IP address lookup", systemImage: "network")
            Label("Basic WHOIS registration data", systemImage: "person.text.rectangle")
            Label("Adult content and malware DNS filtering check", systemImage: "shield.lefthalf.filled")
            Label("URL components", systemImage: "link")
            Button("Use Free Tools Only", action: selectTools)
                .disabled(isQuerying)
                .accessibilityIdentifier("host-use-free-tools")
        } header: {
            Text("Free Tools")
        } footer: {
            Text("A starting point for quick lookups. DNS filtering is a basic check; it does not include the reputation and threat reports available from paid services.")
        }
    }
}

private struct HostPaidToolCoverageSection: View {
    let estimatedCost: Int?

    var body: some View {
        Section {
            Label("Full DNS records and mail servers", systemImage: "server.rack")
            Label("IP geolocation and network details", systemImage: "mappin.and.ellipse")
            Label("Reputation and threat reports", systemImage: "exclamationmark.shield")
            Label("Related domains, certificates, and website technologies", systemImage: "point.3.connected.trianglepath.dotted")
            if let estimatedCost {
                Text("All tools: up to \(estimatedCost.formatted()) credits per lookup on a non-example host. Choose individual tools to lower the cost.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("host-onboarding-paid-estimate")
            }
        } header: {
            Text("What Paid Tools Add")
        } footer: {
            Text("Your selection is saved for future lookups. Enabling tools does not run a lookup or spend credits. Review the estimate before tapping Lookup, or customize your selection in Manage Tools. Results vary by host and provider.")
        }
    }
}
