import CloudKit
import CoreData
import SwiftUI

@MainActor
struct CreditUsageView: View {
    @ObservedObject private var wallet: CreditWallet
    @State private var model: CreditUsageModel
    @State private var keyEdit: DataFeedKeyEdit?
    @State private var keyProvider: UsageKeyProvider?
    @State private var keyRemovalWarning: String?
    @State private var confirmsClear = false
    @State private var clearError: String?
    @Environment(\.scenePhase) private var scenePhase

    init(wallet: CreditWallet? = nil, toolID: String? = nil,
         period: CreditUsagePeriod = .week, anchor: Date = .now, selection: Date? = nil, metric: UsageMetric = .uses) {
        let wallet = wallet ?? StoreKitModel.shared.wallet
        self.wallet = wallet
        var loader: () async throws -> [CreditLedgerEntry] = { try await wallet.spendingHistory() }
        var usageLoader: () async throws -> [ToolUsageEvent] = { try await ToolUsageStore.history() }
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("UI-Testing"),
               arguments.contains("CreditUsage-Demo") || arguments.contains("WhoisUsage-Demo") {
                let whoisOnly = arguments.contains("WhoisUsage-Demo")
                loader = { CreditUsageDemo.entries().filter { !whoisOnly || $0.serviceID == "1" } }
                usageLoader = { whoisOnly ? CreditUsageDemo.whoisUses() : CreditUsageDemo.uses() }
            }
        #endif
        let model = CreditUsageModel(toolID: toolID, period: period, anchor: anchor,
                                     selection: selection, usageLoader: usageLoader, loader: loader)
        model.metric = metric
        _model = State(initialValue: model)
    }

