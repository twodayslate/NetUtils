import Combine
import CoreData
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

class DemoSheet: ObservableObject {
    @Published var model: HostSectionModel?
}

struct HostView: View {
    @EnvironmentObject var model: HostViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var store = StoreKitModel.shared
    @Namespace private var onboardingTransition

    @State private var dragging: String?

    @Bindable var draft: HostPageState

    init(draft: HostPageState? = nil) {
        self.draft = draft ?? HostPageState()
    }

    @State var dismissKeyboard = UUID()

    @State private var showErrors = false
    @State private var errorMessage: String?
    @State private var showHistory = false
    @State private var showToolSettings = false
    @State private var showQueryTools = false
    @State private var showToolOnboarding = false
    @State private var showCreditPlans = false
    @State private var showCreditSummary = false
    @State private var moreChecks: HostBasicLookup?
    @State private var pendingPrompt: HostBasicLookup?
    @State private var suppressPromptForLookup = false
    @State private var hostVisible = false
    @State private var scheduledQuery: ScheduledQuery?
    @State private var queryBarHeight: CGFloat = 0
    @State private var companionHeight: CGFloat = 0
    @State private var resultsSize: CGSize = .zero
    @State private var queryEdgeInteraction = UIScrollEdgeElementContainerInteraction()
    @AppStorage(HostToolPreferences.defaultsKey) private var toolDefaults = HostToolPreferences()
    @AppStorage(HostOnboardingPreferences.showFullKey) private var showFullOnboarding = false
    @AppStorage(HostOnboardingPreferences.replayKey) private var onboardingReplay = 0
    @State private var focusDomainRequest: UUID?
    @State private var queryButtonIsReady = false
    @State private var onboardingScrollPosition = ScrollPosition(edge: .top)

    @StateObject var demoSheetModel = DemoSheet()

    private var isOnboardingDemo: Bool {
        draft.onboarding.step != .personalize && (showsStart || guideStep != nil || draft.mode == .browsing)
    }

    private var hasLookupContent: Bool {
        model.hasStartedLookup || model.resultSections.contains { $0.sectionModel.latestData != nil }
    }

    private var usesOnlyFreeTools: Bool { !model.hasPaidTools(toolOverrides: draft.toolOverrides) }

    private var estimatedPaidCost: Int? {
        draft.onboarding.allToolsEstimate(preferences: toolDefaults, overrides: draft.toolOverrides)
    }

    private var showingReplay: Bool {
        isOnboardingDemo && draft.usesReplay(in: model)
    }

    private var waitingForExample: Bool {
        isOnboardingDemo && model.isQuerying && !showingReplay
    }

    private var canContinueDemo: Bool {
        !model.isQuerying && draft.hasExampleResults(in: model)
    }

    private var showsDemoPrompt: Bool {
        showsStart && draft.onboarding.step == .explore && !model.isQuerying && !canContinueDemo
            && queryButtonIsReady && !(verticalSizeClass == .compact && dynamicTypeSize.isAccessibilitySize)
    }

    private var displayedTools: [HostViewSection] {
        isOnboardingDemo ? model.replaySections ?? [] : model.sections
    }

    private var hiddenTools: Binding<[String]> {
        isOnboardingDemo ? $model.hiddenReplayTools : $model.hiddenTools
    }

    private var scrollsOnboardingHeader: Bool {
        verticalSizeClass == .compact && dynamicTypeSize.isAccessibilitySize
    }

    private var showsStart: Bool {
        showFullOnboarding || (!hasLookupContent && draft.mode == .guided && !model.sections.isEmpty)
    }

    private var guideStep: HostOnboardingStep? {
        hasLookupContent && draft.mode != .dismissed ? draft.onboarding.step : nil
    }

    private func listPreamble(for results: [HostViewSection]) -> AnyView? {
        if results.isEmpty || !hasLookupContent {
            return AnyView(preambleContent)
        }
        return nil
    }

