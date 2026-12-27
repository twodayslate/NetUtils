import SwiftUI

struct HostLookupBarView: View {
    @Binding var text: String
    var defaultText: String
    var isQuerying: Bool
    var creditBalance: Int?
    var hasValidURL = true
    var isServerCached = false
    var usesOnlyFreeTools = false
    var hasBasicResult = false
    var isOnboardingDemo = false
    var sharesRowWithGuide = false
    var welcomeFlow: HostOnboardingFlow?
    @Binding var queryButtonIsReady: Bool
    @Binding var focusRequest: UUID?
    @Binding var showCreditSummary: Bool
    var creditTools: [HostCreditToolCost] = []
    var configureTools: () -> Void = {}
    var moreChecks: () -> Void = {}
    var beganEditing: () -> Void = {}
    var scheduleQuery: () -> Void = {}
    var lookup: () -> Void
    @FocusState private var isFocused: Bool
    @State private var welcomeTransitionID: UUID?
    @Namespace private var creditTransition
    @Namespace private var actionTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var stacksActions: Bool {
        !isOnboardingDemo && dynamicTypeSize.isAccessibilitySize && verticalSizeClass != .compact
    }

    private var actionLayout: AnyLayout {
        stacksActions
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 8))
    }

    private var maximumCreditCost: Int {
        creditTools.reduce(0) { $0 + $1.credits }
    }

    private var showsDemoCreditOffer: Bool {
        isOnboardingDemo && maximumCreditCost == 0 && (isServerCached || usesOnlyFreeTools)
    }

    private var normalCreditCost: Int {
        creditTools.reduce(0) { $0 + $1.normalCredits }
    }

    private var canSubmit: Bool {
        // Invalid queries go straight to validation, before any credit check.
        !hasValidURL || maximumCreditCost == 0 || creditBalance.map { $0 >= maximumCreditCost } == true
    }

    private var welcomeAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.48, dampingFraction: 0.88)
    }

    var body: some View {
        GlassCapsuleBar(isInteractive: true, shape: AnyShape(RoundedRectangle(cornerRadius: 28))) {
            // Keep the surface and glass container alive across both onboarding pages.
            if let welcomeFlow {
                HostWelcomeActions(flow: welcomeFlow, transitionNamespace: actionTransition, continueGuide: advanceWelcome)
            } else {
                queryControls
            }
        }
        .onChange(of: isOnboardingDemo) { _, locked in
            if locked {
                focusRequest = nil
                isFocused = false
            }
        }
        .animation(welcomeAnimation, value: welcomeFlow != nil)
        .onChange(of: welcomeFlow != nil, initial: true) { _, showsWelcome in
            if showsWelcome {
                welcomeTransitionID = nil
                queryButtonIsReady = false
            }
        }
        .transformAnchorPreference(key: HostDemoLookupBounds.self, value: .bounds) { anchors, bounds in
            anchors[.bar] = bounds
        }
        .sheet(isPresented: $showCreditSummary) {
            HostCreditSummaryView(tools: creditTools, isServerCached: isServerCached, isOnboardingDemo: showsDemoCreditOffer)
                .navigationTransition(.zoom(sourceID: "host-credit-summary", in: creditTransition))
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var queryControls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField(defaultText, text: $text)
                    .textFieldStyle(.plain)
                    .dynamicTypeSize(...(isOnboardingDemo ? DynamicTypeSize.accessibility1 : .accessibility5))
                    .disabled(isOnboardingDemo)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .submitLabel(.go)
                    .focused($isFocused)
                    .onChange(of: isFocused) { _, focused in
                        if focused { beganEditing() }
                    }
                    .task(id: focusRequest) {
                        guard focusRequest != nil, !isOnboardingDemo else { return }
                        // The onboarding page can be replaced during this handoff.
                        // Request focus after the field has joined the new hierarchy.
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        isFocused = true
                        focusRequest = nil
                    }
                    .onSubmit(submit)
                    .accessibilityLabel("URL")
                    .frame(minHeight: 44)

                if !text.isEmpty, !isOnboardingDemo {
                    Button {
                        text = ""
                        isFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear URL")
                }

                // A one-time basic lookup can restore paid defaults. Keep the
                // next estimate visible alongside access to the current result.
                if hasBasicResult, !usesOnlyFreeTools {
                    Button("More checks", systemImage: "plus.circle", action: openMoreChecks)
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("host-limited-data-warning")
                        .accessibilityHint("Review additional checks and their credit costs")
                }
            }
            .padding(.leading, 14)

            actionLayout {
                if usesOnlyFreeTools {
                    Button(action: openMoreChecks) {
                        Group {
                            if showsDemoCreditOffer && dynamicTypeSize.isAccessibilitySize {
                                HStack {
                                    HostDemoCreditOffer(normalCost: normalCreditCost)
                                    Image(systemName: "plus.circle").foregroundStyle(.tint)
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 2) {
                                    if showsDemoCreditOffer {
                                        HostDemoCreditOffer(normalCost: normalCreditCost)
                                    }
                                    Label("More checks", systemImage: "plus.circle")
                                        .font(.caption)
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("More checks")
                    .accessibilityValue(showsDemoCreditOffer ? Text("Free now. No credits used for the example.com demo.") : Text(""))
                    .accessibilityHint("Review additional checks and their credit costs")
                    .accessibilityIdentifier("host-limited-data-warning")
                } else {
                    Button {
                        isFocused = false
                        showCreditSummary = true
                    } label: {
                        HStack {
                            if showsDemoCreditOffer {
                                HostDemoCreditOffer(normalCost: normalCreditCost)
                            } else {
                                HostCreditIndicator(balance: creditBalance, maximumCost: maximumCreditCost, isServerCached: isServerCached)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .matchedTransitionSource(id: "host-credit-summary", in: creditTransition)
                    .accessibilityIdentifier("host-credit-estimate")
                    .accessibilityHint("Show the credit balance and lookup cost breakdown")
                }

                HStack(spacing: 8) {
                    if !isOnboardingDemo {
                        Button {
                            isFocused = false
                            configureTools()
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .foregroundStyle(.tint)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isQuerying)
                        .accessibilityLabel("Tools")
                        .accessibilityIdentifier("host-query-tools")
                        .accessibilityHint("Choose tools and options for this lookup only")

                        Button {
                            isFocused = false
                            scheduleQuery()
                        } label: {
                            Image(systemName: "calendar.badge.plus")
                                .foregroundStyle(.tint)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .disabled(isQuerying)
                        .accessibilityLabel("Schedule Query")
                        .accessibilityIdentifier("host-schedule-query")
                    }

                    GlassBarButton(
                        title: "Lookup",
                        systemImage: "paperplane.fill",
                        isLoading: isQuerying,
                        action: submit
                    )
                    .glassEffectID("host-primary-action", in: actionTransition)
                    .glassEffectTransition(reduceMotion ? .materialize : .identity)
                    .matchedGeometryEffect(id: "host-primary-action-frame", in: actionTransition,
                                           properties: reduceMotion ? [] : .frame)
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("host-query-submit")
                    .accessibilityHint(isOnboardingDemo
                        ? Text("Run the free example.com demo")
                        : Text("Run the selected tools for this URL"))
                    .anchorPreference(key: HostDemoLookupBounds.self, value: .bounds) { [.button: $0] }
                }
                .frame(maxWidth: stacksActions ? .infinity : nil, alignment: .trailing)
            }
            // In the narrow landscape column the actions must fit in one row above
            // the keyboard. The URL field keeps the reader's preferred text size.
            .dynamicTypeSize(...(sharesRowWithGuide ? DynamicTypeSize.xxLarge : .accessibility5))
            .padding(.leading, 14)
        }
        .task {
            // Reopened demo pages already have a visible button; the welcome morph reports its own completion.
            await Task.yield()
            guard !Task.isCancelled, welcomeTransitionID == nil else { return }
            queryButtonIsReady = true
        }
    }

    private func advanceWelcome() {
        guard let welcomeFlow else { return }
        let transitionID = UUID()
        welcomeTransitionID = transitionID
        queryButtonIsReady = false
        withAnimation(welcomeAnimation, completionCriteria: .removed) {
            welcomeFlow.advance()
        } completion: {
            guard welcomeTransitionID == transitionID else { return }
            welcomeTransitionID = nil
            if welcomeFlow.step == .explore { queryButtonIsReady = true }
        }
    }

    private func openMoreChecks() {
        isFocused = false
        moreChecks()
    }

    private func submit() {
        guard !isQuerying else { return }
        isFocused = false
        guard canSubmit else {
            showCreditSummary = true
            return
        }
        lookup()
    }
}

struct HostCreditToolCost: Identifiable {
    let name: String
    var sourceName: String?
    let credits: Int
    var normalCredits: Int = 0
    var id: String {
        name + (sourceName.map { " " + $0 } ?? "")
    }
}

private struct HostDemoCreditOffer: View {
    let normalCost: Int
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ViewBuilder
    private func prices(_ highlight: Color) -> some View {
        if normalCost > 0 {
            Text("\(normalCost.formatted()) credits")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .strikethrough()
        }
        Text("Free now")
            .font(.caption.bold())
            .foregroundStyle(highlight)
    }

    var body: some View {
        let highlight = colorScheme == .dark ? Color.green : Color(red: 0.1, green: 0.45, blue: 0.2)
        HStack(spacing: 6) {
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(highlight)
                    .accessibilityHidden(true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { prices(highlight) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 2) { prices(highlight) }
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Keep room for the result itself above the pinned, read-only demo bar.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .monospacedDigit()
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(highlight.opacity(0.1), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(normalCost > 0 ? Text("\(normalCost.formatted()) credits. Free now.") : Text("Free now."))
        .accessibilityValue("No credits used for the example.com demo. Hosted results may be up to 90 days old.")
    }
}

private struct HostCreditIndicator: View {
    let balance: Int?
    let maximumCost: Int
    let isServerCached: Bool

    private var availability: HostCreditAvailability {
        HostCreditAvailability(balance: balance, maximumCost: maximumCost)
    }

    var body: some View {
        HStack(spacing: 6) {
            HostCreditUsageRing(balance: balance, maximumCost: maximumCost)
            if isServerCached {
                Text("0 credits (cached)")
            } else if maximumCost == 0 {
                Text("Free lookup")
            } else {
                Text("\(maximumCost.formatted()) credits")
            }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityValue(usageDescription)
    }

    private var usageDescription: Text {
        if isServerCached { return Text("Uses no credits. Hosted results come from a shared 90-day server cache.") }
        guard maximumCost > 0 else { return Text("Uses no credits") }
        guard let balance else { return Text("Balance unavailable") }
        guard balance > 0 else { return Text("No credits available. Add credits before running this lookup.") }
        let fraction = Double(maximumCost) / Double(balance)
        switch availability {
        case .insufficient:
            return Text("Not enough credits. Uses up to \(fraction, format: .percent.precision(.fractionLength(0 ... 1))) of your available credits.")
        case .low:
            return Text("Low balance. This lookup can run, but another at the same cost cannot. Uses up to \(fraction, format: .percent.precision(.fractionLength(0 ... 1))) of your available credits.")
        case .ready, .unavailable:
            return Text("Uses up to \(fraction, format: .percent.precision(.fractionLength(0 ... 1))) of your available credits.")
        }
    }
}

private enum HostCreditAvailability {
    case unavailable, insufficient, low, ready

    init(balance: Int?, maximumCost: Int) {
        guard maximumCost > 0 else { self = .ready; return }
        guard let balance else { self = .unavailable; return }
        guard balance >= maximumCost else { self = .insufficient; return }
        self = balance - maximumCost < maximumCost ? .low : .ready
    }

    var color: Color {
        switch self {
        case .unavailable: .secondary
        case .insufficient: .red
        case .low: .yellow
        case .ready: .green
        }
    }
}

private struct HostCreditUsageRing: View {
    let balance: Int?
    let maximumCost: Int
    @ScaledMetric(relativeTo: .caption) private var diameter = 18

    private var fraction: Double {
        guard maximumCost > 0, let balance else { return 0 }
        guard balance > 0 else { return 1 }
        return min(Double(maximumCost) / Double(balance), 1)
    }

    var body: some View {
        ZStack {
            if maximumCost > 0, balance.map({ $0 <= 0 }) == true {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: diameter, weight: .semibold))
                    .foregroundStyle(.red)
            } else {
                Circle()
                    .stroke(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 2, dash: balance == nil && maximumCost > 0 ? [2, 3] : []))
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(HostCreditAvailability(balance: balance, maximumCost: maximumCost).color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

private struct HostCreditSummaryView: View {
    let tools: [HostCreditToolCost]
    let isServerCached: Bool
    var isOnboardingDemo = false
    @ObservedObject private var store = StoreKitModel.shared
    @Environment(\.dismiss) private var dismiss

    private var maximumCost: Int {
        tools.reduce(0) { $0 + $1.credits }
    }

    private var normalCost: Int {
        tools.reduce(0) { $0 + $1.normalCredits }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Available credits", value: store.creditBalance.map { max(0, $0).formatted() } ?? String(localized: "Unavailable"))
                    LabeledContent("Maximum lookup cost", value: maximumCost.formatted())
                    if isOnboardingDemo, normalCost > 0 {
                        LabeledContent("Normal lookup estimate", value: String(localized: "\(normalCost.formatted()) credits"))
                    }
                    if let balance = store.creditBalance {
                        if maximumCost > 0, balance < maximumCost {
                            LabeledContent("Additional credits needed", value: (maximumCost - balance).formatted())
                                .foregroundStyle(.orange)
                        } else {
                            LabeledContent("Remaining credits, at least", value: max(0, balance - maximumCost).formatted())
                        }
                    }
                } footer: {
                    if isServerCached {
                        Text("These default tool settings qualify for the free shared 90-day server cache. Custom options use normal pricing. Results may be up to 90 days old. If the server cannot provide a cached result, the lookup stops without using credits.")
                        if isOnboardingDemo, normalCost > 0 {
                            Text("The normal estimate is for these tools and options on a non-demo host. Personal API keys do not use NetUtils credits. Actual charges may be lower.")
                        }
                    } else if maximumCost == 0 {
                        Text("These tools use no NetUtils credits.")
                    } else if store.creditBalance == nil {
                        Text("Sign in to iCloud and connect to the internet to check your balance. Hosted lookups stay unavailable until your balance is verified.")
                    } else {
                        Text("Your balance is checked again before starting. The lookup requires enough credits for all enabled tools, including hidden tools.")
                    }
                }

                Section {
                    DisclosureGroup("Cost by tool") {
                        ForEach(tools) { tool in
                            LabeledContent {
                                Text(tool.credits == 0 ? String(localized: "No charge") : String(localized: "\(tool.credits.formatted()) credits"))
                            } label: {
                                HostServiceTitle(serviceName: tool.name, sourceName: tool.sourceName)
                            }
                        }
                    }
                } footer: {
                    if isServerCached {
                        Text("Cached results use no NetUtils credits, including empty results.")
                    } else {
                        Text("The actual charge may be lower. Only default tool settings qualify for the free shared cache. Local cache hits, failed lookups, and personal API keys use no NetUtils credits. Successful empty results are charged.")
                    }
                }

                Section {
                    NavigationLink {
                        UIViewControllerView(DataFeedSubscriptionTableViewController(lookupCost: maximumCost))
                    } label: {
                        Label("Credit packs and plans", systemImage: "creditcard")
                    }
                    .accessibilityIdentifier("host-credit-plans")
                    Button("Refresh balance") { Task { await store.refreshEntitlements() } }
                        .disabled(store.wallet.isRefreshing)
                }
            }
            .monospacedDigit()
            .navigationTitle("Lookup Credits")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("close-host-credit-summary")
                }
            }
        }
        .task { await store.wallet.refresh() }
    }
}

#if DEBUG
    struct HostLookupBarView_Previews: PreviewProvider {
        static var previews: some View {
            HostLookupBarView(
                text: .constant("example.com"),
                defaultText: CachedLookupPolicy.exampleInput,
                isQuerying: false,
                creditBalance: 10000,
                queryButtonIsReady: .constant(false),
                focusRequest: .constant(nil),
                showCreditSummary: .constant(false),
                creditTools: [HostCreditToolCost(name: "WHOIS", credits: 60), HostCreditToolCost(name: "DNS", credits: 14)],
                lookup: {}
            )
            .background(Color(uiColor: .systemGroupedBackground))
        }
    }
#endif