    private var title: String {
        model.toolID.map { CreditToolUsage(id: $0).nameWithSource } ?? String(localized: "Usage")
    }

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                VStack(spacing: 12) {
                    Picker("Usage metric", selection: $model.metric) {
                        ForEach(UsageMetric.allCases) { metric in Text(metric.title).tag(metric) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("usage-metric")
                    Picker("Time period", selection: $model.period) {
                        ForEach(CreditUsagePeriod.allCases) { period in
                            Text(period.title).tag(period)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("credit-usage-period")
                    HStack {
                        Button { model.move(by: -1) } label: {
                            Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Previous period")
                        Spacer()
                        CreditUsageDateLabel(interval: model.report.interval, period: model.period)
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("credit-usage-date-range")
                        Spacer()
                        Button { model.move(by: 1) } label: {
                            Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Next period")
                        .disabled(!model.canMoveForward)
                    }
                    .buttonStyle(.borderless)
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
            }

            if model.currentStatus == .loading, model.currentLastUpdated == nil {
                Section { ProgressView("Loading usage…") }
            }
            if model.currentStatus == .failed {
                Section {
                    ContentUnavailableView {
                        Label("Usage unavailable", systemImage: "icloud.slash")
                    } description: {
                        Text(model.metric == .credits ? "Connect to the internet and sign in to iCloud, then try again." : "Tool use history could not be loaded. Try again.")
                    } actions: {
                        Button("Try Again") { Task { await model.reload() } }
                    }
                } footer: {
                    if let date = model.currentLastUpdated { Text("Showing usage last updated \(date, format: .dateTime).") }
                }
            }
            if model.currentLastUpdated != nil {
                Section {
                    CreditUsageSpendingCard(model: model)
                } footer: {
                    if let date = model.currentLastUpdated {
                        Text("Updated \(date, format: .dateTime.month().day().hour().minute())")
                    }
                }
                if model.toolID == nil {
                    Section(model.selectedBucket == nil ? "By Tool" : "Tools in Selection") {
                        ForEach(model.focusedTools) { tool in
                            NavigationLink {
                                CreditUsageView(wallet: wallet, toolID: tool.id,
                                                period: model.selectedBucket == nil ? model.period : (model.detailPeriod ?? model.period),
                                                anchor: model.selectedBucket?.start ?? model.anchor,
                                                selection: model.period == .day ? model.selectedBucket?.start : nil, metric: model.metric)
                            } label: {
                                toolRow(tool)
                            }
                            .accessibilityIdentifier("credit-usage-tool-\(tool.id)")
                        }
                        if model.focusedTools.isEmpty { Text(model.metric == .uses ? "No tool uses in this period." : "No credits spent in this period.").foregroundStyle(.secondary) }
                    }
                }
                if model.metric == .uses {
                    ToolUsageActivitySection(events: model.focusedUsageEvents)
                } else {
                    CreditUsageActivitySection(entries: model.focusedEntries)
                }
            }
            UsageAPIKeysSection(editKey: editKey)
            Section {
                Text("Tool uses count completed lookups, including cached results, personal API keys, and free tools. Opening a saved result does not add a use. Older feed history is preserved; tools without previous tracking start counting with this update.")
                Text("Only completed credit charges appear here. Failed lookups, cached results, personal API keys, and released reservations use no credits. Purchases and subscription grants are not spending.")
                Text("Tool use history is available offline and syncs with iCloud when available. Credit history requires iCloud. The histories can update at different times. Older credit charges may not identify a tool; older tool counts retain their original recording behavior.")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 12, for: .scrollContent)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let id = model.toolID {
                ToolbarItem(placement: .principal) {
                    let tool = CreditToolUsage(id: id)
                    HostServiceTitle(serviceName: tool.name, sourceName: tool.sourceLabel)
                        .font(.headline)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu("Usage options", systemImage: "ellipsis") {
                    Menu("API Keys", systemImage: "key") {
                        ForEach(UsageKeyProvider.allCases) { provider in
                            Button { editKey(provider) } label: { Text(provider.title) }
                        }
                    }
                    Button("Clear Tool Use History", systemImage: "trash", role: .destructive) { confirmsClear = true }
                }
                Button("Current") { model.showCurrent() }
                    .accessibilityIdentifier("credit-usage-current")
            }
        }
        .sheet(item: $keyProvider, onDismiss: {
            keyRemovalWarning = keyEdit?.removalWarning
            keyEdit = nil
        }) { provider in
            UIViewControllerView(DataFeedUserApiKeyController(subscriber: provider.feed))
        }
        .alert("Scheduled queries may use credits", isPresented: Binding(
            get: { keyRemovalWarning != nil }, set: { if !$0 { keyRemovalWarning = nil } }
        )) {
            Button("OK") { keyRemovalWarning = nil }
        } message: { Text(keyRemovalWarning ?? "") }
        .confirmationDialog("Clear tool use history?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear Tool Use History", role: .destructive) {
                Task {
                    do {
                        try await ToolUsageStore.clear(toolID: model.toolID)
                        await model.reloadUses()
                    } catch { clearError = error.localizedDescription }
                }
            }
        } message: {
            Text(model.toolID == nil
                ? "This removes all tool use history, across all dates and synced devices. Credit charges and your balance are kept."
                : "This removes all recorded uses for this tool, across all dates and synced devices. Credit charges and your balance are kept.")
        }
        .alert("Unable to clear usage", isPresented: Binding(get: { clearError != nil }, set: { if !$0 { clearError = nil } })) {
            Button("OK") { clearError = nil }
        } message: { Text(clearError ?? "") }
        .refreshable { await model.reload() }
        .onReceive(NotificationCenter.default.publisher(for: ToolUsageStore.didChange)) { _ in
            Task { await model.reloadUses() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange)) { _ in
            Task { await model.reloadUses() }
        }
        .task(id: wallet.spendingRevision) { await model.reload() }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            model.reset()
            Task { await model.reload() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.reload() } }
        }
    }

    private func editKey(_ provider: UsageKeyProvider) {
        keyEdit = DataFeedKeyEdit(provider.feed)
        keyProvider = provider
    }

    private func toolRow(_ tool: CreditToolUsage) -> some View {
        let otherAvailable = model.metric == .uses ? model.lastUpdated != nil : model.usageLastUpdated != nil
        let total = model.selectedBucket.map { model.metric.value($0) } ?? (model.metric == .uses ? model.report.uses : model.report.credits)
        let colorIndex = model.chart.series.first { $0.id == tool.id }?.colorIndex ?? 3
        return CreditUsageToolRow(tool: tool, metric: model.metric, otherAvailable: otherAvailable,
                                  total: total, colorIndex: colorIndex)
    }
}

private struct CreditUsageDateLabel: View {
    let interval: DateInterval
    let period: CreditUsagePeriod

    var body: some View {
        switch period {
        case .day: Text(interval.start, format: .dateTime.month().day().year())
        case .week: Text(interval.start ..< interval.end.addingTimeInterval(-1), format: .interval.day().month().year())
        case .month: Text(interval.start, format: .dateTime.month(.wide).year())
        case .year: Text(interval.start, format: .dateTime.year())
        }
    }
}

private struct CreditUsageToolRow: View {
    let tool: CreditToolUsage
    let metric: UsageMetric
    let otherAvailable: Bool
    let total: Int
    let colorIndex: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HostServiceTitle(serviceName: tool.name, sourceName: tool.sourceLabel)
                Spacer()
                Text("\(metric.value(tool).formatted()) \(metric.unit)").foregroundStyle(.secondary).monospacedDigit()
            }
            ProgressView(value: Double(metric.value(tool)), total: Double(max(1, total)))
                .tint(CreditUsagePalette.color(colorIndex))
                .accessibilityHidden(true)
            Group {
                if !otherAvailable { Text(metric == .uses ? "Credit history unavailable" : "Tool use history unavailable") } else if metric == .uses { Text("\(tool.credits.formatted()) credits spent") } else { Text("\(tool.uses.formatted()) tool uses") }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

private struct CreditUsageActivitySection: View {
    let entries: [CreditLedgerEntry]
    var body: some View {
        Section("Recent Charges") {
            ForEach(Array(entries.prefix(20)), id: \.id) { entry in
                let tool = CreditToolUsage(id: CreditUsageReport.toolID(for: entry))
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        HostServiceTitle(serviceName: tool.name, sourceName: tool.sourceLabel)
                        Text(entry.spentAt ?? entry.createdAt, format: .dateTime.month().day().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(entry.amount.formatted()) credits").monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("credit-usage-charge-\(entry.id)")
            }
            if entries.isEmpty { Text("No charged lookups.").foregroundStyle(.secondary) }
        }
    }
}

#if DEBUG
    private enum CreditUsageDemo {
        static func whoisUses() -> [ToolUsageEvent] {
            entries().filter { $0.serviceID == "1" }.flatMap { entry in
                [ToolUsageEvent(id: "use-" + entry.id, toolID: "1", date: entry.createdAt),
                 ToolUsageEvent(id: "direct-" + entry.id, toolID: "directWhois", date: entry.createdAt)]
            }
        }

        static func uses() -> [ToolUsageEvent] {
            let charges = entries().map { ToolUsageEvent(id: "use-" + $0.id, toolID: $0.serviceID!, date: $0.createdAt) }
            let free = charges.enumerated().flatMap { index, event in
                [ToolUsageEvent(id: "cached-\(index)", toolID: event.toolID, date: event.date),
                 ToolUsageEvent(id: "free-\(index)", toolID: index.isMultiple(of: 2) ? "familyDNS" : "localDNS", date: event.date)]
            }
            return charges + free
        }

        static func entries() -> [CreditLedgerEntry] {
            let calendar = Calendar.current
            let start = calendar.dateInterval(of: .weekOfYear, for: .now)!.start
            return (0 ..< 7).flatMap { day -> [CreditLedgerEntry] in
                let date = calendar.date(byAdding: .day, value: day, to: start)!
                let services: [String] = ["1", "26", "20", "8", "webRisk"]
                return (0 ..< 24).flatMap { hour -> [CreditLedgerEntry] in
                    let time = calendar.date(byAdding: .hour, value: hour, to: date)!
                    guard time <= .now else { return [] }
                    return services.enumerated().compactMap { index, service -> CreditLedgerEntry? in
                        guard (hour + index + day) % 4 == 0 else { return nil }
                        let amount = ((day + hour + index) % 5 + 1) * (index + 1) * 8
                        return CreditLedgerEntry(id: "demo-\(day)-\(hour)-\(service)", amount: amount,
                                                 kind: .spent, revoked: false, createdAt: time, serviceID: service, spentAt: time)
                    }
                }
            }
        }
    }
#endif

private enum UsageKeyProvider: String, CaseIterable, Identifiable {
    case whois, webRisk, treg
    var id: Self {
        self
    }

    var title: LocalizedStringResource {
        switch self {
        case .whois: "WhoisXML API Key"
        case .webRisk: "Google Web Risk API Key"
        case .treg: "Treg API Key"
        }
    }

    var feed: DataFeedPurchaseProtocol {
        switch self {
        case .whois: WhoisXml.current
        case .webRisk: GoogleWebRisk.current
        case .treg: Treg.current
        }
    }
}

private struct UsageAPIKeysSection: View {
    let editKey: (UsageKeyProvider) -> Void

    var body: some View {
        Section {
            ForEach(UsageKeyProvider.allCases) { provider in
                Button { editKey(provider) } label: {
                    HStack {
                        Text(provider.title)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("usage-api-key-" + provider.rawValue)
            }
        } header: { Text("Data Feeds") }
            footer: { Text("Use your own API keys without spending NetUtils credits. Completed lookups still count as tool uses.") }
    }
}

private struct ToolUsageActivitySection: View {
    let events: [ToolUsageEvent]

    var body: some View {
        Section("Recent Tool Uses") {
            ForEach(Array(events.prefix(20))) { event in
                let tool = CreditToolUsage(id: event.toolID)
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        HostServiceTitle(serviceName: tool.name, sourceName: tool.sourceLabel)
                        Text(event.date, format: .dateTime.month().day().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("1 use").foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("tool-usage-event-\(event.id)")
            }
            if events.isEmpty { Text("No tool uses.").foregroundStyle(.secondary) }
        }
    }
}
