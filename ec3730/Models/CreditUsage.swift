import Foundation
import Observation

enum CreditUsagePeriod: String, CaseIterable, Identifiable {
    case day, week, month, year
    var id: Self {
        self
    }

    var title: LocalizedStringResource {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    var bucketComponent: Calendar.Component {
        switch self {
        case .day: .hour
        case .week, .month: .day
        case .year: .month
        }
    }
}

struct CreditUsageBucket: Identifiable, Equatable {
    let start: Date
    let end: Date
    var credits = 0
    var lookups = 0
    var uses = 0
    var tools = [CreditToolUsage]()
    var id: Date {
        start
    }
}

struct CreditToolUsage: Identifiable, Equatable {
    let id: String
    var credits = 0
    var lookups = 0
    var uses = 0

    var name: String {
        switch id {
        case "1": String(localized: "WHOIS")
        case "26": String(localized: "DNS")
        case "20": String(localized: "Reputation")
        case "29": String(localized: "Contacts")
        case "21": String(localized: "Website Categorization")
        case "8": String(localized: "Geolocation")
        case "webRisk": String(localized: "Web Risk")
        case "directWhois": String(localized: "WHOIS")
        case "localDNS": String(localized: "IP Lookup")
        case "urlParse": String(localized: "URL Parsing")
        case "familyDNS": String(localized: "NSFW Check")
        case CreditUsageReport.unattributedID: String(localized: "Unknown tool")
        case let id where id.hasPrefix("service:"): String(id.dropFirst("service:".count))
        default: TregHostAPI.allCases.first { $0.serviceID == id }?.name
            ?? WhoisXMLHostAPI.allCases.first { $0.serviceID == id }?.name ?? String(localized: "Other tool")
        }
    }

    @MainActor
    var sourceLabel: String? {
        Self.sourceLabelsByID[id]
    }

    @MainActor
    var nameWithSource: String {
        guard let sourceLabel else { return name }
        return "\(name) \(sourceLabel)"
    }

    @MainActor
    private static let sourceLabelsByID = Dictionary(uniqueKeysWithValues:
        HostSectionModel.availableModels().compactMap { model in
            model.sourceLabel.map { (model.service.usageServiceID, $0) }
        })
}

struct CreditUsageReport: Equatable {
    static let unattributedID = "__unattributed__"
    let interval: DateInterval
    let buckets: [CreditUsageBucket]
    let tools: [CreditToolUsage]
    let entries: [CreditLedgerEntry]
    var usageEvents = [ToolUsageEvent]()
    var uses: Int {
        tools.reduce(0) { $0 + $1.uses }
    }

    var credits: Int {
        tools.reduce(0) { $0 + $1.credits }
    }

    var lookups: Int {
        entries.count
    }

    static func toolID(for entry: CreditLedgerEntry) -> String {
        entry.serviceID ?? unattributedID
    }

    static func make(entries: [CreditLedgerEntry], period: CreditUsagePeriod, anchor: Date,
                     toolID: String? = nil, calendar: Calendar = .current, usageEvents: [ToolUsageEvent] = []) -> Self {
        let interval = calendar.dateInterval(of: period.component, for: anchor)!
        var buckets = [CreditUsageBucket]()
        var cursor = interval.start
        while cursor < interval.end {
            let end = min(calendar.date(byAdding: period.bucketComponent, value: 1, to: cursor)!, interval.end)
            buckets.append(CreditUsageBucket(start: cursor, end: end))
            cursor = end
        }
        // A receipt is one charge, regardless of retries or the number of callers
        // sharing its lookup. Never infer charges from request counters or prices.
        let unique = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let spent = unique.values.filter {
            let date = $0.spentAt ?? $0.createdAt
            return $0.kind == .spent && $0.amount > 0 && date >= interval.start && date < interval.end
                && (toolID == nil || Self.toolID(for: $0) == toolID)
        }.sorted {
            let first = $0.spentAt ?? $0.createdAt, second = $1.spentAt ?? $1.createdAt
            return first == second ? $0.id < $1.id : first > second
        }
        var tools = [String: CreditToolUsage]()
        for entry in spent {
            let date = entry.spentAt ?? entry.createdAt
            if let index = buckets.firstIndex(where: { date >= $0.start && date < $0.end }) {
                buckets[index].credits += entry.amount
                buckets[index].lookups += 1
                let id = Self.toolID(for: entry)
                if let toolIndex = buckets[index].tools.firstIndex(where: { $0.id == id }) {
                    buckets[index].tools[toolIndex].credits += entry.amount
                    buckets[index].tools[toolIndex].lookups += 1
                } else {
                    buckets[index].tools.append(CreditToolUsage(id: id, credits: entry.amount, lookups: 1))
                }
            }
            let id = Self.toolID(for: entry)
            var tool = tools[id] ?? CreditToolUsage(id: id)
            tool.credits += entry.amount
            tool.lookups += 1
            tools[id] = tool
        }
        let uniqueUses: [String: ToolUsageEvent] = Dictionary(usageEvents.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let matchingUses = uniqueUses.values.filter { event in
            event.date >= interval.start && event.date < interval.end && (toolID == nil || event.toolID == toolID)
        }
        let uses = matchingUses.sorted { first, second in
            first.date == second.date ? first.id < second.id : first.date > second.date
        }
        for event in uses {
            var tool = tools[event.toolID] ?? CreditToolUsage(id: event.toolID)
            tool.uses += 1
            tools[event.toolID] = tool
            if let index = buckets.firstIndex(where: { event.date >= $0.start && event.date < $0.end }) {
                buckets[index].uses += 1
                if let toolIndex = buckets[index].tools.firstIndex(where: { $0.id == event.toolID }) {
                    buckets[index].tools[toolIndex].uses += 1
                } else {
                    buckets[index].tools.append(CreditToolUsage(id: event.toolID, uses: 1))
                }
            }
        }
        return Self(interval: interval, buckets: buckets,
                    tools: tools.values.sorted { $0.credits == $1.credits ? $0.id < $1.id : $0.credits > $1.credits }, entries: spent, usageEvents: uses)
    }
}

struct CreditUsageSeries: Identifiable, Equatable {
    static let otherID = "__other_tools__"
    let id: String
    let colorIndex: Int
    var name: String {
        id == Self.otherID ? String(localized: "Other tools") : CreditToolUsage(id: id).name
    }