    private var preambleContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if showsStart {
                HostStartView(flow: draft.onboarding, usesOnlyFreeTools: usesOnlyFreeTools, creditBalance: store.creditBalance,
                              estimatedPaidCost: estimatedPaidCost,
                              hasSubscription: store.owns(.credits), isQuerying: model.isQuerying,
                              hasExampleResults: canContinueDemo,
                              enablePaidTools: enablePaidTools, viewPlans: { showCreditPlans = true },
                              focusDomain: enterOwnDomain, continueWithFreeTools: continueWithFreeTools)
            } else if waitingForExample {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .accessibilityLabel("Waiting for lookup results")
            } else if displayedTools.isEmpty {
                ContentUnavailableView {
                    Label("No Enabled Tools", systemImage: "wrench.and.screwdriver")
                } description: {
                    Text("Enable a tool to include it in lookups.")
                } actions: {
                    Button("Manage Tools") { showToolSettings = true }
                }
            } else if isOnboardingDemo ? model.visibleReplaySections.isEmpty : model.visibleSections.isEmpty {
                ContentUnavailableView {
                    Label("All Tools Hidden", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("Enabled tools still run during lookups.")
                } actions: {
                    Button("Show All Tools") { hiddenTools.wrappedValue = [] }
                }
            } else if isOnboardingDemo, hasLookupContent {
                ContentUnavailableView("A Case Study", systemImage: "globe",
                                       description: Text("Run the free example.com lookup to explore its results."))
            }
            if !showFullOnboarding, !hasLookupContent, draft.mode != .guided {
                HStack {
                    Text("Tools").font(.title2.bold())
                    Spacer()
                    Button("Back to Start", action: restartOnboarding)
                        .accessibilityIdentifier("host-back-to-start")
                }
            }
        }
    }

    private func resultHeader(_ section: HostViewSection, lookupURL: URL?,
                              options: HostToolPreferences) -> AnyView {
        let tool = section.sectionModel
        let settings = model.configuration(for: tool, overrides: options)
        let header = section
            .id(section.resultID)
            .environment(\.hostUsesFreeCache, tool.usesFreeCache(for: lookupURL, configuration: settings))
            .environment(\.hostToolCreditCost, tool.creditCost(for: lookupURL, configuration: settings))
        guard !section.isAdditional else { return AnyView(header) }
        let dragType = "com.twodayslate.netutils.hostview.header"
        return AnyView(header
            .onDrag {
                dragging = tool.service.name
                return NSItemProvider(item: section.id as NSString, typeIdentifier: dragType)
            }
            .onDrop(of: [dragType], delegate: HostDragRelocateDelegate(item: section, current: $dragging)))
    }

    var body: some View {
        let rerun = isOnboardingDemo && model.willReplayDemo
        let includesHostedResults = showingReplay && model.replaySections?.contains {
            $0.sectionModel.service.creditServiceID != nil && $0.sectionModel.isExampleResult
        } == true
        let creditModels = rerun ? draft.onboarding.availableTools : model.sections.map(\.sectionModel)
        let request = draft.lookupRequest(demo: isOnboardingDemo, preferences: toolDefaults, replay: rerun)
        let results = draft.results(in: model, demo: isOnboardingDemo)
        let besideGuide = guideStep != nil && resultsSize.width >= 600 && resultsSize.height < 240
        let companionColumnWidth = besideGuide ? min(380, resultsSize.width / 2) : 0
        // A landscape keyboard can leave less than one row above the query bar.
        // Extend the guide's column alongside the bar without replacing the focused field.
        let sharesQueryRow = besideGuide && !showsStart && resultsSize.height < companionHeight + 16
        let lookupURL = request.url
        let requestOptions = request.options
        let creditTools = creditModels.map { section in
            let configuration = section.service.hostTool.map {
                requestOptions.configuration(for: $0, inheriting: toolDefaults)
            }
            return HostCreditToolCost(name: section.title, sourceName: section.sourceLabel,
                                      credits: section.creditCost(for: lookupURL, configuration: configuration),
                                      normalCredits: section.creditCost(for: nil, configuration: configuration))
        }
        let lookupCost = creditTools.reduce(0) { $0 + $1.credits }
        let queryBar = HostLookupBarView(text: isOnboardingDemo ? .constant(CachedLookupPolicy.exampleInput) : $draft.text,
                                         defaultText: CachedLookupPolicy.exampleInput, isQuerying: model.isQuerying,
                                         creditBalance: store.creditBalance,
                                         hasValidURL: lookupURL != nil,
                                         isServerCached: rerun || model.usesFreeCache(for: lookupURL, toolOverrides: requestOptions),
                                         usesOnlyFreeTools: usesOnlyFreeTools && !includesHostedResults
                                             && !HostBasicLookup.isLocalTarget(lookupURL),
                                         hasBasicResult: currentBasicLookup != nil,
                                         isOnboardingDemo: isOnboardingDemo,
                                         sharesRowWithGuide: sharesQueryRow,
                                         welcomeFlow: showsStart && draft.onboarding.step == .welcome ? draft.onboarding : nil,
                                         queryButtonIsReady: $queryButtonIsReady,
                                         focusRequest: $focusDomainRequest,
                                         showCreditSummary: $showCreditSummary,
                                         creditTools: creditTools, configureTools: { showQueryTools = true }, moreChecks: {
                                             cancelCheckPrompt()
                                             if let lookup = currentBasicLookup {
                                                 moreChecks = lookup
                                             } else {
                                                 showToolOnboarding = true
                                             }
                                         }, beganEditing: cancelCheckPrompt, scheduleQuery: {
                                             guard let url = lookupURL else {
                                                 showError(HostLookupFailure.invalidURL.localizedDescription)
                                                 return
                                             }
                                             scheduledQuery = ScheduledQuery(url: url, nextRun: Date(timeIntervalSinceNow: 3600),
                                                                             model: model, overrides: requestOptions)
                                         }) {
            Task { await lookup(request) }
        }
        ZStack {
            // Retain the results controller when the guide expands.
            if !showsStart || hasLookupContent {
                HostResultsList(sections: results, willPresentResult: cancelCheckPrompt,
                                preamble: showsStart ? nil : listPreamble(for: results), header: { section in
                                    resultHeader(section, lookupURL: lookupURL, options: requestOptions)
                                }, lookupURL: lookupURL, lookupCost: lookupCost, toolOverrides: requestOptions, demoSheet: demoSheetModel,
                                bottomOverlayHeight: queryBarHeight, bottomEdgeInteraction: queryEdgeInteraction,
                                isCoveredByOnboarding: showsStart,
                                guideStep: model.isQuerying ? nil : guideStep,
                                guidePin: draft.onboardingPin, guideHeight: guideStep == nil || besideGuide ? 0 : companionHeight)
                    // In the narrow results column UIKit doesn't inset the first row for
                    // the full-width navigation bar. Let SwiftUI reserve that space.
                    .ignoresSafeArea(.container, edges: besideGuide ? [.horizontal, .bottom] : .all)
                    .padding(.trailing, besideGuide ? companionColumnWidth + 16 : 0)
                    .allowsHitTesting(!showsStart)
                    .accessibilityHidden(showsStart)
                    .transition(.identity)
            }
            if showsStart {
                let progress = HostOnboardingProgress(step: draft.onboarding.step, steps: draft.onboarding.steps,
                                                      goBack: draft.onboarding.goBack, skip: skipOnboarding)
                VStack(spacing: 0) {
                    if !scrollsOnboardingHeader { progress }

                    ScrollView {
                        VStack(spacing: 0) {
                            // In short accessibility layouts, let navigation scroll away to leave room to read.
                            if scrollsOnboardingHeader { progress }
                            preambleContent
                                .padding(.horizontal, 16)
                                .padding(.vertical, 16)
                                .id(draft.onboarding.step)
                        }
                    }
                    .scrollPosition($onboardingScrollPosition)
                    .onAppear { onboardingScrollPosition.scrollTo(edge: .top) }
                    .onChange(of: draft.onboarding.step) {
                        // Keep the header alive for its animation while resetting each page to the top.
                        withAnimation(nil) { onboardingScrollPosition.scrollTo(edge: .top) }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                    .accessibilityIdentifier("host-onboarding-scroll")
                }
                .background(Color(uiColor: .systemGroupedBackground))
                .matchedGeometryEffect(id: "host-onboarding", in: onboardingTransition,
                                       properties: reduceMotion ? [] : .frame)
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { resultsSize = $0 }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            Group {
                if showsStart {
                    queryBar
                        // Reserve a strip above the field for the anchored instruction.
                        .padding(.top, showsDemoPrompt ? HostDemoLookupPrompt.height : 0)
                        .background(alignment: .top) {
                            if showsDemoPrompt {
                                Color(uiColor: .systemGroupedBackground)
                                    .frame(height: HostDemoLookupPrompt.height)
                            }
                        }
                } else {
                    HostScrollEdgeBar(interaction: queryEdgeInteraction) { queryBar }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { queryBarHeight = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(showsStart && draft.onboarding.step == .welcome ? "host-onboarding-goal-actions" : "host-query-bar")
            .padding(.trailing, sharesQueryRow ? companionColumnWidth + 16 : 0)
        }
        .overlay {
            if !showsStart, guideStep != nil {
                HostOnboardingOverlay(pinnedEdge: $draft.onboardingPin, cardHeight: $companionHeight,
                                      columnWidth: companionColumnWidth,
                                      transitionNamespace: onboardingTransition,
                                      flow: draft.onboarding,
                                      usesOnlyFreeTools: usesOnlyFreeTools,
                                      hasExampleResults: canContinueDemo,
                                      isQuerying: model.isQuerying,
                                      selectExample: selectExample,
                                      enterDomain: enterOwnDomain,
                                      expand: {
                                          draft.onboarding.didNavigate()
                                          showFullOnboarding = true
                                      },
                                      finish: skipOnboarding)
                    .padding(.bottom, sharesQueryRow ? 0 : queryBarHeight)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.46, dampingFraction: 0.88),
                   value: showsStart)
        .overlayPreferenceValue(HostDemoLookupBounds.self) { anchors in
            GeometryReader { geometry in
                if showsDemoPrompt,
                   let button = anchors[.button], let bar = anchors[.bar] {
                    HostDemoLookupPrompt(buttonFrame: geometry[button], barFrame: geometry[bar],
                                         containerSize: geometry.size)
                }
            }
            .allowsHitTesting(false)
        }
        .background(Color(UIColor.systemGroupedBackground))
        .task { draft.onboarding.prepareTools() }
        .onChange(of: onboardingReplay, initial: true) { _, replay in
            guard draft.onboardingReplay != replay else { return }
            draft.onboardingReplay = replay
            draft.restartOnboarding(in: model)
        }
        .navigationTitle(showsStart ? Text("Host Guide") : Text("Host Information"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            if showsStart {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        if draft.onboarding.step == .personalize {
                            enterOwnDomain()
                        } else {
                            resumeFromOnboarding()
                        }
                        if !hasLookupContent {
                            model.previewDemoTools()
                            draft.mode = .browsing
                        }
                    } label: {
                        Label {
                            Text(hasLookupContent ? LocalizedStringResource("Back to Results") : LocalizedStringResource("Browse Tools"))
                        } icon: { Image(systemName: "pip.enter") }
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier(hasLookupContent ? "host-return-to-results" : "host-browse-tools")
                }
            }
            ToolbarItem(id: "host-tool-filter", placement: .topBarTrailing) {
                HostToolFilterMenu(showSettings: $showToolSettings, showToolOnboarding: $showToolOnboarding,
                                   sections: displayedTools, hiddenTools: hiddenTools,
                                   inReplay: isOnboardingDemo) {
                    if hasLookupContent, !showFullOnboarding {
                        if draft.mode == .dismissed {
                            draft.prepareGuide(in: model)
                            draft.mode = .browsing
                        }
                    } else {
                        restartOnboarding()
                    }
                }
                .disabled(showsStart || waitingForExample)
            }
            ToolbarItem(placement: .navigationBarTrailing, content: {
                Button {
                    showHistory = true
                } label: {
                    Image(systemName: "clock")
                }
                .accessibilityLabel("History")
                .accessibilityIdentifier("host-query-history")
                .disabled(showsStart)
            })
        }
        .sheet(item: $demoSheetModel.model) { model in
            HostViewSectionFocusView(model: model.demoModel, url: model.demoUrl, date: model.demoDate)
        }
        .sheet(isPresented: $showToolOnboarding) {
            HostToolOnboardingView(isQuerying: model.isQuerying, usesOnlyFreeTools: usesOnlyFreeTools,
                                   creditBalance: store.creditBalance,
                                   estimatedPaidCost: estimatedPaidCost,
                                   hasSubscription: store.owns(.credits)) { freeOnly in
                model.applyToolPreset(freeOnly: freeOnly)
                draft.toolOverrides.includeAllTools()
            }
        }
        .sheet(isPresented: $showCreditPlans) {
            HostOnboardingPlansView(lookupCost: estimatedPaidCost ?? 0)
        }
        .sheet(item: $moreChecks) { lookup in
            HostMoreChecksView(lookup: lookup, goal: draft.onboarding.goal)
                .onAppear { draft.checkPrompts.didPresent() }
        }
        // iPad can retain keyboard focus across submission. Suppress offers
        // only for a new edit, including edits made without a focus change.
        .onChange(of: draft.text) { cancelCheckPrompt() }
        .onChange(of: showCreditSummary) { _, presented in
            if presented { cancelCheckPrompt() }
        }
        .task(id: pendingPrompt?.id) {
            guard let lookup = pendingPrompt else { return }
            // Leave the results visible before presenting. Drop stale prompts
            // when the user starts editing, leaves Host or opens another sheet.
            do { try await Task.sleep(for: HostCheckPrompts.presentationDelay) } catch { return }
            await store.waitForPurchaseHistory()
            guard !Task.isCancelled, pendingPrompt === lookup else { return }
            pendingPrompt = nil
            guard currentBasicLookup === lookup, canPromptForChecks,
                  lookup.hasVisibleResult(in: model.visibleSections) else { return }
            moreChecks = lookup
        }
        .onAppear { hostVisible = true }
        .onDisappear {
            hostVisible = false
            cancelCheckPrompt()
        }
        .sheet(item: $scheduledQuery) { query in
            NavigationStack { ScheduledQueryEditorView(query: query) }
        }
        .sheet(isPresented: $showToolSettings) {
            NavigationStack {
                HostSectionOrganizerView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showToolSettings = false }
                                .accessibilityIdentifier("close-host-tool-settings")
                        }
                    }
            }
        }
        .sheet(isPresented: $showQueryTools) {
            NavigationStack {
                HostSectionOrganizerView(queryOverrides: $draft.toolOverrides)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showQueryTools = false }
                                .accessibilityIdentifier("close-host-query-tools")
                        }
                    }
            }
        }
        .fullScreenCover(isPresented: $showHistory) {
            NavigationStack {
                HostHistoryList()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showHistory = false }
                        }
                    }
            }
        }
        .alert("Error", isPresented: $showErrors, presenting: errorMessage) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(verbatim: message)
        }
    }

    private func showError(_ message: String) {
        errorMessage = message
        showErrors = true
    }

    private func cancelCheckPrompt() {
        // A user can open a completed result while other tools are still running.
        suppressPromptForLookup = true
        pendingPrompt = nil
    }

    private var currentBasicLookup: HostBasicLookup? {
        guard !showsStart, !isOnboardingDemo, !model.isQuerying,
              let lookup = model.basicLookup, lookup.address == CachedLookupPolicy.inputURL(draft.text),
              !lookup.remaining.isEmpty else { return nil }
        return lookup
    }

    private var canPromptForChecks: Bool {
        hostVisible && UIApplication.shared.applicationState == .active
            && !showErrors
            && !showHistory && !showToolSettings && !showQueryTools && !showToolOnboarding
            && !showCreditSummary && !showCreditPlans && scheduledQuery == nil
            && demoSheetModel.model == nil && moreChecks == nil
            && !store.isProcessing && !store.hasPendingPurchase
            && store.hasPurchaseHistory == false && !store.owns(.credits)
            && WhoisXml.current.userKey == nil
    }

    private func restartOnboarding() {
        draft.restartOnboarding(in: model)
        // An explicit restart also works when Browse Tools disabled the last personal tool.
        showFullOnboarding = true
    }

    private func resumeFromOnboarding() {
        draft.onboarding.didNavigate()
        showFullOnboarding = false
    }

    private func enablePaidTools() {
        model.applyToolPreset(freeOnly: false)
        draft.toolOverrides.includeAllTools()
    }

    private func enterOwnDomain() {
        draft.onboarding.step = .personalize
        resumeFromOnboarding()
        draft.completeOnboarding()
        focusDomainRequest = UUID()
    }

    private func continueWithFreeTools() {
        guard !model.isQuerying else { return }
        model.applyToolPreset(freeOnly: true)
        draft.toolOverrides.includeAllTools()
        enterOwnDomain()
        draft.mode = .dismissed
    }

    private func skipOnboarding() {
        resumeFromOnboarding()
        draft.mode = .dismissed
    }

    @MainActor
    private func selectExample(_ input: String) {
        guard !model.isQuerying, hasLookupContent, !showFullOnboarding,
              input == CachedLookupPolicy.exampleInput else { return }
        let request = draft.lookupRequest(demo: true, preferences: toolDefaults, replay: model.willReplayDemo)
        Task { await lookup(request) }
    }

    @MainActor
    private func lookup(_ request: HostPageState.LookupRequest) async {
        pendingPrompt = nil
        suppressPromptForLookup = false
        guard let url = request.url else {
            showError(HostLookupFailure.invalidURL.localizedDescription)
            return
        }

        // Check again at dispatch in case saved tool options changed since the bar rendered.
        if request.isDemo, !request.qualifiesForFreeDemo(in: model) {
            showError(CachedLookupPolicy.unavailable.localizedDescription)
            return
        }

        let wasShowingFullOnboarding = showFullOnboarding
        let startedInGuide = request.isDemo && showsStart
        if startedInGuide {
            // Keep the introduction visible until this lookup produces results.
            showFullOnboarding = true
        } else if !request.isDemo {
            resumeFromOnboarding()
            if draft.mode != .dismissed, draft.onboarding.step == .personalize {
                draft.completeOnboarding()
                draft.rememberExample(in: model)
            }
        }
        let origin = draft.onboarding.navigationID
        await model.query(url: url, toolOverrides: request.options,
                          useDemoFallback: request.isDemo) { outcome, tools in
            if case .completed = outcome {
                if request.isDemo {
                    // Filters may have changed while the tools ran. Advance only for a visible result.
                    let stayedOnPage = draft.onboarding.completeDemoLookup(
                        url: url, hasResults: canContinueDemo, from: origin
                    )
                    // Show the cards and retry even when every response was empty or failed.
                    if startedInGuide, stayedOnPage, tools.contains(where: \.isExampleAttempt) {
                        resumeFromOnboarding()
                    }
                }
                let context = PersistenceController.shared.container.viewContext
                if HostDataGroup(context: context, url: url, sections: tools) != nil {
                    try? context.save()
                }
            } else if wasShowingFullOnboarding, origin == draft.onboarding.navigationID {
                showFullOnboarding = true
            }

            if !request.isDemo {
                draft.finishPersonalLookup(in: model, outcome: outcome)
            }
            let shown = showsStart ? [] : draft.results(in: model, demo: isOnboardingDemo)
            if let message = model.alertMessage(for: outcome, queried: tools, showing: shown) {
                showError(message)
            } else if !request.isDemo, case .completed = outcome, outcome.errors.isEmpty,
                      let lookup = currentBasicLookup,
                      draft.checkPrompts.recordEligibleLookup(), !suppressPromptForLookup {
                pendingPrompt = lookup
            }
        }
    }
}

