import XCTest
@testable import ec3730

final class CreditUsageTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ year: Int = 2026, _ month: Int = 12, _ day: Int = 23, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func spent(_ id: String, amount: Int = 60, tool: String? = "1", at date: Date) -> CreditLedgerEntry {
        CreditLedgerEntry(id: id, amount: amount, kind: .spent, revoked: false, createdAt: date, serviceID: tool, spentAt: date)
    }

    func testOnlyCommittedReceiptsCountAndRetriesDoNotDoubleCount() {
        let first = spent("first", at: date())
        let entries = [first, first, spent("dns", amount: 14, tool: "26", at: date()),
                       CreditLedgerEntry(id: "grant", amount: 1000, kind: .grant, revoked: false, createdAt: date()),
                       CreditLedgerEntry(id: "held", amount: 60, kind: .reservation, revoked: false, createdAt: date()),
                       CreditLedgerEntry(id: "failed", amount: 60, kind: .released, revoked: false, createdAt: date())]
        let report = CreditUsageReport.make(entries: entries, period: .day, anchor: date(), calendar: calendar)
        XCTAssertEqual(report.credits, 74)
        XCTAssertEqual(report.lookups, 2)
        XCTAssertEqual(report.buckets.reduce(0) { $0 + $1.credits }, 74)
        XCTAssertEqual(report.tools.map(\.id), ["1", "26"])
    }

    func testHistoricalAmountsAndUnknownToolsArePreservedWithoutInferringPrices() {
        let entries = [spent("old-price", amount: 7, at: date()), spent("legacy", amount: 25, tool: nil, at: date())]
        let all = CreditUsageReport.make(entries: entries, period: .week, anchor: date(), calendar: calendar)
        XCTAssertEqual(all.credits, 32)
        let unknown = CreditUsageReport.make(entries: entries, period: .week, anchor: date(),
                                             toolID: CreditUsageReport.unattributedID, calendar: calendar)
        XCTAssertEqual(unknown.credits, 25)
        let whois = CreditUsageReport.make(entries: entries, period: .week, anchor: date(), toolID: "1", calendar: calendar)
        XCTAssertEqual(whois.credits, 7)
    }

    func testCalendarBucketsIncludeZeroUsageAndUseExclusiveEndBoundaries() throws {
        let week = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: date()))
        let entries = [spent("start", at: week.start), spent("last", at: week.end.addingTimeInterval(-1)),
                       spent("next-week", at: week.end), spent("previous-week", at: week.start.addingTimeInterval(-1))]
        let report = CreditUsageReport.make(entries: entries, period: .week, anchor: date(), calendar: calendar)
        XCTAssertEqual(report.buckets.count, 7)
        XCTAssertEqual(report.credits, 120)
        XCTAssertEqual(report.buckets.first?.credits, 60)
        XCTAssertEqual(report.buckets.last?.credits, 60)
        XCTAssertEqual(report.buckets.filter { $0.credits == 0 }.count, 5)
        XCTAssertEqual(CreditUsageReport.make(entries: [], period: .month, anchor: date(), calendar: calendar).buckets.count, 31)
        XCTAssertEqual(CreditUsageReport.make(entries: [], period: .year, anchor: date(), calendar: calendar).buckets.count, 12)
    }

    func testHourlyBucketsRespectDaylightSavingTransitions() {
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let report = CreditUsageReport.make(entries: [], period: .day, anchor: date(2026, month, day), calendar: calendar)
            XCTAssertEqual(report.buckets.count, hours)
            XCTAssertEqual(Set(report.buckets.map(\.id)).count, hours)
            XCTAssertEqual(report.buckets.last?.end, report.interval.end)
        }
    }

    func testStackedSeriesKeepAllSpendingAndAverageIncludesElapsedZeroDays() {
        let entries = [spent("whois", amount: 50, tool: "1", at: date()),
                       spent("dns", amount: 40, tool: "26", at: date()),
                       spent("risk", amount: 30, tool: "webRisk", at: date()),
                       spent("reputation", amount: 20, tool: "20", at: date()),
                       spent("legacy", amount: 10, tool: nil, at: date())]
        let report = CreditUsageReport.make(entries: entries, period: .week, anchor: date(), calendar: calendar)
        let chart = CreditUsageChartData(report: report, now: date())
        XCTAssertEqual(chart.series.map(\.id), ["1", "26", "webRisk", CreditUsageSeries.otherID])
        XCTAssertEqual(chart.segments.reduce(0) { $0 + $1.credits }, 150)
        XCTAssertEqual(chart.segments.filter { $0.id.seriesID == CreditUsageSeries.otherID }.reduce(0) { $0 + $1.credits }, 30)
        XCTAssertEqual(chart.average, 50) // Monday and Tuesday are included with zero spending.
        XCTAssertEqual(Set(chart.segments.map(\.id)).count, chart.segments.count)
    }

    @MainActor
    func testDaySelectionFiltersChargesAndToolsAndKeepsDetailColorsStable() async {
        let entries = [spent("monday", amount: 20, tool: "26", at: date(2026, 12, 21)),
                       spent("selected", amount: 60, at: date()),
                       spent("next-day", amount: 100, at: date(2026, 12, 24, 0))]
        let model = CreditUsageModel(period: .week, anchor: date(), calendar: calendar) { entries }
        await model.reload()
        model.select(at: date())
        XCTAssertEqual(model.selectedBucket?.credits, 60)
        XCTAssertEqual(model.focusedEntries.map(\.id), ["selected"])
        XCTAssertEqual(model.focusedTools.map(\.id), ["1"])
        XCTAssertEqual(model.detailChart?.series, model.chart.series)
        XCTAssertEqual(model.detailChart?.buckets.count, 24)
        XCTAssertEqual(model.detailChart?.segments.reduce(0) { $0 + $1.credits }, 60)
        await model.reload()
        XCTAssertEqual(model.selectedBucket?.credits, 60)
        model.select(at: nil)
        XCTAssertEqual(model.focusedEntries.count, 3)
        XCTAssertNil(model.detailChart)
    }

    @MainActor
    func testSelectionSupportsEmptyBucketsHoursAndClearsWhenPeriodChanges() async {
        let model = CreditUsageModel(period: .week, anchor: date(), calendar: calendar) {
            [self.spent("one", at: self.date())]
        }
        await model.reload()
        model.select(at: date(2026, 12, 22))
        XCTAssertEqual(model.selectedBucket?.credits, 0)
        XCTAssertTrue(model.focusedEntries.isEmpty)
        XCTAssertEqual(model.detailChart?.buckets.count, 24)
        model.period = .day
        XCTAssertNil(model.selectedBucket)
        XCTAssertNil(model.detailChart)
        model.select(at: date(2026, 12, 23, 12))
        XCTAssertEqual(model.focusedEntries.count, 1)
        XCTAssertNil(model.detailChart)
        model.moveSelection(by: 1)
        XCTAssertEqual(model.selectedBucket?.credits, 0)
        model.reset()
        XCTAssertNil(model.selectedBucket)
        XCTAssertTrue(model.focusedEntries.isEmpty)
    }

    @MainActor
    func testYearMonthAndToolHourSelectionsKeepTheirCalendarContext() async {
        let entries = [spent("chosen-hour", at: date()), spent("next-hour", at: date(2026, 12, 23, 13)),
                       spent("november", at: date(2026, 11, 1))]
        let year = CreditUsageModel(period: .year, anchor: date(), calendar: calendar) { entries }
        await year.reload()
        year.select(at: date())
        XCTAssertEqual(year.focusedEntries.count, 2)
        XCTAssertEqual(year.detailPeriod, .month)
        XCTAssertEqual(year.detailChart?.buckets.count, 31)
        let tool = CreditUsageModel(toolID: "1", period: .day, anchor: date(), calendar: calendar, selection: date()) { entries }
        await tool.reload()
        XCTAssertEqual(tool.focusedEntries.map(\.id), ["chosen-hour"])
    }

    func testSpendingUsesCommitTimeAndRepeatedCommitPreservesIt() throws {
        let reserved = try CreditLedgerMutation.reserve(id: "lookup", amount: 60, date: date(2026, 12, 22, 23), serviceID: "1").entry(replacing: nil)
        let committed = try CreditLedgerMutation.commit(id: "lookup", date: date()).entry(replacing: reserved)
        let repeated = try CreditLedgerMutation.commit(id: "lookup", date: date(2026, 12, 24)).entry(replacing: committed)
        XCTAssertEqual(committed, repeated)
        let yesterday = CreditUsageReport.make(entries: [committed], period: .day, anchor: date(2026, 12, 22), calendar: calendar)
        XCTAssertEqual(yesterday.credits, 0)
        XCTAssertEqual(CreditUsageReport.make(entries: [committed], period: .day, anchor: date(), calendar: calendar).credits, 60)
        XCTAssertThrowsError(try CreditLedgerMutation.reserve(id: "lookup", amount: 60, date: date(), serviceID: "26").entry(replacing: committed))
    }

    func testLegacyReceiptsDecodeWithoutNewMetadataAndRoundTripWithIt() throws {
        let legacy = Data(#"{"id":"legacy","amount":60,"kind":"spent","revoked":false,"createdAt":0}"#.utf8)
        let entry = try JSONDecoder().decode(CreditLedgerEntry.self, from: legacy)
        XCTAssertNil(entry.serviceID)
        XCTAssertNil(entry.spentAt)
        let current = spent("current", at: date())
        XCTAssertEqual(try JSONDecoder().decode(CreditLedgerEntry.self, from: JSONEncoder().encode(current)), current)
    }

    @MainActor
    func testConfirmedLocalChargesRemainVisibleWhileHistorySyncLagsWithoutDuplicates() async throws {
        let storage = DelayedCreditHistoryStorage()
        let wallet = CreditWallet(storage: storage)
        _ = try await wallet.apply(.grant(id: "fixture", amount: 100, revoked: false, date: date()))
        _ = try await wallet.perform(id: "lookup", cost: 60, serviceID: "1") { true }
        let beforeSync = try await wallet.spendingHistory()
        XCTAssertEqual(beforeSync.count, 1)
        XCTAssertEqual(beforeSync.first?.amount, 60)
        XCTAssertEqual(beforeSync.first?.serviceID, "1")
        await storage.finishSync()
        for _ in 0 ..< 2 {
            let afterSync = try await wallet.spendingHistory()
            XCTAssertEqual(afterSync, beforeSync)
        }
    }

    @MainActor
    func testFailedHistoryLoadIsUnavailableRatherThanAnEmptySuccess() async {
        let model = CreditUsageModel { throw CreditError.unavailable }
        await model.reload()
        XCTAssertEqual(model.status, .failed)
        XCTAssertNil(model.lastUpdated)
    }

    @MainActor
    func testAccountResetPreventsAnOlderHistoryLoadFromPublishing() async {
        var resume: CheckedContinuation<[CreditLedgerEntry], Error>?
        let started = expectation(description: "Loading history")
        let model = CreditUsageModel(calendar: calendar) {
            try await withCheckedThrowingContinuation { continuation in resume = continuation; started.fulfill() }
        }
        let task = Task { await model.reload() }
        await fulfillment(of: [started], timeout: 5)
        model.reset()
        resume?.resume(returning: [spent("other-account", at: date())])
        await task.value
        XCTAssertEqual(model.status, .loading)
        XCTAssertNil(model.lastUpdated)
        XCTAssertEqual(model.report.credits, 0)
    }
}

private actor DelayedCreditHistoryStorage: CreditLedgerStorage {
    private let storage = MemoryCreditLedgerStorage()
    private var syncing = true

    func finishSync() {
        syncing = false
    }

    func accountToken() async throws -> UUID {
        await storage.accountToken()
    }

    func snapshot() async throws -> CreditBalanceSnapshot {
        await storage.snapshot()
    }

    func apply(_ mutation: CreditLedgerMutation) async throws -> CreditLedgerResult {
        try await storage.apply(mutation)
    }

    func spendingHistory() async throws -> [CreditLedgerEntry] {
        if syncing { return [] }
        return try await storage.spendingHistory()
    }
}