    @MainActor
    var sourceLabel: String? {
        CreditToolUsage(id: id).sourceLabel
    }

    @MainActor
    var nameWithSource: String {
        id == Self.otherID ? name : CreditToolUsage(id: id).nameWithSource
    }
}

struct CreditUsageSegment: Identifiable, Equatable {
    struct ID: Hashable {
        let start: Date
        let seriesID: String
    }

    let id: ID
    let value: Int
}

/// Keep series order and colors identical between the overview and its detail.
struct CreditUsageChartData: Equatable {
    let metric: UsageMetric
    let interval: DateInterval
    let buckets: [CreditUsageBucket]
    let series: [CreditUsageSeries]
    let segments: [CreditUsageSegment]
    let average: Double

    init(report: CreditUsageReport, metric: UsageMetric = .credits, series: [CreditUsageSeries]? = nil, now: Date = .now) {
        self.metric = metric
        interval = report.interval
        buckets = report.buckets
        if let series {
            self.series = series
        } else {
            let ranked = report.tools.filter { metric.value($0) > 0 }.sorted { metric.value($0) == metric.value($1) ? $0.id < $1.id : metric.value($0) > metric.value($1) }
            var leading = ranked.prefix(3).enumerated().map { CreditUsageSeries(id: $0.element.id, colorIndex: $0.offset) }
            if ranked.count > 3 { leading.append(CreditUsageSeries(id: CreditUsageSeries.otherID, colorIndex: 3)) }
            self.series = leading
        }
        let leadingIDs = Set(self.series.filter { $0.id != CreditUsageSeries.otherID }.map(\.id))
        let chartSeries = self.series
        segments = report.buckets.flatMap { bucket in
            chartSeries.map { series in
                let amount = bucket.tools.filter {
                    series.id == CreditUsageSeries.otherID ? !leadingIDs.contains($0.id) : $0.id == series.id
                }.reduce(0) { $0 + metric.value($1) }
                return CreditUsageSegment(id: .init(start: bucket.start, seriesID: series.id), value: amount)
            }
        }
        let elapsed = report.buckets.filter { $0.start <= now }
        average = Double(elapsed.reduce(0) { $0 + metric.value($1) }) / Double(max(1, elapsed.count))
    }
}

@MainActor @Observable
final class CreditUsageModel {
    enum Status: Equatable { case loading, loaded, failed }
    let toolID: String?
    var metric: UsageMetric = .credits {
        didSet { rebuild() }
    }

    var period: CreditUsagePeriod {
        didSet { rebuild(resetSelection: true) }
    }

    private(set) var anchor: Date
    private(set) var report: CreditUsageReport
    private(set) var chart: CreditUsageChartData
    private(set) var selectedBucket: CreditUsageBucket?
    private(set) var detailChart: CreditUsageChartData?
    private(set) var focusedEntries = [CreditLedgerEntry]()
    private(set) var focusedUsageEvents = [ToolUsageEvent]()
    private(set) var usageStatus = Status.loading
    private(set) var usageLastUpdated: Date?
    @ObservationIgnored private var usageEvents = [ToolUsageEvent]()
    @ObservationIgnored private let usageLoader: () async throws -> [ToolUsageEvent]
    private(set) var status = Status.loading
    private(set) var lastUpdated: Date?
    @ObservationIgnored private var entries = [CreditLedgerEntry]()
    @ObservationIgnored private let loader: () async throws -> [CreditLedgerEntry]
    @ObservationIgnored private var requestID = UUID()
    @ObservationIgnored private var usageRequestID = UUID()
    @ObservationIgnored private var calendar: Calendar

