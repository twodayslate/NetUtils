import CloudKit
import SwiftUI

@MainActor
struct CreditUsageView: View {
    @ObservedObject private var wallet: CreditWallet
    @State private var model: CreditUsageModel
    @Environment(\.scenePhase) private var scenePhase

    init(wallet: CreditWallet? = nil, toolID: String? = nil,
         period: CreditUsagePeriod = .week, anchor: Date = .now, selection: Date? = nil) {
        let wallet = wallet ?? StoreKitModel.shared.wallet
        self.wallet = wallet
        var loader: () async throws -> [CreditLedgerEntry] = { try await wallet.spendingHistory() }
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("UI-Testing"),
               ProcessInfo.processInfo.arguments.contains("CreditUsage-Demo") {
                loader = { CreditUsageDemo.entries() }
            }
        #endif
        _model = State(initialValue: CreditUsageModel(toolID: toolID, period: period, anchor: anchor,
                                                      selection: selection, loader: loader))
    }

    private var title: String {
        model.toolID.map { CreditToolUsage(id: $0).name } ?? String(localized: "Credit Usage")
    }

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                VStack(spacing: 8) {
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

            if model.status == .loading, model.lastUpdated == nil {
                Section { ProgressView("Loading credit usage…") }
            }
            if model.status == .failed {
                Section {
                    ContentUnavailableView {
                        Label("Usage unavailable", systemImage: "icloud.slash")
                    } description: {
                        Text("Connect to the internet and sign in to iCloud, then try again.")
                    } actions: {
                        Button("Try Again") { Task { await model.reload() } }
                    }
                } footer: {
                    if let date = model.lastUpdated { Text("Showing usage last updated \(date, format: .dateTime).") }
                }
            }
            if model.lastUpdated != nil {
                Section {
                    CreditUsageSpendingCard(model: model)
                } footer: {
                    if let date = model.lastUpdated {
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
                                                selection: model.period == .day ? model.selectedBucket?.start : nil)
                            } label: {
                                CreditUsageToolRow(tool: tool, total: model.selectedBucket?.credits ?? model.report.credits,
                                                   colorIndex: model.chart.series.first { $0.id == tool.id }?.colorIndex ?? 3)
                            }
                            .accessibilityIdentifier("credit-usage-tool-\(tool.id)")
                        }
                        if model.focusedTools.isEmpty { Text("No credits spent in this period.").foregroundStyle(.secondary) }
                    }
                }
                CreditUsageActivitySection(entries: model.focusedEntries)
            }
            Section {
                Text("Only completed credit charges appear here. Failed lookups, cached results, personal API keys, and released reservations use no credits. Purchases and subscription grants are not spending.")
                Text("Usage is read from your private iCloud credit wallet and includes charges from your other devices. Older charges may not identify a tool. Request counts in Data Feeds are separate.")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 12, for: .scrollContent)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Current") { model.showCurrent() }
                .accessibilityIdentifier("credit-usage-current")
        }
        .refreshable { await model.reload() }
        .task(id: wallet.spendingRevision) { await model.reload() }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            model.reset()
            Task { await model.reload() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.reload() } }
        }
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
    let total: Int
    let colorIndex: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tool.name)
                Spacer()
                Text("\(tool.credits.formatted()) credits").foregroundStyle(.secondary).monospacedDigit()
            }
            ProgressView(value: Double(tool.credits), total: Double(max(1, total)))
                .tint(CreditUsagePalette.color(colorIndex))
                .accessibilityHidden(true)
            Text("\(tool.lookups.formatted()) charged lookups").font(.caption).foregroundStyle(.secondary)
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
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(CreditToolUsage(id: CreditUsageReport.toolID(for: entry)).name)
                        Text(entry.spentAt ?? entry.createdAt, format: .dateTime.month().day().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(entry.amount.formatted()) credits").monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            if entries.isEmpty { Text("No charged lookups.").foregroundStyle(.secondary) }
        }
    }
}

#if DEBUG
    private enum CreditUsageDemo {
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