private struct HostToolFilterMenu: View {
    @EnvironmentObject private var model: HostViewModel
    @Binding var showSettings: Bool
    @Binding var showToolOnboarding: Bool
    let sections: [HostViewSection]
    @Binding var hiddenTools: [String]
    let inReplay: Bool
    let showGuide: () -> Void

    private var isFiltered: Bool {
        sections.contains { hiddenTools.contains($0.sectionModel.service.name) }
    }

    var body: some View {
        Menu {
            Button("Host Guide", systemImage: "questionmark.circle") {
                showGuide()
            }
            .accessibilityIdentifier("host-guide")
            Button("Choose Free or Paid Tools", systemImage: "slider.horizontal.3") {
                showToolOnboarding = true
            }
            .disabled(model.isQuerying)
            .accessibilityIdentifier("host-choose-tool-preset")
            Button {
                showSettings = true
            } label: {
                Label("Manage Tools", systemImage: "wrench.and.screwdriver")
            }
            .disabled(model.isQuerying)
            Section {
                ForEach(sections) { section in
                    let name = section.sectionModel.service.name
                    Toggle(isOn: Binding(
                        get: { !hiddenTools.contains(name) },
                        set: { isVisible in
                            withAnimation { model.setToolVisibility(name, isVisible: isVisible, inReplay: inReplay) }
                        }
                    )) {
                        HostServiceTitle(serviceName: section.sectionModel.title,
                                         sourceName: section.sectionModel.sourceLabel)
                    }
                    .accessibilityIdentifier("host-tool-visibility-\(name)")
                    .menuActionDismissBehavior(.disabled)
                }
                Button("Show All Tools") {
                    withAnimation { hiddenTools = [] }
                }
                .menuActionDismissBehavior(.disabled)
            } header: {
                Text("Shown Tools · Hidden tools still run")
            }
        } label: {
            HostToolFilterLabel(isFiltered: isFiltered)
        }
        .accessibilityIdentifier("host-tool-filter")
        .accessibilityValue(isFiltered ? "Filtered" : "All enabled tools shown")
    }
}

