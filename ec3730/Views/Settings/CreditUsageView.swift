import Charts
import CloudKit
import SwiftUI

@MainActor
struct CreditUsageView: View {
    @ObservedObject private var wallet: CreditWallet
    @State private var model: CreditUsageModel
    @Environment(\.scenePhase) private var scenePhase

    init(wallet: CreditWallet? = nil, toolID: String? = nil,
         period: CreditUsagePeriod = .week, anchor: Date = .now) {
        let wallet = wallet ?? StoreKitModel.shared.wallet
        self.wallet = wallet
        var loader: () async throws -> [CreditLedgerEntry] = { try await wallet.spendingHistory() }
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("UI-Testing"),
               ProcessInfo.processInfo.arguments.contains("CreditUsage-Demo") {
                loader = { CreditUsageDemo.entries() }
            }
        #endif
        _model = State(initialValue: CreditUsageModel(toolID: toolID, period: period, anchor: anchor, loader: loader))
    }

    private var title: String {
        model.toolID.map { CreditToolUsage(id: $0).name } ?? String(localized: "Credit Usage")
    }

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                Picker("Time period", selection: $model.period) {
                    ForEach(CreditUsagePeriod.allCases) { period in
                        Text(period.title).tag(period)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("credit-usage-period")
                HStack {
                    Button { model.move(by: -1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Previous period")
                        .frame(minWidth: 44, minHeight: 44)
                    Spacer()
                    CreditUsageDateLabel(interval: model.report.interval, period: model.period)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("credit-usage-date-range")
                    Spacer()
                    Button { model.move(by: 1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Next period")
                        .frame(minWidth: 44, minHeight: 44)
                        .disabled(!model.canMoveForward)
                }
                .buttonStyle(.borderless)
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
                CreditUsageSummarySection(report: model.report, period: model.period)
                if model.toolID == nil {
                    Section("By Tool") {
                        ForEach(model.report.tools) { tool in
                            NavigationLink {
                                CreditUsageView(wallet: wallet, toolID: tool.id, period: model.period, anchor: model.anchor)
                            } label: {
                                CreditUsageToolRow(tool: tool)
                            }
                            .accessibilityIdentifier("credit-usage-tool-\(tool.id)")
                        }
                        if model.report.tools.isEmpty { Text("No credits spent in this period.").foregroundStyle(.secondary) }
                    }
                }
                CreditUsageActivitySection(entries: model.report.entries)
            }
            Section {
                Text("Only completed credit charges appear here. Failed lookups, cached results, personal API keys, and released reservations use no credits. Purchases and subscription grants are not spending.")
                Text("Usage is read from your private iCloud credit wallet and includes charges from your other devices. Older charges may not identify a tool. Request counts in Data Feeds are separate.")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .listStyle(.insetGrouped)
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

private struct CreditUsageSummarySection: View {
    let report: CreditUsageReport
    let period: CreditUsagePeriod
    @State private var selectedDate: Date?

    private var selectedBucket: CreditUsageBucket? {
        guard let selectedDate else { return nil }
        return report.buckets.first { selectedDate >= $0.start && selectedDate < $0.end }
    }

    var body: some View {
        Section {
            LabeledContent("Credits spent") {
                Text(report.credits, format: .number).font(.title2.bold()).monospacedDigit()
            }
            .accessibilityIdentifier("credit-usage-total")
            LabeledContent("Charged lookups", value: report.lookups.formatted())
                .accessibilityIdentifier("credit-usage-lookup-count")
            Chart(report.buckets) { bucket in
                BarMark(x: .value("Date", bucket.start, unit: period.bucketComponent), y: .value("Credits", bucket.credits))
                    .foregroundStyle(.tint)
                    .accessibilityLabel(Text(bucket.start, format: period == .day ? .dateTime.hour() : .dateTime.month().day()))
                    .accessibilityValue(Text("\(bucket.credits.formatted()) credits, \(bucket.lookups.formatted()) charged lookups"))
                if let selectedBucket, bucket.id == selectedBucket.id {
                    RuleMark(x: .value("Selected date", bucket.start))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .chartXScale(domain: report.interval.start ... report.interval.end)
            .chartYScale(domain: 0 ... max(1, report.buckets.map(\.credits).max() ?? 0))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) }
            .chartXSelection(value: $selectedDate)
            .frame(height: 200)
            .accessibilityIdentifier("credit-usage-chart")
            if let bucket = selectedBucket {
                LabeledContent {
                    Text("\(bucket.credits.formatted()) credits")
                } label: {
                    Text(bucket.start, format: period == .day ? .dateTime.hour() : .dateTime.month().day())
                }
                .font(.caption)
            }
        } header: {
            Text("Spending")
        } footer: {
            Text("Touch and drag across the graph to inspect a time period.")
        }
        .onChange(of: report.interval) { selectedDate = nil }
    }
}

private struct CreditUsageToolRow: View {
    let tool: CreditToolUsage
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(tool.name)
                Text("\(tool.lookups.formatted()) charged lookups").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(tool.credits.formatted()) credits").monospacedDigit()
        }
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
            return (0 ..< 6).flatMap { day -> [CreditLedgerEntry] in
                let date = calendar.date(byAdding: .day, value: day, to: start)!
                let services: [String] = ["1", "26", "20"]
                return services.enumerated().map { index, service in
                    CreditLedgerEntry(id: "demo-\(day)-\(service)", amount: (day + 1) * (index + 1) * 14,
                                      kind: .spent, revoked: false, createdAt: date, serviceID: service, spentAt: date)
                }
            }
        }
    }
#endif
