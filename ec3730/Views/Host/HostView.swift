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
    @ObservedObject private var store = StoreKitModel.shared

    @State var dragging: HostViewSection?

    @Bindable var draft: HostPageState

    init(draft: HostPageState = HostPageState()) {
        self.draft = draft
    }

    @State var dismissKeyboard = UUID()
    var defaultUrl = "google.com"

    @State var showErrors = false
    @State var errors: [Error]?
    @State private var showHistory = false
    @State private var showToolSettings = false
    @State private var showQueryTools = false
    @State private var scheduledQuery: ScheduledQuery?
    @State private var queryBarHeight: CGFloat = 0
    @State private var queryEdgeInteraction = UIScrollEdgeElementContainerInteraction()
    @AppStorage(HostToolPreferences.defaultsKey) private var toolDefaults = HostToolPreferences()

    @StateObject var demoSheetModel = DemoSheet()

    private var lookupURL: URL? { CachedLookupPolicy.inputURL(draft.text, defaultText: defaultUrl) }

    private var listPreamble: AnyView? {
        if model.sections.isEmpty {
            return AnyView(ContentUnavailableView {
                Label("No Enabled Tools", systemImage: "wrench.and.screwdriver")
            } description: {
                Text("Enable a tool to include it in lookups.")
            } actions: {
                Button("Manage Tools") { showToolSettings = true }
            })
        }
        if model.visibleSections.isEmpty {
            return AnyView(ContentUnavailableView {
                Label("All Tools Hidden", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("Enabled tools still run during lookups.")
            } actions: {
                Button("Show All Tools") { model.hiddenTools = [] }
            })
        }
        return nil
    }

    var body: some View {
        HostResultsList(sections: model.visibleSections, preamble: listPreamble, header: { section in
            AnyView(section.listHeader
                .environment(\.hostUsesFreeCache, section.sectionModel.usesFreeCache(for: lookupURL, configuration: model.configuration(for: section.sectionModel, overrides: draft.toolOverrides)))
                .environment(\.hostToolCreditCost, section.sectionModel.creditCost(for: lookupURL, configuration: model.configuration(for: section.sectionModel, overrides: draft.toolOverrides)))
                .onDrag {
                    dragging = section
                    return NSItemProvider(item: String(section.id) as NSString, typeIdentifier: "com.twodayslate.netutils.hostview.header")
                }
                .onDrop(of: ["com.twodayslate.netutils.hostview.header"], delegate: HostDragRelocateDelegate(item: section, listData: $model.sections, current: $dragging)))
        }, lookupURL: lookupURL, toolOverrides: draft.toolOverrides, demoSheet: demoSheetModel,
        bottomOverlayHeight: queryBarHeight, bottomEdgeInteraction: queryEdgeInteraction)
            // Let UIKit draw behind the bars and inset cell content. The scroll
            // indicator stays at the outer edge, including beside a tab sidebar.
            .ignoresSafeArea(.container)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                HostScrollEdgeBar(interaction: queryEdgeInteraction) {
                    HostLookupBarView(text: $draft.text, defaultText: defaultUrl, isQuerying: model.isQuerying,
                                      creditBalance: store.creditBalance,
                                      isServerCached: model.usesFreeCache(for: lookupURL, toolOverrides: draft.toolOverrides),
                                      creditTools: model.sections.map {
                                          HostCreditToolCost(name: $0.sectionModel.title, sourceName: $0.sectionModel.sourceLabel, credits: $0.sectionModel.creditCost(for: lookupURL, configuration: $0.sectionModel.service.hostTool.map { draft.toolOverrides.configuration(for: $0, inheriting: toolDefaults) }))
                                      }, configureTools: { showQueryTools = true }, scheduleQuery: {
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
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { queryBarHeight = $0 }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("host-query-bar")
            }
            .background(Color(UIColor.systemGroupedBackground))
            .navigationBarTitle("Host Information", displayMode: .inline)
            .toolbar {
                ToolbarItem(id: "host-tool-filter", placement: .topBarTrailing) {
                    HostToolFilterMenu(showSettings: $showToolSettings)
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

    /// iOS 15 todo: https://www.hackingwithswift.com/quick-start/swiftui/how-to-take-action-when-the-user-submits-a-textfield
    @MainActor
    func query(completion block: (([Error]) -> Void)? = nil) async {
        guard let url = lookupURL else {
            errors = [URLError(.badURL)]
            showErrors = true
            return
        }

        await model.query(url: url, toolOverrides: draft.toolOverrides, completion: { outcome in
            let actualErrors = outcome.errors.filter {
                if let se = $0 as? MoreStoreKitError {
                    return se != .NotPurchased
                }
                return true
            }

            if case .completed = outcome {
                draft.toolOverrides = .init()
                var datas = Set<HostData>()
                for section in model.sections {
                    if let str = section.sectionModel.dataToCopy, let data = str.data(using: .utf8) {
                        datas.insert(HostData(context: PersistenceController.shared.container.viewContext, service: section.sectionModel.service, data: data))
                    }
                }
                let group = HostDataGroup(context: PersistenceController.shared.container.viewContext, url: url, data: datas)
                try? group.managedObjectContext?.save()
            }

            block?(actualErrors)
        })
    }
}

private struct HostToolFilterMenu: View {
    @EnvironmentObject private var model: HostViewModel
    @Binding var showSettings: Bool

    private var isFiltered: Bool {
        model.visibleSections.count != model.sections.count
    }

    var body: some View {
        Menu {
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
}