/// Keep the base symbol stable so changing the filter state doesn't replace
/// the open menu's presenting toolbar button.
private struct HostToolFilterLabel: View {
    let isFiltered: Bool

    var body: some View {
        Label("Filter Tools", systemImage: "line.3.horizontal.decrease")
            .symbolVariant(isFiltered ? .circle.fill : .none)
    }
}

struct HostDragRelocateDelegate: DropDelegate {
    let item: HostViewSection
    @Binding var current: String?

    func dropEntered(info _: DropInfo) {
        guard let current else { return }
        let visible = item.model.movableSections(inReplay: item.isReplay)
        guard let from = visible.firstIndex(where: { $0.sectionModel.service.name == current }),
              let to = visible.firstIndex(of: item) else { return }
        item.model.moveVisibleTool(current, by: to - from, inReplay: item.isReplay)
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info _: DropInfo) -> Bool {
        current = nil
        return true
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            HostView().environment(\.managedObjectContext, PersistenceController.preview.container.viewContext).environmentObject(HostViewModel.shared)
        }
    }
}

@MainActor @Observable
final class HostPageState {
    enum Mode {
        case guided, browsing, dismissed
    }

    struct LookupRequest {
        let url: URL?
        let options: HostToolPreferences
        let isDemo: Bool

        @MainActor
        func qualifiesForFreeDemo(in model: HostViewModel) -> Bool {
            guard CachedLookupPolicy.target(for: url) != nil else { return false }
            return !model.hasPaidTools(toolOverrides: options) || model.usesFreeCache(for: url, toolOverrides: options)
        }
    }

