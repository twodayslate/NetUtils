import Foundation

struct ScheduledQuery: Codable, Equatable, Identifiable {
    enum Frequency: String, Codable, CaseIterable, Identifiable {
        case once, hourly, daily, weekly
        var id: Self { self }

        var title: LocalizedStringResource {
            switch self {
            case .once: "Once"
            case .hourly: "Hourly"
            case .daily: "Daily"
            case .weekly: "Weekly"
            }
        }

        /// Skip missed occurrences instead of issuing a burst of paid lookups.
        func nextDate(after date: Date, now: Date, calendar: Calendar = .current) -> Date? {
            guard self != .once else { return nil }
            let component: Calendar.Component = self == .hourly ? .hour : .day
            let step = self == .weekly ? 7 : 1
            let elapsed = calendar.dateComponents([component], from: date, to: now).value(for: component) ?? 0
            let count = max(1, elapsed / step + 1) * step
            return calendar.date(byAdding: component, value: count, to: date)
        }
    }

    enum RunResult: String, Codable {
        case completed, completedWithErrors, completedWithCreditErrors
        case insufficientCredits, balanceUnavailable, invalidURL, failed, interrupted

        var title: LocalizedStringResource {
            switch self {
            case .completed: "Completed"
            case .completedWithErrors: "Completed with tool errors"
            case .completedWithCreditErrors: "Completed with credit errors"
            case .insufficientCredits: "Skipped: not enough credits"
            case .balanceUnavailable: "Skipped: credit balance unavailable"
            case .invalidURL: "Skipped invalid URL"
            case .failed: "Could not save results"
            case .interrupted: "Interrupted"
            }
        }

        var didRun: Bool { self == .completed || self == .completedWithErrors || self == .completedWithCreditErrors }
        var needsCredits: Bool { self == .insufficientCredits || self == .completedWithCreditErrors }
    }

    var id = UUID()
    var url: URL
    var nextRun: Date
    /// Keep the intended local time when an individual occurrence falls in a DST gap.
    /// Missing on older schedules; captured from their next occurrence before advancing.
    var recurrenceAnchor: Date?
    var frequency: Frequency = .daily
    var isEnabled = true
    var includeNewTools = false
    /// Both catalog membership and effective options are frozen at creation.
    let knownToolIDs: [String]
    let selectedToolIDs: [String]
    let settings: String
    var lastAttempt: Date?
    var lastResult: RunResult?
    /// Older schedules were saved when hosted tools on several other URLs were free.
    var reviewedExampleOnlyPricing: Bool? = true

    var hasValidURL: Bool {
        CachedLookupPolicy.supportedHost(for: url) != nil
    }

    var needsPricingReview: Bool {
        guard reviewedExampleOnlyPricing != true, CachedLookupPolicy.wasRemovedFromFreeCache(url) else { return false }
        return toolIDs().compactMap(HostTool.init(rawValue:)).contains { tool in
            tool.isPaid && configuration(for: tool).usesDefaultRequestSettings
        }
    }

    @MainActor
    init(url: URL, nextRun: Date, frequency: Frequency = .daily,
         model: HostViewModel, overrides: HostToolPreferences) {
        self.url = url
        self.nextRun = nextRun
        self.frequency = frequency
        knownToolIDs = HostTool.allCases.map(\.rawValue)
        let tools = model.sections.compactMap(\.sectionModel.service.hostTool)
        let defaults = model.savedToolPreferences
        selectedToolIDs = tools.filter { overrides.configuration(for: $0, inheriting: defaults).isEnabled }.map(\.rawValue)
        var snapshot = HostToolPreferences()
        for tool in tools {
            let configuration = overrides.configuration(for: tool, inheriting: defaults)
            for option in tool.options {
                snapshot.set(configuration.values[option.id] ?? option.defaultValue, for: tool, option: option)
            }
        }
        settings = snapshot.rawValue
    }

    func toolIDs(available: [HostTool] = HostTool.allCases) -> [String] {
        let availableIDs = Set(available.map(\.rawValue))
        let selected = selectedToolIDs.filter { availableIDs.contains($0) }
        guard includeNewTools else { return selected }
        let known = Set(knownToolIDs)
        return selected + available.map(\.rawValue).filter { !known.contains($0) && !selected.contains($0) }
    }

    func configuration(for tool: HostTool) -> HostToolConfiguration {
        // Newly released tools use factory options, independently of later user defaults.
        HostToolPreferences(rawValue: settings).configuration(for: tool)
    }

    @MainActor
    func usesCredits(for feed: DataFeed) -> Bool {
        guard isEnabled, hasValidURL else { return false }
        let selected = Set(toolIDs())
        return HostSectionModel.availableModels().contains { section in
            guard section.dataFeed === feed, let tool = section.service.hostTool,
                  selected.contains(tool.rawValue) else { return false }
            return section.creditCost(for: url, configuration: configuration(for: tool)) > 0
        }
    }

    mutating func beginAttempt(at date: Date, calendar: Calendar = .current) {
        lastAttempt = date
        // Persist the claim before issuing requests so a terminated app doesn't repeat a charge.
        lastResult = .interrupted
        let anchor = recurrenceAnchor ?? nextRun
        recurrenceAnchor = anchor
        if let next = frequency.nextDate(after: anchor, now: date, calendar: calendar) {
            nextRun = next
        } else {
            isEnabled = false
        }
    }
}

/// Merge runtime changes into an open editor without losing explicit user edits.
struct ScheduledQueryDraft {
    var query: ScheduledQuery
    private var editedNextRun = false
    private var editedEnabled = false

    init(query: ScheduledQuery) { self.query = query }

    mutating func setNextRun(_ date: Date) {
        query.nextRun = date
        query.recurrenceAnchor = nil
        editedNextRun = true
    }

    mutating func setEnabled(_ enabled: Bool) {
        query.isEnabled = enabled
        editedEnabled = true
    }

    func resolvingChanges(from current: ScheduledQuery?) -> ScheduledQuery {
        guard let current, current.id == query.id else { return query }
        var resolved = query
        if !editedNextRun {
            resolved.nextRun = current.nextRun
            resolved.recurrenceAnchor = current.recurrenceAnchor
        }
        if !editedEnabled { resolved.isEnabled = current.isEnabled }
        resolved.lastAttempt = current.lastAttempt
        resolved.lastResult = current.lastResult
        return resolved
    }
}
