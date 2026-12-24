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
    var id: Date {
        start
    }
}

struct CreditToolUsage: Identifiable, Equatable {
    let id: String
    var credits = 0
    var lookups = 0

    var name: String {
        switch id {
        case "1": String(localized: "WHOIS")
        case "26": String(localized: "DNS")
        case "20": String(localized: "Reputation")
        case "29": String(localized: "Contacts")
        case "21": String(localized: "Website Categorization")
        case "8": String(localized: "Geolocation")
        case "webRisk": String(localized: "Google Web Risk")
        case CreditUsageReport.unattributedID: String(localized: "Unknown tool")
        default: WhoisXMLHostAPI.allCases.first { $0.serviceID == id }?.name ?? String(localized: "Other tool")
        }
    }
}

struct CreditUsageReport: Equatable {
    static let unattributedID = "__unattributed__"
    let interval: DateInterval
    let buckets: [CreditUsageBucket]
    let tools: [CreditToolUsage]
    let entries: [CreditLedgerEntry]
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
                     toolID: String? = nil, calendar: Calendar = .current) -> Self {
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
            }
            let id = Self.toolID(for: entry)
            var tool = tools[id] ?? CreditToolUsage(id: id)
            tool.credits += entry.amount
            tool.lookups += 1
            tools[id] = tool
        }
        return Self(interval: interval, buckets: buckets,
                    tools: tools.values.sorted { $0.credits == $1.credits ? $0.id < $1.id : $0.credits > $1.credits }, entries: spent)
    }
}

@MainActor @Observable
final class CreditUsageModel {
    enum Status: Equatable { case loading, loaded, failed }
    let toolID: String?
    var period: CreditUsagePeriod {
        didSet { rebuild() }
    }

    private(set) var anchor: Date
    private(set) var report: CreditUsageReport
    private(set) var status = Status.loading
    private(set) var lastUpdated: Date?
    @ObservationIgnored private var entries = [CreditLedgerEntry]()
    @ObservationIgnored private let loader: () async throws -> [CreditLedgerEntry]
    @ObservationIgnored private var requestID = UUID()
    @ObservationIgnored private var calendar: Calendar

    init(toolID: String? = nil, period: CreditUsagePeriod = .week, anchor: Date = .now,
         calendar: Calendar = .autoupdatingCurrent, loader: @escaping () async throws -> [CreditLedgerEntry]) {
        self.toolID = toolID
        self.period = period
        self.anchor = anchor
        self.calendar = calendar
        self.loader = loader
        report = .make(entries: [], period: period, anchor: anchor, toolID: toolID, calendar: calendar)
    }

    func reload() async {
        let id = UUID()
        requestID = id
        if lastUpdated == nil { status = .loading }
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

    func reset() {
        requestID = UUID()
        entries = []
        lastUpdated = nil
        status = .loading
        rebuild()
    }

    func move(by amount: Int) {
        guard let date = calendar.date(byAdding: period.component, value: amount, to: anchor),
              calendar.dateInterval(of: period.component, for: date)!.start <= Date.now else { return }
        anchor = date
        rebuild()
    }

    var canMoveForward: Bool {
        report.interval.end <= Date.now
    }

    func showCurrent() {
        anchor = .now; rebuild()
    }

    private func rebuild() {
        report = .make(entries: entries, period: period, anchor: anchor, toolID: toolID, calendar: calendar)
    }
}