    var text = ""
    var toolOverrides = HostToolPreferences()
    private var hasSavedExample = false
    var mode: Mode {
        didSet {
            if mode != oldValue {
                if mode == .dismissed {
                    hasSavedExample = false
                    onboarding.clearComparisons()
                }
                defaults.set(mode == .dismissed, forKey: HostOnboardingPreferences.dismissedKey)
            }
        }
    }

    var onboardingPin: HostOnboardingPin = .bottom
    var onboarding: HostOnboardingFlow
    var onboardingReplay: Int
    private let defaults: UserDefaults
    var checkPrompts: HostCheckPrompts { HostCheckPrompts(defaults: defaults) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        onboarding = HostOnboardingFlow(defaults: defaults)
        onboardingReplay = defaults.integer(forKey: HostOnboardingPreferences.replayKey)
        let dismissed = defaults.bool(forKey: HostOnboardingPreferences.dismissedKey)
        let completed = defaults.bool(forKey: HostOnboardingPreferences.completedKey)
        mode = (dismissed || completed) && !defaults.bool(forKey: HostOnboardingPreferences.showFullKey) ? .dismissed : .guided
    }

    @MainActor
    func completeOnboarding() {
        defaults.set(true, forKey: HostOnboardingPreferences.completedKey)
        // Keep the guide available beside results without restarting it next launch.
        mode = .browsing
    }

