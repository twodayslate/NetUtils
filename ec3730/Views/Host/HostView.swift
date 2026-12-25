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
    @ObservedObject private var store = StoreKitModel.shared
    @Namespace private var onboardingTransition

    @State var dragging: HostViewSection?

    @Bindable var draft: HostPageState

    init(draft: HostPageState = HostPageState()) {
        self.draft = draft
    }

    @State var dismissKeyboard = UUID()
    var defaultUrl = CachedLookupPolicy.exampleInput

    @State var showErrors = false
    @State var errors: [Error]?
    @State private var showHistory = false
    @State private var showToolSettings = false
    @State private var showQueryTools = false
    @State private var showGuide = false
    @State private var showToolOnboarding = false
    @State private var showCreditPlans = false
    @State private var scheduledQuery: ScheduledQuery?
    @State private var queryBarHeight: CGFloat = 0
    @State private var queryEdgeInteraction = UIScrollEdgeElementContainerInteraction()
    @AppStorage(HostToolPreferences.defaultsKey) private var toolDefaults = HostToolPreferences()
    @AppStorage(HostOnboardingPreferences.showFullKey) private var showFullOnboarding = false
    @AppStorage(HostOnboardingPreferences.replayKey) private var onboardingReplay = 0
    @State private var focusDomainRequest: UUID?

    @StateObject var demoSheetModel = DemoSheet()

    private var lookupURL: URL? {
        CachedLookupPolicy.inputURL(isOnboardingDemo ? CachedLookupPolicy.exampleInput : draft.text, defaultText: defaultUrl)
    }

    private var isOnboardingDemo: Bool {
        draft.showsOnboarding && draft.onboarding.step != .personalize && (showsStart || !draft.showsTools)
    }

    private var lookupToolOverrides: HostToolPreferences {
        var options = draft.toolOverrides
        if isOnboardingDemo { options.useDefaultRequestSettings(inheriting: toolDefaults) }
        return options
    }

    private var hasLookupContent: Bool {
        model.hasStartedLookup || model.sections.contains { $0.sectionModel.latestData != nil }
    }

    private var hasExampleResults: Bool {
        model.sections.contains {
            $0.sectionModel.latestData != nil
                && $0.sectionModel.latestQueriedUrl?.host?.lowercased() == CachedLookupPolicy.exampleInput
        }
    }

    private var usesOnlyFreeTools: Bool { !model.hasPaidTools(toolOverrides: draft.toolOverrides) }

    private var showsStart: Bool {
        showFullOnboarding || (!hasLookupContent && !draft.showsTools && !model.sections.isEmpty)
    }

    private var listPreamble: AnyView? {
        if showsStart || model.sections.isEmpty || model.visibleSections.isEmpty || !hasLookupContent {
            return AnyView(preambleContent)
        }
        return nil
    }

    private var preambleContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if showsStart {
                HostStartView(flow: draft.onboarding, usesOnlyFreeTools: usesOnlyFreeTools, creditBalance: store.creditBalance,
                              estimatedPaidCost: draft.onboarding.allToolsEstimate(preferences: toolDefaults, overrides: draft.toolOverrides),
                              hasSubscription: store.owns(.credits), isQuerying: model.isQuerying,
                              enablePaidTools: enablePaidTools, viewPlans: { showCreditPlans = true },
                              focusDomain: enterOwnDomain, continueWithFreeTools: continueWithFreeTools,
                              skip: skipOnboarding) {
                    showGuide = true
                } browseTools: {
                    resumeFromOnboarding()
                    draft.showsTools = true
                }
            } else if model.sections.isEmpty {
                ContentUnavailableView {
                    Label("No Enabled Tools", systemImage: "wrench.and.screwdriver")
                } description: {
                    Text("Enable a tool to include it in lookups.")
                } actions: {
                    Button("Manage Tools") { showToolSettings = true }
                }
            } else if model.visibleSections.isEmpty {
                ContentUnavailableView {
                    Label("All Tools Hidden", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("Enabled tools still run during lookups.")
                } actions: {
                    Button("Show All Tools") { model.hiddenTools = [] }
                }
            }
            if !showFullOnboarding, !hasLookupContent, draft.showsTools {
                HStack {
                    Text("Tools").font(.title2.bold())
                    Spacer()
                    Button("Back to Start") { draft.showsTools = false }
                        .accessibilityIdentifier("host-back-to-start")
                }
            }
        }
    }

    var body: some View {
        let requestOptions = lookupToolOverrides
        let queryBar = HostLookupBarView(text: isOnboardingDemo ? .constant(CachedLookupPolicy.exampleInput) : $draft.text,
                                         defaultText: defaultUrl, isQuerying: model.isQuerying,
                                         creditBalance: store.creditBalance,
                                         isServerCached: model.usesFreeCache(for: lookupURL, toolOverrides: requestOptions),
                                         usesOnlyFreeTools: usesOnlyFreeTools, isOnboardingDemo: isOnboardingDemo,
                                         focusRequest: $focusDomainRequest,
                                         creditTools: model.sections.map {
                                             HostCreditToolCost(name: $0.sectionModel.title, sourceName: $0.sectionModel.sourceLabel, credits: $0.sectionModel.creditCost(for: lookupURL, configuration: $0.sectionModel.service.hostTool.map { requestOptions.configuration(for: $0, inheriting: toolDefaults) }))
                                         }, configureTools: { showQueryTools = true }, explainMissingData: { showToolOnboarding = true }, scheduleQuery: {
                                             guard let url = lookupURL else {
                                                 errors = [URLError(.badURL)]
                                                 showErrors = true
                                                 return
                                             }
                                             scheduledQuery = ScheduledQuery(url: url, nextRun: Date(timeIntervalSinceNow: 3600),
                                                                             model: model, overrides: draft.toolOverrides)
                                         }) {
            Task { await lookup() }
        }
        ZStack {
            // Retain the results controller when the guide expands.
            if !showsStart || hasLookupContent {
                HostResultsList(sections: hasLookupContent || draft.showsTools ? model.visibleSections : [],
                                preamble: showsStart ? nil : listPreamble, header: { section in
                                    AnyView(section.listHeader
                                        .environment(\.hostUsesFreeCache, section.sectionModel.usesFreeCache(for: lookupURL, configuration: model.configuration(for: section.sectionModel, overrides: requestOptions)))
                                        .environment(\.hostToolCreditCost, section.sectionModel.creditCost(for: lookupURL, configuration: model.configuration(for: section.sectionModel, overrides: requestOptions)))
                                        .onDrag {
                                            dragging = section
                                            return NSItemProvider(item: String(section.id) as NSString, typeIdentifier: "com.twodayslate.netutils.hostview.header")
                                        }
                                        .onDrop(of: ["com.twodayslate.netutils.hostview.header"], delegate: HostDragRelocateDelegate(item: section, listData: $model.sections, current: $dragging)))
                                }, lookupURL: lookupURL, toolOverrides: requestOptions, demoSheet: demoSheetModel,
                                bottomOverlayHeight: queryBarHeight, bottomEdgeInteraction: queryEdgeInteraction,
                                isCoveredByOnboarding: showsStart)
                    // Keep the indicator at the outer edge, including beside a tab sidebar.
                    .ignoresSafeArea(.container)
                    .allowsHitTesting(!showsStart)
                    .accessibilityHidden(showsStart)
                    .transition(.identity)
            }
            if showsStart {
                ScrollView {
                    preambleContent
                        .padding(.horizontal, 16)
                        .padding(.vertical, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                .accessibilityIdentifier("host-onboarding-scroll")
                .id(draft.onboarding.step)
                .background(Color(uiColor: .systemGroupedBackground))
                .matchedGeometryEffect(id: "host-onboarding", in: onboardingTransition,
                                       properties: reduceMotion ? [] : .frame)
                .transition(.opacity)
                .zIndex(1)
            }
            if hasLookupContent, draft.showsOnboarding, !showsStart {
                HostOnboardingOverlay(pinnedEdge: $draft.onboardingPin,
                                      transitionNamespace: onboardingTransition,
                                      step: draft.onboarding.step,
                                      usesOnlyFreeTools: usesOnlyFreeTools,
                                      hasExampleResults: hasExampleResults,
                                      isQuerying: model.isQuerying,
                                      selectExample: selectExample,
                                      expand: { showFullOnboarding = true },
                                      continueGuide: {
                                          showFullOnboarding = true
                                      },
                                      finish: { draft.showsOnboarding = false })
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.46, dampingFraction: 0.88),
                   value: showsStart)
        .safeAreaBar(edge: .bottom, spacing: 0) {
            Group {
                if showsStart {
                    queryBar
                } else {
                    HostScrollEdgeBar(interaction: queryEdgeInteraction) { queryBar }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { queryBarHeight = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("host-query-bar")
        }
        .background(Color(UIColor.systemGroupedBackground))
        .task { draft.onboarding.prepareTools() }
        .onChange(of: onboardingReplay, initial: true) { _, replay in
            guard draft.onboardingReplay != replay else { return }
            draft.onboardingReplay = replay
            draft.onboarding.step = .explore
            draft.showsOnboarding = true
        }
        .navigationBarTitle("Host Information", displayMode: .inline)
        .toolbar {
            if showFullOnboarding, hasLookupContent {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Results", systemImage: "pip.enter", action: resumeFromOnboarding)
                        .accessibilityLabel("Back to Results")
                        .accessibilityIdentifier("host-return-to-results")
                }
            }
            ToolbarItem(id: "host-tool-filter", placement: .topBarTrailing) {
                HostToolFilterMenu(showSettings: $showToolSettings, showToolOnboarding: $showToolOnboarding) {
                    if hasLookupContent, !showFullOnboarding {
                        draft.showsOnboarding = true
                    } else {
                        showGuide = true
                    }
                }
            }
            ToolbarItem(placement: .navigationBarTrailing, content: {
                Button {
                    showHistory = true
                } label: {
                    Image(systemName: "clock")
                }
                .accessibilityLabel("History")
                .accessibilityIdentifier("host-query-history")
            })
        }
        .sheet(item: $demoSheetModel.model) { model in
            HostViewSectionFocusView(model: model.demoModel, url: model.demoUrl, date: model.demoDate)
        }
        .sheet(isPresented: $showGuide) {
            HostGuideView()
        }
        .sheet(isPresented: $showToolOnboarding) {
            HostToolOnboardingView(isQuerying: model.isQuerying, usesOnlyFreeTools: usesOnlyFreeTools,
                                   creditBalance: store.creditBalance,
                                   estimatedPaidCost: draft.onboarding.allToolsEstimate(preferences: toolDefaults, overrides: draft.toolOverrides),
                                   hasSubscription: store.owns(.credits)) { freeOnly in
                model.applyToolPreset(freeOnly: freeOnly)
                draft.toolOverrides.includeAllTools()
            }
        }
        .sheet(isPresented: $showCreditPlans) {
            HostOnboardingPlansView(usesOnlyFreeTools: usesOnlyFreeTools) {
                if usesOnlyFreeTools { enablePaidTools() }
                showCreditPlans = false
            }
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
        .alert("Error", isPresented: $showErrors, presenting: errors, actions: { _ in
            // Button("Okay", role: .cancel) {}
        }, message: { errors in
            let description = Array(Set(errors.map(\.localizedDescription))).joined(separator: "\n")

            Text(description)
        })
    }

    /// query and set errors (if applicable)  upon completion
    func lookup() async {
        await query { errors in
            guard errors.isEmpty else {
                self.errors = errors
                showErrors = true
                return
            }
        }
    }

    func cancel() {
        model.cancel()
    }

    private func resumeFromOnboarding() {
        guard showFullOnboarding else { return }
        showFullOnboarding = false
        draft.showsTools = false
        draft.showsOnboarding = true
    }

    private func enablePaidTools() {
        model.applyToolPreset(freeOnly: false)
        draft.toolOverrides.includeAllTools()
    }

    private func enterOwnDomain() {
        resumeFromOnboarding()
        draft.showsTools = true
        focusDomainRequest = UUID()
    }

    private func continueWithFreeTools() {
        guard !model.isQuerying else { return }
        model.applyToolPreset(freeOnly: true)
        draft.toolOverrides.includeAllTools()
        enterOwnDomain()
        draft.showsOnboarding = false
    }

    private func skipOnboarding() {
        resumeFromOnboarding()
        draft.showsTools = true
        draft.showsOnboarding = false
    }

    @MainActor
    private func selectExample(_ input: String) {
        guard !model.isQuerying,
              let url = CachedLookupPolicy.inputURL(input),
              CachedLookupPolicy.target(for: url) != nil else { return }
        draft.text = input
        draft.onboarding.exampleInput = input
        draft.selectedExample = input
        draft.toolOverrides.useDefaultRequestSettings(inheriting: toolDefaults)
        if hasLookupContent, !showFullOnboarding {
            Task { await lookup() }
        }
    }

    /// iOS 15 todo: https://www.hackingwithswift.com/quick-start/swiftui/how-to-take-action-when-the-user-submits-a-textfield
    @MainActor
    func query(completion block: (([Error]) -> Void)? = nil) async {
        guard let url = lookupURL else {
            errors = [URLError(.badURL)]
            showErrors = true
            return
        }

        let wasShowingFullOnboarding = showFullOnboarding
        let isDemoLookup = isOnboardingDemo
        let requestOptions = lookupToolOverrides
        if isDemoLookup {
            // Keep step 1 visible while loading; results reveal step 2 only after completion.
            showFullOnboarding = true
            draft.showsTools = false
        } else {
            resumeFromOnboarding()
        }
        let keepsExampleOptions = isDemoLookup || draft.selectedExample.map { CachedLookupPolicy.inputURL($0) == url } == true
            && model.sections.allSatisfy {
                model.configuration(for: $0.sectionModel, overrides: draft.toolOverrides)?.usesDefaultRequestSettings != false
            }
        await model.query(url: url, toolOverrides: requestOptions, completion: { outcome in
            let actualErrors = outcome.errors.filter {
                if let se = $0 as? MoreStoreKitError {
                    return se != .NotPurchased
                }
                return true
            }

            if case .completed = outcome {
                if isDemoLookup {
                    let hasResults = model.sections.contains { $0.sectionModel.latestData != nil }
                    draft.onboarding.completeDemoLookup(url: url, hasResults: hasResults)
                    showFullOnboarding = draft.onboarding.step == .explore
                }
                draft.toolOverrides = .init()
                if keepsExampleOptions {
                    draft.toolOverrides.useDefaultRequestSettings(inheriting: toolDefaults)
                }
                var datas = Set<HostData>()
                for section in model.sections {
                    if let str = section.sectionModel.dataToCopy, let data = str.data(using: .utf8) {
                        datas.insert(HostData(context: PersistenceController.shared.container.viewContext, service: section.sectionModel.service, data: data))
                    }
                }
                let group = HostDataGroup(context: PersistenceController.shared.container.viewContext, url: url, data: datas)
                try? group.managedObjectContext?.save()
            } else if wasShowingFullOnboarding {
                showFullOnboarding = true
            }

            block?(actualErrors)
        })
    }
}

private struct HostToolFilterMenu: View {
    @EnvironmentObject private var model: HostViewModel
    @Binding var showSettings: Bool
    @Binding var showToolOnboarding: Bool
    let showGuide: () -> Void

    private var isFiltered: Bool {
        model.visibleSections.count != model.sections.count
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
                ForEach(model.sections) { section in
                    let name = section.sectionModel.service.name
                    Toggle(isOn: Binding(
                        get: { !model.hiddenTools.contains(name) },
                        set: { isVisible in
                            withAnimation { model.setToolVisibility(name, isVisible: isVisible) }
                        }
                    )) {
                        HostServiceTitle(serviceName: section.sectionModel.title,
                                         sourceName: section.sectionModel.sourceLabel)
                    }
                    .accessibilityIdentifier("host-tool-visibility-\(name)")
                    .menuActionDismissBehavior(.disabled)
                }
                Button("Show All Tools") {
                    withAnimation { model.hiddenTools = [] }
                }
                .menuActionDismissBehavior(.disabled)
            } header: {
                Text("Shown Tools · Hidden tools still run")
            }
        } label: {
            HostToolFilterLabel()
        }
        .accessibilityIdentifier("host-tool-filter")
        .accessibilityValue(isFiltered ? "Filtered" : "All enabled tools shown")
    }
}

/// Keep the base symbol stable so changing the filter state doesn't replace
/// the open menu's presenting toolbar button.
private struct HostToolFilterLabel: View {
    @EnvironmentObject private var model: HostViewModel

    var body: some View {
        let isFiltered = model.visibleSections.count != model.sections.count
        Label("Filter Tools", systemImage: "line.3.horizontal.decrease")
            .symbolVariant(isFiltered ? .circle.fill : .none)
    }
}

struct HostDragRelocateDelegate: DropDelegate {
    let item: HostViewSection
    @Binding var listData: [HostViewSection]
    @Binding var current: HostViewSection?

    func dropEntered(info: DropInfo) {
        print("drop entered", info.location, current?.id ?? "none", item.id)
        if current == nil {
            current = item
        }

        guard let current = current else {
            return
        }

        if item.id != current.id {
            let from = listData.firstIndex(of: current)!
            let to = listData.firstIndex(of: item)!
            if listData[to] != current {
                listData.move(fromOffsets: IndexSet(integer: from),
                              toOffset: to > from ? to + 1 : to)
            }
        }
        print("drop entered done")
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info _: DropInfo) -> Bool {
        print("perform drop", current?.id ?? "none")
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

@Observable
final class HostPageState {
    var text = ""
    var toolOverrides = HostToolPreferences()
    var showsTools = false
    var showsOnboarding = true
    var onboardingPin: HostOnboardingPin = .bottom
    var selectedExample: String?
    var onboarding = HostOnboardingFlow()
    var onboardingReplay: Int?
}