    init(toolID: String? = nil, period: CreditUsagePeriod = .week, anchor: Date = .now,
         calendar: Calendar = .autoupdatingCurrent, selection: Date? = nil,
         usageLoader: @escaping () async throws -> [ToolUsageEvent] = { [] },
         loader: @escaping () async throws -> [CreditLedgerEntry]) {
        self.toolID = toolID
        self.period = period
        self.anchor = anchor
        self.calendar = calendar
        self.loader = loader
        self.usageLoader = usageLoader
        let initialReport = CreditUsageReport.make(entries: [], period: period, anchor: anchor, toolID: toolID, calendar: calendar)
        report = initialReport
        chart = CreditUsageChartData(report: initialReport)
        select(at: selection)
    }

    func reload() async {
        let id = UUID()
        requestID = id
        if lastUpdated == nil { status = .loading }
        await reloadUses()
        guard requestID == id, !Task.isCancelled else { return }
        do {
            let result = try await loader()
            try Task.checkCancellation()
            guard requestID == id else { return }
            entries = result
            rebuild()
            lastUpdated = .now
            status = .loaded
        } catch {
            guard requestID == id, !Task.isCancelled else { return }
            status = .failed
        }
    }

    func reloadUses() async {
        let id = requestID
        let usageID = UUID()
        usageRequestID = usageID
        do {
            let result = try await usageLoader()
            try Task.checkCancellation()
            guard requestID == id, usageRequestID == usageID else { return }
            usageEvents = result
            usageLastUpdated = .now
            usageStatus = .loaded
            rebuild()
        } catch {
            guard requestID == id, usageRequestID == usageID, !Task.isCancelled else { return }
            usageStatus = .failed
        }
    }

    var currentStatus: Status {
        metric == .uses ? usageStatus : status
    }

    var currentLastUpdated: Date? {
        metric == .uses ? usageLastUpdated : lastUpdated
    }

    func reset() {
        requestID = UUID()
        usageEvents = []
        usageLastUpdated = nil
        usageStatus = .loading
        entries = []
        lastUpdated = nil
        status = .loading
        rebuild(resetSelection: true)
    }

    func move(by amount: Int) {
        guard let date = calendar.date(byAdding: period.component, value: amount, to: anchor),
              calendar.dateInterval(of: period.component, for: date)!.start <= Date.now else { return }
        anchor = date
        rebuild(resetSelection: true)
    }

    var canMoveForward: Bool {
        report.interval.end <= Date.now
    }

    func showCurrent() {
        anchor = .now; rebuild(resetSelection: true)
    }

    var focusedTools: [CreditToolUsage] {
        (selectedBucket?.tools ?? report.tools).filter { metric.value($0) > 0 }.sorted { metric.value($0) == metric.value($1) ? $0.id < $1.id : metric.value($0) > metric.value($1) }
    }

    var detailPeriod: CreditUsagePeriod? {
        switch period {
        case .week, .month: .day
        case .year: .month
        case .day: nil
        }
    }

    func select(at date: Date?) {
        let bucket = date.flatMap { date in report.buckets.first { date >= $0.start && date < $0.end } }
        guard bucket?.id != selectedBucket?.id else { return }
        selectedBucket = bucket
        rebuildFocus()
    }

    /// Also used by VoiceOver's adjustable chart action, including zero-spend buckets.
    func moveSelection(by amount: Int) {
        let current = selectedBucket.flatMap { bucket in report.buckets.firstIndex { $0.id == bucket.id } }
        let index = min(max((current ?? (amount > 0 ? -1 : report.buckets.count)) + amount, 0), report.buckets.count - 1)
        select(at: report.buckets[index].start)
    }

    private func rebuild(resetSelection: Bool = false) {
        let selected = resetSelection ? nil : selectedBucket?.id
        report = .make(entries: entries, period: period, anchor: anchor, toolID: toolID, calendar: calendar, usageEvents: usageEvents)
        chart = CreditUsageChartData(report: report, metric: metric)
        selectedBucket = report.buckets.first { $0.id == selected }
        rebuildFocus()
    }

    private func rebuildFocus() {
        guard let selectedBucket else {
            focusedEntries = report.entries
            focusedUsageEvents = report.usageEvents
            detailChart = nil
            return
        }
        focusedEntries = report.entries.filter {
            let date = $0.spentAt ?? $0.createdAt
            return date >= selectedBucket.start && date < selectedBucket.end
        }
        focusedUsageEvents = report.usageEvents.filter { $0.date >= selectedBucket.start && $0.date < selectedBucket.end }
        if let detailPeriod {
            let detail = CreditUsageReport.make(entries: focusedEntries, period: detailPeriod,
                                                anchor: selectedBucket.start, calendar: calendar, usageEvents: focusedUsageEvents)
            detailChart = CreditUsageChartData(report: detail, metric: metric, series: chart.series)
        } else {
            detailChart = nil
        }
    }
}