    @MainActor
    func restartOnboarding(in model: HostViewModel) {
        defaults.set(false, forKey: HostOnboardingPreferences.completedKey)
        defaults.set(false, forKey: HostOnboardingPreferences.dismissedKey)
        mode = .guided
        onboarding.step = .welcome
        prepareGuide(in: model)
    }

    /// Opening a new session resets temporary controls without issuing another lookup.
    func prepareGuide(in model: HostViewModel) {
        hasSavedExample = false
        if model.lastLookupWasDemo {
            model.resetDemoPresentation()
        } else {
            if model.hasStartedLookup, !model.isQuerying { rememberExample(in: model) }
            if !hasSavedExample { model.previewDemoTools() }
        }
        // Only resume an investigation when this session has a usable example.
        if onboarding.step != .welcome, !hasExampleResults(in: model) {
            onboarding.step = .explore
        }
    }

    func finishPersonalLookup(in model: HostViewModel, outcome: HostViewModel.QueryOutcome) {
        if case .completed = outcome { toolOverrides = .init() }
        // The guide may have opened while these tools were still running.
        if mode != .dismissed, model.hasStartedLookup, !usesReplay(in: model) {
            rememberExample(in: model)
        }
    }

    func usesReplay(in model: HostViewModel) -> Bool {
        model.replaySections != nil && (hasSavedExample || model.lastLookupWasDemo)
    }

    /// Snapshot eligible regular lookups before editing the guide or running a personal query.
    func rememberExample(in model: HostViewModel) {
        if usesReplay(in: model) {
            hasSavedExample = true
            return
        }
        let sources = model.resultSections.filter(\.sectionModel.isExampleAttempt)
        guard !sources.isEmpty else { return }
        let copies = Dictionary(uniqueKeysWithValues: HostSectionModel.availableModels().map { ($0.service.name, $0) })
        let tools = sources.compactMap { section -> HostSectionModel? in
            let source = section.sectionModel
            guard let copy = copies[source.service.name] else { return nil }
            copy.copyResult(from: source)
            return copy
        }
        guard !tools.isEmpty else { return }
        // Reopening the case study reveals eligible results, including personally hidden tools.
        model.presentDemo(tools)
        hasSavedExample = true
    }

    func hasExampleResults(in model: HostViewModel) -> Bool {
        results(in: model, demo: true).contains(where: \.sectionModel.isExampleResult)
    }

    func results(in model: HostViewModel, demo: Bool) -> [HostViewSection] {
        guard demo else { return model.personalResults }
        // A replay is authoritative, even if every tool failed. Never backfill
        // a missing result from an older demo or a personal example.com lookup.
        if usesReplay(in: model) { return model.visibleReplaySections }
        // Wait for a complete snapshot before exposing any personal rows to guide actions.
        guard !model.isQuerying else { return [] }
        guard model.hasStartedLookup else {
            return model.replaySections == nil ? model.visibleSections : model.visibleReplaySections
        }
        // A regular lookup can already be showing eligible example.com rows.
        return model.visibleResultSections.filter(\.sectionModel.isExampleAttempt)
    }

    /// Capture the target and options together. A demo must never consume the user's next lookup.
    func lookupRequest(demo: Bool, preferences: HostToolPreferences, replay: Bool = false) -> LookupRequest {
        var options = toolOverrides
        if demo {
            if replay { options = .demoReplay }
            else { options.useDefaultRequestSettings(inheriting: preferences) }
        }
        let url = CachedLookupPolicy.inputURL(demo ? CachedLookupPolicy.exampleInput : text)
        return LookupRequest(url: url, options: options, isDemo: demo)
    }
}
