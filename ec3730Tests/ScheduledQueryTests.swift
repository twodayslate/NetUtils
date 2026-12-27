import CoreData
import UserNotifications
import XCTest
@testable import ec3730

@MainActor
final class ScheduledQueryTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!
    private var storageURL: URL!

    override func setUp() async throws {
        suite = "ScheduledQueryTests.\(UUID())"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        storageURL = URL.temporaryDirectory.appending(path: "\(suite!)/queries.json")
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent())
    }

    private func makeQuery(tools: [HostTool] = [.urlParse], frequency: ScheduledQuery.Frequency = .daily) -> ScheduledQuery {
        let model = HostViewModel(defaults: defaults)
        model.disabledTools = HostTool.allCases.filter { !tools.contains($0) }.map(\.serviceName)
        return ScheduledQuery(url: URL(string: "https://example.com/path?query=1")!, nextRun: Date(timeIntervalSince1970: 1000),
                              frequency: frequency, model: model, overrides: .init())
    }

    private func makeStore(execute: @escaping (ScheduledQuery) async -> ScheduledQuery.RunResult,
                           notify: @escaping (ScheduledQuery) async -> Void = { _ in },
                           beginForegroundExecution: @escaping @MainActor (@escaping @MainActor () -> Void) -> (@MainActor () -> Void)? = { _ in {} }) -> ScheduledQueryStore {
        ScheduledQueryStore(storageURL: storageURL, execute: execute, notify: notify, scheduleBackground: { _ in }, updateReminders: { _ in nil }, beginForegroundExecution: beginForegroundExecution)
    }

    func testUITestStorageRemainsDisabledAcrossAppRelaunches() {
        let environment = ["NETUTILS_UI_TEST_STORE_ID": UUID().uuidString]
        XCTAssertNil(ScheduledQueryStore.storageURL(arguments: ["UI-Testing"], environment: environment))
        XCTAssertNil(ScheduledQueryStore.storageURL(arguments: [], environment: environment),
                     "Removing the preferences-reset argument must not load or execute normal saved schedules")
        XCTAssertNil(ScheduledQueryStore.storageURL(arguments: ["UI-Testing"], environment: [:]))
    }

    func testNormalLaunchKeepsPersistentScheduleStorage() {
        let expected = URL.applicationSupportDirectory.appending(path: "ScheduledQueries/queries-v1.json")
        let invalidEnvironment = ["NETUTILS_UI_TEST_STORE_ID": "invalid"]
        XCTAssertEqual(ScheduledQueryStore.storageURL(arguments: [], environment: [:]), expected)
        XCTAssertEqual(ScheduledQueryStore.storageURL(arguments: [], environment: invalidEnvironment),
                       expected, "The storage identifier must match the UUID accepted by Core Data")
    }

    func testInMemorySchedulesStayEditableWithoutRunningOrScheduling() async {
        let store = ScheduledQueryStore(
            storageURL: nil,
            execute: { _ in
                XCTFail("An in-memory schedule must never run a lookup")
                return .failed
            },
            notify: { _ in XCTFail("Unexpected notification") },
            scheduleBackground: { _ in XCTFail("Unexpected background request") },
            updateReminders: { _ in
                XCTFail("Unexpected reminder")
                return nil
            },
            beginForegroundExecution: { _ in
                XCTFail("Unexpected foreground task")
                return nil
            }
        )
        var query = makeQuery(tools: [.sslCertificates])
        store.setActive(true)
        XCTAssertTrue(store.save(query))
        XCTAssertEqual(store.queries.first?.isEnabled, true)
        _ = await store.runDueQueries()
        XCTAssertEqual(store.queries, [query])
        query.isEnabled = false
        XCTAssertTrue(store.save(query))
        XCTAssertEqual(store.queries, [query])
        XCTAssertTrue(ScheduledQueryStore(storageURL: nil).queries.isEmpty)
    }

    func testKeyRemovalWarningOnlyAppliesToEnabledBillableSchedulesForThatProvider() {
        let whois = WhoisXml.current
        let originalKey = whois.userKey
        defer { whois.userKey = originalKey }
        whois.userKey = "test-key"
        var schedule = makeQuery(tools: [.sslCertificates])
        XCTAssertFalse(schedule.usesCredits(for: whois))
        whois.userKey = nil
        XCTAssertTrue(schedule.usesCredits(for: whois))
        XCTAssertFalse(schedule.usesCredits(for: GoogleWebRisk.current))
        XCTAssertFalse(makeQuery(tools: [.localDNS]).usesCredits(for: whois))
        schedule.isEnabled = false
        XCTAssertFalse(schedule.usesCredits(for: whois))
        schedule.isEnabled = true
        schedule.url = URL(string: "https://example.com")!
        XCTAssertFalse(schedule.usesCredits(for: whois))
    }

    func testSnapshotFreezesDefaultsOverridesDisabledAndHiddenTools() throws {
        let model = HostViewModel(defaults: defaults)
        model.disabledTools = [HostTool.localDNS.serviceName]
        model.hiddenTools = [HostTool.dns.serviceName]
        var saved = HostToolPreferences()
        let mode = try XCTUnwrap(HostTool.reputation.options.first { $0.id == "mode" })
        saved.set("full", for: .reputation, option: mode)
        defaults.set(saved.rawValue, forKey: HostToolPreferences.defaultsKey)
        var overrides = HostToolPreferences()
        let enabled = try XCTUnwrap(HostTool.whois.options.first { $0.id == "enabled" })
        overrides.set("0", for: .whois, option: enabled)
        let snapshot = try ScheduledQuery(url: XCTUnwrap(URL(string: "https://example.com")), nextRun: .now,
                                          model: model, overrides: overrides)
        defaults.set("{}", forKey: HostToolPreferences.defaultsKey)
        model.disabledTools = [HostTool.dns.serviceName]
        XCTAssertEqual(snapshot.configuration(for: .reputation).values["mode"], "full")
        XCTAssertFalse(snapshot.toolIDs().contains(HostTool.localDNS.rawValue))
        XCTAssertFalse(snapshot.toolIDs().contains(HostTool.whois.rawValue))
        XCTAssertTrue(snapshot.toolIDs().contains(HostTool.dns.rawValue))
        XCTAssertEqual(try JSONDecoder().decode(ScheduledQuery.self, from: JSONEncoder().encode(snapshot)), snapshot)
    }

    func testNewToolsAreOptInAndNeverRestoreAnExistingExcludedTool() throws {
        let original = makeQuery(tools: [.urlParse])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        // Simulate a catalog update that introduces reputation.
        json["knownToolIDs"] = original.knownToolIDs.filter { $0 != HostTool.reputation.rawValue }
        var query = try JSONDecoder().decode(ScheduledQuery.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(query.toolIDs(), [HostTool.urlParse.rawValue])
        query.includeNewTools = true
        XCTAssertEqual(query.toolIDs(), [HostTool.urlParse.rawValue, HostTool.reputation.rawValue])
        XCTAssertFalse(query.toolIDs().contains(HostTool.whois.rawValue))
        XCTAssertEqual(query.configuration(for: .reputation).values["mode"], "fast")
    }

    func testMissedOccurrencesAdvanceOnceAndOnceDisables() {
        var query = makeQuery(frequency: .hourly)
        let now = query.nextRun.addingTimeInterval(10 * 3600 + 120)
        query.beginAttempt(at: now)
        XCTAssertEqual(query.nextRun, Date(timeIntervalSince1970: 1000 + 11 * 3600))
        XCTAssertEqual(query.lastResult, .interrupted)
        XCTAssertTrue(query.isEnabled)
        query.frequency = .once
        query.beginAttempt(at: now)
        XCTAssertFalse(query.isEnabled)
    }

    func testDailyAndWeeklyPreserveLocalTimeAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 9)))
        let daily = try XCTUnwrap(ScheduledQuery.Frequency.daily.nextDate(after: date, now: date, calendar: calendar))
        let weekly = try XCTUnwrap(ScheduledQuery.Frequency.weekly.nextDate(after: date, now: date, calendar: calendar))
        XCTAssertEqual(calendar.component(.hour, from: daily), 9)
        XCTAssertEqual(calendar.component(.hour, from: weekly), 9)
        XCTAssertEqual(daily.timeIntervalSince(date), 23 * 3600)
        XCTAssertEqual(calendar.component(.day, from: weekly), 14)
    }

    func testDailyAndWeeklyRestoreIntendedTimeAfterSpringGapAndReload() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        for frequency in [ScheduledQuery.Frequency.daily, .weekly] {
            var query = makeQuery(frequency: frequency)
            let startDay = frequency == .daily ? 13 : 7
            let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: startDay, hour: 2, minute: 30)))
            query.nextRun = start
            query.beginAttempt(at: start, calendar: calendar)
            XCTAssertEqual(calendar.component(.day, from: query.nextRun), 14)
            XCTAssertEqual(calendar.component(.hour, from: query.nextRun), 3)
            XCTAssertEqual(calendar.component(.minute, from: query.nextRun), 30)
            // The intended clock time must survive termination on the adjusted occurrence.
            query = try JSONDecoder().decode(ScheduledQuery.self, from: JSONEncoder().encode(query))
            query.beginAttempt(at: query.nextRun, calendar: calendar)
            XCTAssertEqual(calendar.component(.day, from: query.nextRun), frequency == .daily ? 15 : 21)
            XCTAssertEqual(calendar.component(.hour, from: query.nextRun), 2)
            XCTAssertEqual(calendar.component(.minute, from: query.nextRun), 30)
            XCTAssertEqual(query.recurrenceAnchor, start)
            let missedWeek = query.nextRun.addingTimeInterval(7 * 86400 + 3600)
            query.beginAttempt(at: missedWeek, calendar: calendar)
            XCTAssertGreaterThan(query.nextRun, missedWeek)
            XCTAssertEqual(calendar.component(.hour, from: query.nextRun), 2)
            XCTAssertEqual(calendar.component(.minute, from: query.nextRun), 30)
        }
    }

    func testLegacyScheduleWithoutRecurrenceAnchorRemainsReadable() throws {
        let original = makeQuery()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        json.removeValue(forKey: "recurrenceAnchor")
        var query = try JSONDecoder().decode(ScheduledQuery.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(query.recurrenceAnchor)
        let now = original.nextRun.addingTimeInterval(8 * 86400)
        query.beginAttempt(at: now)
        XCTAssertEqual(query.recurrenceAnchor, original.nextRun)
        XCTAssertGreaterThan(query.nextRun, now)
        XCTAssertEqual(try JSONDecoder().decode(ScheduledQuery.self, from: JSONEncoder().encode(query)), query)
    }

    func testTimingAndFrequencyEditsResetTheRecurrenceAnchor() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        for editDate in [true, false] {
            let store = makeStore(execute: { _ in .completed })
            var query = makeQuery()
            let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 13, hour: 2, minute: 30)))
            query.nextRun = start
            query.beginAttempt(at: start, calendar: calendar)
            XCTAssertTrue(store.save(query))
            if editDate {
                query.nextRun = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 20, hour: 4, minute: 45)))
            } else {
                query.frequency = .weekly
            }
            XCTAssertTrue(store.save(query))
            var saved = try XCTUnwrap(store.queries.first { $0.id == query.id })
            XCTAssertNil(saved.recurrenceAnchor)
            let editedDate = saved.nextRun
            saved.beginAttempt(at: editedDate, calendar: calendar)
            XCTAssertEqual(saved.recurrenceAnchor, editedDate)
            XCTAssertEqual(calendar.component(.hour, from: saved.nextRun), editDate ? 4 : 3)
            XCTAssertEqual(calendar.component(.minute, from: saved.nextRun), editDate ? 45 : 30)
            XCTAssertEqual(calendar.component(.day, from: saved.nextRun), 21)
        }
    }

    func testInvalidScheduleIsRejectedBeforeBilling() async throws {
        var query = makeQuery(tools: [.dns, .sslCertificates])
        let store = makeStore { _ in
            XCTFail("Invalid schedule ran")
            return .failed
        }
        for input in ["htps://example.com", "https://example.com%20/", "https://example.com:99999",
                      "https://192.168.1.999", "https://https//example.com", "https://HTTP//example.org",
                      "https://[fe80::1%25en0%20]/"] {
            query.url = try XCTUnwrap(URL(string: input))
            XCTAssertFalse(store.save(query), input)
            let result = await ScheduledQueryRunner.run(query, loadBalance: {
                XCTFail("Invalid schedule checked credits")
                return nil
            }, availableModels: {
                XCTFail("Invalid schedule reached tool selection")
                return []
            }, saveResults: { _, _ in XCTFail("Invalid schedule saved history") })
            XCTAssertEqual(result, .invalidURL, input)
        }
        XCTAssertTrue(store.queries.isEmpty)
    }

    func testReloadOnlyPausesMalformedTargets() throws {
        var valid = makeQuery()
        valid.url = try XCTUnwrap(URL(string: "http://[fe80::1%25en0]:8080/status"))
        let inputs = ["https://[fe80::1%25en0%20]/", "https://192.168.1.999", "https://https//example.com"]
        let invalid = try inputs.map { input in
            var query = makeQuery(tools: [.dns])
            query.url = try XCTUnwrap(URL(string: input))
            return query
        }
        try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode([valid] + invalid).write(to: storageURL)

        let store = makeStore { _ in .completed }
        XCTAssertEqual(store.queries.map(\.id), ([valid] + invalid).map(\.id))
        XCTAssertEqual(store.queries.filter(\.isEnabled), [valid])
        for query in invalid {
            XCTAssertFalse(store.save(query))
        }
        XCTAssertTrue(store.save(valid))
    }

    func testLegacyInvalidSchedulePausesBeforeWakeAndClearsOverdueReminders() async throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let center = ScheduledReminderTestCenter()
        defaults.set(true, forKey: ScheduledQueryNotifications.reminderEnabledKey)
        let notifications = ScheduledQueryNotifications(defaults: defaults, client: center.client,
                                                        now: { now })
        var invalid = makeQuery(tools: [.dns], frequency: .daily)
        invalid.url = try XCTUnwrap(URL(string: "htps://example.com"))
        invalid.nextRun = now.addingTimeInterval(-60)
        invalid.lastAttempt = now.addingTimeInterval(-86460)
        invalid.lastResult = .invalidURL
        var valid = makeQuery()
        valid.nextRun = now.addingTimeInterval(3600)
        let previousID = ScheduledQueryNotifications.reminderID(for: invalid)
        let validID = ScheduledQueryNotifications.reminderID(for: valid)
        await notifications.updateReminders(for: [invalid, valid]).value
        XCTAssertEqual(Set(center.pending.keys), [previousID, validID])

        try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode([invalid, valid]).write(to: storageURL)
        var nextWake: Date?
        let store = ScheduledQueryStore(storageURL: storageURL, execute: { _ in
            XCTFail("Invalid schedule reached the runner")
            return .failed
        }, notify: { _ in XCTFail("Invalid schedule sent a notification") }, scheduleBackground: { queries in
            nextWake = queries.filter(\.isEnabled).map(\.nextRun).min()
        }, updateReminders: { notifications.updateReminders(for: $0) })
        var paused = invalid
        paused.isEnabled = false
        XCTAssertEqual(store.queries, [paused, valid])
        _ = await store.runDueQueries(now: now)
        XCTAssertEqual(store.queries, [paused, valid])
        XCTAssertEqual(nextWake, valid.nextRun)
        XCTAssertEqual(Set(center.pending.keys), [validID])
        XCTAssertFalse(store.save(invalid), "An existing invalid URL cannot be re-enabled")

        invalid.url = try XCTUnwrap(URL(string: "https://example.org:8443"))
        invalid.nextRun = now.addingTimeInterval(7200)
        XCTAssertTrue(store.save(invalid))
        XCTAssertTrue(try XCTUnwrap(store.queries.first).isEnabled)
        await notifications.updateReminders(for: store.queries).value
        let correctedID = ScheduledQueryNotifications.reminderID(for: invalid)
        XCTAssertEqual(Set(center.pending.keys), [validID, correctedID])
    }

    func testEmptyUnavailableAndInsufficientBalanceIssueNoQueriesAndSaveNoHistory() async {
        let query = makeQuery(tools: [.whois, .urlParse])
        let section = ScheduledTestSection(tool: .whois)
        let free = ScheduledTestSection(tool: .urlParse)
        var saves = 0
        for (balance, expected) in [(nil, ScheduledQuery.RunResult.balanceUnavailable), (0, .insufficientCredits), (59, .insufficientCredits)] {
            let result = await ScheduledQueryRunner.run(query, loadBalance: { balance }, availableModels: { [section, free] }, saveResults: { _, _ in saves += 1 })
            XCTAssertEqual(result, expected)
        }
        XCTAssertEqual(section.calls, 0)
        XCTAssertEqual(free.calls, 0)
        XCTAssertEqual(saves, 0)
    }

    func testFreeToolsCanQueryAndScheduleWithZeroOrUnknownCredits() async throws {
        let previousStore = StoreKitModel.shared
        defer { StoreKitModel.shared = previousStore }
        for refreshWallet in [true, false] {
            let wallet = CreditWallet(storage: MemoryCreditLedgerStorage())
            if refreshWallet { await wallet.refresh() }
            StoreKitModel.shared = StoreKitModel(wallet: wallet, defaults: defaults)
            XCTAssertEqual(wallet.balance, refreshWallet ? 0 : nil)

            let section = ScheduledTestSection(tool: .urlParse)
            let model = HostViewModel(defaults: defaults)
            model.sections = [HostViewSection(model: model, sectionModel: section)]
            let url = try XCTUnwrap(URL(string: "https://example.com"))
            var queried = false
            await model.query(url: url) { outcome in
                queried = true
                guard case let .completed(errors) = outcome else { return XCTFail("Free tools must not require credits") }
                XCTAssertTrue(errors.isEmpty)
            }
            XCTAssertTrue(queried)
            XCTAssertEqual(section.calls, 1)

            let center = ScheduledReminderTestCenter()
            defaults.set(true, forKey: ScheduledQueryNotifications.enabledKey)
            defaults.set(true, forKey: ScheduledQueryNotifications.creditEnabledKey)
            let notifications = ScheduledQueryNotifications(defaults: defaults, client: center.client)
            var saves = 0
            let store = makeStore(execute: { query in
                await ScheduledQueryRunner.run(query, loadBalance: {
                    XCTFail("A free schedule must not load the wallet")
                    return wallet.balance
                }, availableModels: { [section] }, saveResults: { _, _ in saves += 1 })
            }, notify: { await notifications.sendResult(for: $0) })
            let query = ScheduledQuery(url: url, nextRun: .now, frequency: .once, model: model, overrides: .init())
            XCTAssertTrue(store.save(query))
            let success = await store.runDueQueries()
            XCTAssertTrue(success)
            XCTAssertEqual(section.calls, 2)
            XCTAssertEqual(saves, 1)
            XCTAssertEqual(store.queries.first { $0.id == query.id }?.lastResult, .completed)
            XCTAssertEqual(center.added.count, 1)
            XCTAssertEqual(center.added.first?.content.title, "Scheduled Query Finished")
            XCTAssertEqual(wallet.balance, refreshWallet ? 0 : nil)
        }
    }

    func testFreeCachedSchedulesRunWithoutLoadingBalance() async throws {
        var query = makeQuery(tools: [.whois])
        query.url = try XCTUnwrap(URL(string: "https://example.com"))
        let section = ScheduledTestSection(tool: .whois)
        var saves = 0
        let result = await ScheduledQueryRunner.run(query, loadBalance: {
            XCTFail("A free cached query must not load the wallet")
            return nil
        }, availableModels: { [section] }, saveResults: { _, _ in saves += 1 })
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(section.creditCost(for: query.url), 0)
        XCTAssertEqual(section.calls, 1)
        XCTAssertEqual(saves, 1)
    }

    func testFormerFreeSchedulesWaitForReviewBeforeRunningHostedTools() async throws {
        var hosted = makeQuery(tools: [.whois])
        hosted.url = try XCTUnwrap(URL(string: "https://GOOGLE.com:443"))
        var local = makeQuery(tools: [.urlParse])
        local.url = hosted.url
        var paid = makeQuery(tools: [.whois])
        paid.url = try XCTUnwrap(URL(string: "https://google.com/other"))
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode([hosted, local, paid])) as? [[String: Any]])
        for index in legacy.indices { legacy[index].removeValue(forKey: "reviewedExampleOnlyPricing") }
        try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: legacy).write(to: storageURL)

        var runs = [UUID]()
        let store = makeStore { query in
            runs.append(query.id)
            return .completed
        }
        _ = await store.runDueQueries()
        XCTAssertEqual(Set(runs), [local.id, paid.id])
        var paused = try XCTUnwrap(store.queries.first { $0.id == hosted.id })
        XCTAssertFalse(paused.isEnabled)
        XCTAssertTrue(paused.needsPricingReview)
        XCTAssertNil(paused.lastAttempt)
        paused.isEnabled = true
        XCTAssertTrue(store.save(paused))
        let reopened = makeStore { query in
            runs.append(query.id)
            return .completed
        }
        _ = await reopened.runDueQueries()
        XCTAssertEqual(runs.last, hosted.id)
        XCTAssertFalse(try XCTUnwrap(reopened.queries.first { $0.id == hosted.id }).needsPricingReview)
    }

    func testCreditGateUsesTotalSavedOptionCosts() async throws {
        let model = HostViewModel(defaults: defaults)
        model.disabledTools = HostTool.allCases.filter { ![HostTool.reputation, .whois].contains($0) }.map(\.serviceName)
        var overrides = HostToolPreferences()
        try overrides.set("full", for: .reputation, option: XCTUnwrap(HostTool.reputation.options.first { $0.id == "mode" }))
        let query = try ScheduledQuery(url: XCTUnwrap(URL(string: "https://example.net")), nextRun: .now, model: model, overrides: overrides)
        let reputation = ScheduledTestSection(tool: .reputation)
        let whois = ScheduledTestSection(tool: .whois)
        let result = await ScheduledQueryRunner.run(query, loadBalance: { 2340 }, availableModels: { [reputation, whois] }, saveResults: { _, _ in XCTFail("Unexpected history") })
        XCTAssertEqual(result, .insufficientCredits)
        XCTAssertEqual(reputation.calls + whois.calls, 0)
        XCTAssertEqual(reputation.querySettings?.values["mode"], "full")
    }

    func testHistorySavePersistsSnapshotAndMergesIntoVisibleHistory() async throws {
        let container = PersistenceController(inMemory: true).container
        let section = ScheduledTestSection(tool: .urlParse)
        _ = try await section.query()
        let url = try XCTUnwrap(URL(string: "https://example.com/path?query=1"))
        try ScheduledQueryRunner.saveHistory([section], url, in: container)
        let entries = try container.viewContext.fetch(HostDataGroup.fetchAllRequest())
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.url, url)
        XCTAssertEqual(entries.first?.results.first?.data, Data("saved".utf8))
        XCTAssertEqual(entries.first?.results.first?.service, HostTool.urlParse.serviceName)
    }

    func testRunnerCancellationStopsToolsWithoutSavingHistory() async {
        let section = ScheduledTestSection(tool: .urlParse)
        section.delay = true
        let query = makeQuery()
        let task = Task {
            await ScheduledQueryRunner.run(query, loadBalance: { 1 }, availableModels: { [section] }, saveResults: { _, _ in XCTFail("Cancelled run saved history") })
        }
        while section.calls == 0 { await Task.yield() }
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result, .interrupted)
        XCTAssertNil(section.dataToCopy)
    }

    func testExactBalanceRunsSavedConfigurationAndSavesURLAndResults() async {
        let query = makeQuery(tools: [.whois])
        let section = ScheduledTestSection(tool: .whois)
        var saves = 0
        let result = await ScheduledQueryRunner.run(query, loadBalance: { 60 }, availableModels: { [section] }, saveResults: { sections, url in
            saves += 1
            XCTAssertEqual(url, query.url)
            XCTAssertEqual(sections.count, 1)
            XCTAssertEqual(sections.first?.dataToCopy, "saved")
        })
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(section.calls, 1)
        XCTAssertEqual(section.querySettings, query.configuration(for: .whois))
        XCTAssertEqual(saves, 1)
    }

    func testErrorsAndHistoryFailureHaveDistinctResults() async {
        let section = ScheduledTestSection(tool: .urlParse)
        section.shouldFail = true
        let partial = await ScheduledQueryRunner.run(makeQuery(), loadBalance: { 1 }, availableModels: { [section] }, saveResults: { sections, _ in
            XCTAssertEqual((sections.first?.lookupFailure as? URLError)?.code, .notConnectedToInternet)
        })
        XCTAssertEqual(partial, .completedWithErrors)
        section.shouldFail = false
        let unsaved = await ScheduledQueryRunner.run(makeQuery(), loadBalance: { 1 }, availableModels: { [section] }, saveResults: { _, _ in throw URLError(.cannotWriteToFile) })
        XCTAssertEqual(unsaved, .failed)
    }

    func testStorePersistsClaimBeforeExecutingAndDoesNotReplayOverdueRuns() async {
        let query = makeQuery()
        var calls = 0
        var notifications = 0
        let store = makeStore(execute: { query in
            calls += 1
            let persisted = try! JSONDecoder().decode([ScheduledQuery].self, from: Data(contentsOf: self.storageURL))
            XCTAssertEqual(persisted.first?.lastResult, .interrupted)
            XCTAssertGreaterThan(persisted.first!.nextRun, query.nextRun)
            return .completed
        }, notify: { _ in notifications += 1 })
        store.save(query)
        let now = query.nextRun.addingTimeInterval(10 * 86400)
        let first = await store.runDueQueries(now: now)
        let second = await store.runDueQueries(now: now)
        XCTAssertTrue(first && second)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(notifications, 1)
        let reloaded = makeStore(execute: { _ in XCTFail("Replayed run"); return .failed })
        XCTAssertEqual(reloaded.queries, store.queries)
        _ = await reloaded.runDueQueries(now: now)
    }

    func testCreditSkippedRunsNotifyOnceAndKeepTheirSavedStatus() async {
        var notified: [ScheduledQuery] = []
        let store = makeStore(execute: { _ in .insufficientCredits }, notify: { notified.append($0) })
        store.save(makeQuery(frequency: .once))
        _ = await store.runDueQueries()
        _ = await store.runDueQueries()
        XCTAssertEqual(store.queries.first?.lastResult, .insufficientCredits)
        XCTAssertEqual(store.queries.first?.isEnabled, false)
        XCTAssertEqual(notified.count, 1)
        XCTAssertEqual(notified.first?.lastResult, .insufficientCredits)
        XCTAssertEqual(notified.first?.lastResult?.didRun, false)
    }

    func testStorageFailurePreventsExecutionAndPreservesSchedule() async throws {
        let store = makeStore(execute: { _ in XCTFail("Ran without saving claim"); return .failed })
        let query = makeQuery()
        XCTAssertTrue(store.save(query))
        // Make the destination's parent a file so an atomic save cannot succeed.
        let directory = storageURL.deletingLastPathComponent()
        try FileManager.default.removeItem(at: directory)
        try Data().write(to: directory)
        let success = await store.runDueQueries()
        XCTAssertFalse(success)
        XCTAssertTrue(store.storageUnavailable)
        XCTAssertEqual(store.queries, [query])
    }

    func testConcurrentWakeupsExecuteOnlyOnceAndCancellationSendsNoNotification() async {
        var calls = 0
        let store = makeStore(execute: { _ in
            calls += 1
            try? await Task.sleep(for: .seconds(30))
            return .completed
        }, notify: { _ in XCTFail("Cancelled run notified") })
        store.save(makeQuery())
        let first = Task { await store.runDueQueries() }
        while calls == 0 { await Task.yield() }
        let second = Task { await store.runDueQueries() }
        await Task.yield()
        store.cancelCurrentRun()
        let results = await (first.value, second.value)
        XCTAssertFalse(results.0)
        XCTAssertFalse(results.1)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(store.queries.first?.lastResult, .interrupted)
    }

    func testPausedAndFutureSchedulesDoNotRunAndDeletePersists() async {
        let store = makeStore(execute: { _ in XCTFail("Unexpected query"); return .failed })
        var paused = makeQuery()
        paused.isEnabled = false
        var future = makeQuery()
        future.nextRun = .distantFuture
        store.save(paused)
        store.save(future)
        _ = await store.runDueQueries()
        store.delete(paused.id)
        XCTAssertEqual(store.queries.map(\.id), [future.id])
        XCTAssertEqual(makeStore(execute: { _ in .failed }).queries.map(\.id), [future.id])
    }

    func testForegroundRunFinishesHistoryAndNotificationAfterBackgrounding() async {
        let section = ScheduledTestSection(tool: .whois)
        var continuation: CheckedContinuation<Void, Never>?
        section.beforeResult = { await withCheckedContinuation { continuation = $0 } }
        var saves = 0
        var notifications = 0
        var allowances = 0
        var finishes = 0
        let store = makeStore(execute: { query in
            await ScheduledQueryRunner.run(query, loadBalance: { 60 }, availableModels: { [section] }, saveResults: { _, _ in saves += 1 })
        }, notify: { _ in notifications += 1 }, beginForegroundExecution: { _ in
            allowances += 1
            return { finishes += 1 }
        })
        let query = makeQuery(tools: [.whois], frequency: .once)
        var later = makeQuery(frequency: .once)
        later.nextRun = query.nextRun.addingTimeInterval(1)
        store.save(query)
        store.save(later)
        store.setActive(true)
        while continuation == nil { await Task.yield() }
        let joined = Task { await store.runDueQueries() }
        await Task.yield()
        store.setActive(false)
        continuation?.resume()
        let success = await joined.value
        // The initiating caller also finishes its reminder/allowance cleanup.
        while finishes == 0 { await Task.yield() }
        XCTAssertTrue(success)
        XCTAssertEqual(saves, 1)
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(section.calls, 1)
        XCTAssertEqual(allowances, 1)
        XCTAssertEqual(finishes, 1)
        XCTAssertEqual(store.queries.first { $0.id == query.id }?.lastResult, .completed)
        XCTAssertNil(store.queries.first { $0.id == later.id }?.lastAttempt)
    }

    func testForegroundAllowanceExpirationCancelsOnlyItsOwnRun() async {
        var expiration: (@MainActor () -> Void)?
        var finishes = 0
        var calls = 0
        var delay = true
        var waitForResult = false
        var continuation: CheckedContinuation<Void, Never>?
        let store = makeStore(execute: { _ in
            calls += 1
            if delay {
                do { try await Task.sleep(for: .seconds(30)) } catch { return .interrupted }
            }
            if waitForResult { await withCheckedContinuation { continuation = $0 } }
            return .completed
        }, beginForegroundExecution: { expired in
            expiration = expired
            return { finishes += 1 }
        })
        store.save(makeQuery(frequency: .once))
        store.setActive(true)
        while calls == 0 { await Task.yield() }
        let joined = Task { await store.runDueQueries() }
        await Task.yield()
        expiration?()
        let success = await joined.value
        while finishes == 0 { await Task.yield() }
        XCTAssertFalse(success)
        XCTAssertEqual(store.queries.first?.lastResult, .interrupted)
        XCTAssertEqual(finishes, 1)

        store.setActive(false)
        delay = false
        waitForResult = true
        let next = makeQuery(frequency: .once)
        store.save(next)
        let nextRun = Task { await store.runDueQueries() }
        while continuation == nil { await Task.yield() }
        // A queued expiration from the finished allowance must not cancel a later worker.
        expiration?()
        continuation?.resume()
        let nextSuccess = await nextRun.value
        XCTAssertTrue(nextSuccess)
        XCTAssertEqual(store.queries.first { $0.id == next.id }?.lastResult, .completed)
        XCTAssertEqual(finishes, 1)
    }

    func testUnavailableForegroundAllowanceLeavesOccurrenceUnclaimed() async {
        var requested = false
        let store = makeStore(execute: { _ in XCTFail("Ran without a background allowance"); return .failed }, beginForegroundExecution: { _ in
            requested = true
            return nil
        })
        let query = makeQuery(frequency: .once)
        store.save(query)
        store.setActive(true)
        let success = await store.runDueQueries()
        store.setActive(false)
        XCTAssertFalse(success)
        XCTAssertTrue(requested)
        XCTAssertEqual(store.queries, [query])
    }

    func testQueuedForegroundWakeupDoesNotStartAfterAppBackgrounds() async {
        let started = expectation(description: "A queued foreground wakeup must stay idle")
        started.isInverted = true
        let store = makeStore(execute: { _ in
            started.fulfill()
            return .completed
        }, beginForegroundExecution: { _ in
            XCTFail("Requested an allowance after backgrounding")
            return nil
        })
        let query = makeQuery(frequency: .once)
        store.save(query)
        store.setActive(true)
        store.setActive(false)
        await fulfillment(of: [started], timeout: 0.1)
        XCTAssertEqual(store.queries, [query])
    }

    func testOpenDraftKeepsAdvancedTimingAndLatestRunStatus() async {
        let query = makeQuery()
        var draft = ScheduledQueryDraft(query: query)
        draft.query.includeNewTools = true
        let store = makeStore(execute: { _ in .completed })
        store.save(query)
        _ = await store.runDueQueries()
        let current = store.queries[0]
        let resolved = draft.resolvingChanges(from: current)
        XCTAssertGreaterThan(resolved.nextRun, .now)
        XCTAssertEqual(resolved.nextRun, current.nextRun)
        XCTAssertEqual(resolved.recurrenceAnchor, current.recurrenceAnchor)
        XCTAssertEqual(resolved.lastAttempt, current.lastAttempt)
        XCTAssertEqual(resolved.lastResult, .completed)
        XCTAssertTrue(resolved.includeNewTools)
        XCTAssertTrue(store.save(resolved))
        XCTAssertEqual(store.queries[0].nextRun, current.nextRun)
    }

    func testOpenOneTimeDraftStaysFinishedUntilUserExplicitlyReenablesIt() async {
        let query = makeQuery(frequency: .once)
        var draft = ScheduledQueryDraft(query: query)
        let store = makeStore(execute: { _ in .completed })
        store.save(query)
        _ = await store.runDueQueries()
        let current = store.queries[0]
        XCTAssertFalse(draft.resolvingChanges(from: current).isEnabled)
        draft.setEnabled(true)
        let next = Date(timeIntervalSinceNow: 3600)
        draft.setNextRun(next)
        let resolved = draft.resolvingChanges(from: current)
        XCTAssertTrue(resolved.isEnabled)
        XCTAssertEqual(resolved.nextRun, next)
        XCTAssertEqual(resolved.lastResult, .completed)
    }

    func testOpenDraftPreservesExplicitTimingPauseAndOtherEdits() {
        let query = makeQuery()
        var draft = ScheduledQueryDraft(query: query)
        let editedDate = Date(timeIntervalSinceNow: 7200)
        draft.setNextRun(editedDate)
        draft.setEnabled(false)
        draft.query.frequency = .weekly
        draft.query.includeNewTools = true
        var current = query
        current.beginAttempt(at: .now)
        current.lastResult = .completedWithErrors
        let resolved = draft.resolvingChanges(from: current)
        XCTAssertEqual(resolved.nextRun, editedDate)
        XCTAssertNil(resolved.recurrenceAnchor)
        XCTAssertFalse(resolved.isEnabled)
        XCTAssertEqual(resolved.frequency, .weekly)
        XCTAssertTrue(resolved.includeNewTools)
        XCTAssertEqual(resolved.lastAttempt, current.lastAttempt)
        XCTAssertEqual(resolved.lastResult, .completedWithErrors)
        XCTAssertEqual(draft.resolvingChanges(from: nil), draft.query)
    }

    func testOverdueRemindersAreOptInAndUseTheirOwnDelayAndPreference() async throws {
        let center = ScheduledReminderTestCenter()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var query = makeQuery()
        query.nextRun = now.addingTimeInterval(3600)
        let notifications = ScheduledQueryNotifications(defaults: defaults, client: center.client, now: { now })
        await notifications.updateReminders(for: [query]).value
        XCTAssertTrue(center.pending.isEmpty)
        defaults.set(true, forKey: ScheduledQueryNotifications.reminderEnabledKey)
        await notifications.updateReminders(for: [query]).value
        let request = try XCTUnwrap(center.pending.values.first)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(try XCTUnwrap(trigger.nextTriggerDate()).timeIntervalSince(query.nextRun), 300, accuracy: 1)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(notifications.presentationOptions(for: request), [.banner, .list, .sound])
        XCTAssertFalse(defaults.bool(forKey: ScheduledQueryNotifications.enabledKey))

        defaults.set(15, forKey: ScheduledQueryNotifications.reminderDelayKey)
        await notifications.updateReminders(for: [query]).value
        XCTAssertEqual(center.pending.count, 1)
        let updated = try XCTUnwrap(center.pending[request.identifier])
        let updatedTrigger = try XCTUnwrap(updated.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(try XCTUnwrap(updatedTrigger.nextTriggerDate()).timeIntervalSince(query.nextRun), 900, accuracy: 1)
        defaults.set(1, forKey: ScheduledQueryNotifications.reminderDelayKey)
        await notifications.updateReminders(for: [query]).value
        let resetTrigger = try XCTUnwrap(center.pending[request.identifier]?.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(try XCTUnwrap(resetTrigger.nextTriggerDate()).timeIntervalSince(query.nextRun), 300, accuracy: 1)
    }

    func testOverdueReminderUsesAnExplicitGregorianCalendarAndAbsoluteDeadline() async throws {
        let center = ScheduledReminderTestCenter()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var query = makeQuery()
        query.nextRun = now.addingTimeInterval(3600)
        defaults.set(true, forKey: ScheduledQueryNotifications.reminderEnabledKey)
        let notifications = ScheduledQueryNotifications(defaults: defaults, client: center.client, now: { now })
        await notifications.updateReminders(for: [query]).value
        let request = try XCTUnwrap(center.pending.values.first)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        // A missing calendar interprets the Gregorian year as a Buddhist/Hebrew year.
        XCTAssertEqual(trigger.dateComponents.calendar?.identifier, .gregorian)
        XCTAssertEqual(trigger.dateComponents.calendar?.timeZone, .gmt)
        XCTAssertEqual(trigger.dateComponents.timeZone, .gmt)
        XCTAssertEqual(try XCTUnwrap(trigger.nextTriggerDate()).timeIntervalSince(query.nextRun), 300, accuracy: 1)
    }

    func testScheduleChangesAndNotificationOptOutClearOnlyTheirReminders() async {
        let center = ScheduledReminderTestCenter()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var query = makeQuery()
        query.nextRun = now.addingTimeInterval(3600)
        defaults.set(true, forKey: ScheduledQueryNotifications.reminderEnabledKey)
        let notifications = ScheduledQueryNotifications(defaults: defaults, client: center.client, now: { now })
        let unrelated = UNNotificationRequest(identifier: "other-feature", content: UNMutableNotificationContent(), trigger: nil)
        center.pending[unrelated.identifier] = unrelated
        center.delivered = [unrelated.identifier]
        await notifications.updateReminders(for: [query]).value
        let originalID = ScheduledQueryNotifications.reminderID(for: query)
        center.delivered.insert(originalID)
        query.nextRun.addTimeInterval(7200)
        await notifications.updateReminders(for: [query]).value
        XCTAssertNil(center.pending[originalID])
        XCTAssertFalse(center.delivered.contains(originalID))
        XCTAssertNotNil(center.pending[ScheduledQueryNotifications.reminderID(for: query)])
        query.isEnabled = false
        await notifications.updateReminders(for: [query]).value
        XCTAssertEqual(Set(center.pending.keys), [unrelated.identifier])
        query.isEnabled = true
        await notifications.updateReminders(for: [query]).value
        defaults.set(false, forKey: ScheduledQueryNotifications.reminderEnabledKey)
        await notifications.updateReminders(for: [query]).value
        XCTAssertEqual(Set(center.pending.keys), [unrelated.identifier])
        XCTAssertEqual(center.delivered, [unrelated.identifier])
        XCTAssertTrue(notifications.presentationOptions(for: unrelated).isEmpty)

        defaults.set(true, forKey: ScheduledQueryNotifications.reminderEnabledKey)
        await notifications.updateReminders(for: [query]).value
        await notifications.updateReminders(for: []).value
        XCTAssertEqual(Set(center.pending.keys), [unrelated.identifier])
        center.authorization = .denied
        await notifications.updateReminders(for: [query]).value
        XCTAssertEqual(Set(center.pending.keys), [unrelated.identifier])
    }

    func testStartingAttemptClearsPendingAndDeliveredReminderBeforeQueryAndArmsNextOccurrence() async {
        let center = ScheduledReminderTestCenter()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        defaults.set(true, forKey: ScheduledQueryNotifications.reminderEnabledKey)
        let notifications = ScheduledQueryNotifications(defaults: defaults, client: center.client, now: { now })
        var query = makeQuery()
        query.nextRun = now.addingTimeInterval(3600)
        let originalID = ScheduledQueryNotifications.reminderID(for: query)
        var calls = 0
        let store = ScheduledQueryStore(storageURL: storageURL, execute: { _ in
            calls += 1
            XCTAssertNil(center.pending[originalID])
            XCTAssertFalse(center.delivered.contains(originalID))
            return .insufficientCredits
        }, notify: { await notifications.sendResult(for: $0) }, scheduleBackground: { _ in },
        updateReminders: { notifications.updateReminders(for: $0) })
        store.save(query)
        await notifications.updateReminders(for: store.queries).value
        XCTAssertNotNil(center.pending[originalID])
        center.delivered.insert(originalID)
        _ = await store.runDueQueries(now: query.nextRun.addingTimeInterval(7 * 86400))
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(center.pending.count, 1)
        XCTAssertEqual(Set(center.pending.keys), Set(store.queries.map(ScheduledQueryNotifications.reminderID)))
        XCTAssertTrue(store.queries.allSatisfy { $0.nextRun > query.nextRun.addingTimeInterval(7 * 86400) })
        store.delete(query.id)
        await notifications.updateReminders(for: store.queries).value
        XCTAssertTrue(center.pending.isEmpty)
    }

    func testDeliveredOverdueReminderDoesNotRepeatWhileWaitingForAppToRunSchedule() async {
        let center = ScheduledReminderTestCenter()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var query = makeQuery()
        query.nextRun = now.addingTimeInterval(-7 * 86400)
        let id = ScheduledQueryNotifications.reminderID(for: query)
        center.delivered.insert(id)
        defaults.set(true, forKey: ScheduledQueryNotifications.reminderEnabledKey)
        let notifications = ScheduledQueryNotifications(defaults: defaults, client: center.client, now: { now })
        await notifications.updateReminders(for: [query]).value
        await notifications.updateReminders(for: [query]).value
        XCTAssertTrue(center.added.isEmpty)
        XCTAssertEqual(center.delivered, [id])
        center.delivered.removeAll()
        await notifications.updateReminders(for: [query]).value
        XCTAssertTrue(center.added.isEmpty)
    }

    func testSuspendedNotificationAddCannotRestoreReminderAfterScheduleIsPaused() async {
        let center = ScheduledReminderTestCenter()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        var query = makeQuery()
        query.nextRun = now.addingTimeInterval(3600)
        defaults.set(true, forKey: ScheduledQueryNotifications.reminderEnabledKey)
        let notifications = ScheduledQueryNotifications(defaults: defaults, client: center.client, now: { now })
        var continuation: CheckedContinuation<Void, Never>?
        center.beforeAdd = { await withCheckedContinuation { continuation = $0 } }
        let first = notifications.updateReminders(for: [query])
        while continuation == nil { await Task.yield() }
        query.isEnabled = false
        let second = notifications.updateReminders(for: [query])
        continuation?.resume()
        await first.value
        await second.value
        XCTAssertEqual(center.added.count, 1)
        XCTAssertTrue(center.pending.isEmpty)
        XCTAssertTrue(notifications.presentationOptions(for: center.added[0]).isEmpty)
    }

    func testEmptyAndInsufficientCreditSkipsSendOneActionableAlertPerAttempt() async {
        let center = ScheduledReminderTestCenter()
        defaults.set(true, forKey: ScheduledQueryNotifications.creditEnabledKey)
        defaults.set(true, forKey: ScheduledQueryNotifications.enabledKey)
        let notifications = ScheduledQueryNotifications(defaults: defaults, client: center.client)
        let section = ScheduledTestSection(tool: .whois)
        var saves = 0
        for balance in [0, 59] {
            let store = makeStore(execute: { query in
                await ScheduledQueryRunner.run(query, loadBalance: { balance }, availableModels: { [section] }, saveResults: { _, _ in saves += 1 })
            }, notify: { await notifications.sendResult(for: $0) })
            store.save(makeQuery(tools: [.whois], frequency: .once))
            _ = await store.runDueQueries()
            _ = await store.runDueQueries()
        }
        XCTAssertEqual(section.calls, 0)
        XCTAssertEqual(saves, 0)
        XCTAssertEqual(center.added.count, 2)
        XCTAssertEqual(Set(center.added.map(\.identifier)).count, 2)
        for alert in center.added {
            XCTAssertTrue(alert.identifier.hasPrefix(ScheduledQueryNotifications.creditPrefix))
            XCTAssertEqual(alert.content.title, "Scheduled Query Needs Credits")
            XCTAssertTrue(alert.content.body.contains("example.com"))
            XCTAssertTrue(alert.content.body.contains("skipped"))
            XCTAssertTrue(alert.content.body.contains("add credits"))
            XCTAssertNil(alert.trigger)
            XCTAssertEqual(notifications.presentationOptions(for: alert), [.banner, .list, .sound])
        }
    }

    func testCreditNotificationPreferencePermissionAndUnknownBalanceAreRespected() async {
        let center = ScheduledReminderTestCenter()
        let notifications = ScheduledQueryNotifications(defaults: defaults, client: center.client)
        var query = makeQuery()
        query.lastAttempt = .now
        query.lastResult = .insufficientCredits
        defaults.set(true, forKey: ScheduledQueryNotifications.enabledKey)
        await notifications.sendResult(for: query)
        XCTAssertTrue(center.added.isEmpty)
        defaults.set(true, forKey: ScheduledQueryNotifications.creditEnabledKey)
        center.authorization = .denied
        await notifications.sendResult(for: query)
        XCTAssertTrue(center.added.isEmpty)
        center.authorization = .authorized
        defaults.set(false, forKey: ScheduledQueryNotifications.enabledKey)
        for result in [ScheduledQuery.RunResult.balanceUnavailable, .failed, .interrupted, .completed, .completedWithErrors] {
            query.lastResult = result
            await notifications.sendResult(for: query)
        }
        XCTAssertTrue(center.added.isEmpty)
        let store = makeStore(execute: { _ in .balanceUnavailable }, notify: { _ in XCTFail("Unknown balance is not insufficient credits") })
        store.save(makeQuery(frequency: .once))
        _ = await store.runDueQueries()
    }

    func testCreditExhaustionDuringRunSavesAvailableResultsAndSendsOneCreditAlert() async throws {
        let paid = ScheduledTestSection(tool: .whois)
        paid.queryError = CreditError.insufficientBalance(required: 60, available: 0)
        let free = ScheduledTestSection(tool: .urlParse)
        var query = makeQuery(tools: [.whois, .urlParse])
        var saves = 0
        let result = await ScheduledQueryRunner.run(query, loadBalance: { 60 }, availableModels: { [paid, free] }, saveResults: { sections, _ in
            saves += 1
            XCTAssertNil(sections.first { $0.service.hostTool == .whois }?.dataToCopy)
            XCTAssertEqual(sections.first { $0.service.hostTool == .urlParse }?.dataToCopy, "saved")
        })
        XCTAssertEqual(result, .completedWithCreditErrors)
        XCTAssertEqual(saves, 1)
        XCTAssertTrue(result.didRun)
        XCTAssertTrue(result.needsCredits)
        query.lastAttempt = .now
        query.lastResult = result
        let center = ScheduledReminderTestCenter()
        let notifications = ScheduledQueryNotifications(defaults: defaults, client: center.client)
        defaults.set(true, forKey: ScheduledQueryNotifications.creditEnabledKey)
        defaults.set(true, forKey: ScheduledQueryNotifications.enabledKey)
        await notifications.sendResult(for: query)
        XCTAssertEqual(center.added.count, 1)
        let alert = try XCTUnwrap(center.added.first)
        XCTAssertTrue(alert.content.body.contains("Some tools"))
        XCTAssertTrue(alert.content.body.contains("Check Host History"))
        XCTAssertFalse(alert.content.body.contains("was skipped"))
        defaults.set(false, forKey: ScheduledQueryNotifications.enabledKey)
        XCTAssertFalse(notifications.presentationOptions(for: alert).isEmpty)
        defaults.set(false, forKey: ScheduledQueryNotifications.creditEnabledKey)
        XCTAssertTrue(notifications.presentationOptions(for: alert).isEmpty)
        defaults.set(true, forKey: ScheduledQueryNotifications.enabledKey)
        await notifications.sendResult(for: query)
        XCTAssertEqual(center.added.last?.content.title, "Scheduled Query Finished")
    }
}

@MainActor
private final class ScheduledReminderTestCenter {
    var authorization: UNAuthorizationStatus = .authorized
    var pending: [String: UNNotificationRequest] = [:]
    var delivered: Set<String> = []
    var added: [UNNotificationRequest] = []
    var beforeAdd: (() async -> Void)?

    var client: ScheduledQueryNotifications.NotificationClient {
        .init(authorization: { self.authorization }, pending: { Array(self.pending.values) },
              deliveredIDs: { Array(self.delivered) }, add: { request in
                  self.added.append(request)
                  await self.beforeAdd?()
                  self.pending[request.identifier] = request
              }, removePending: { ids in
                  for id in ids { self.pending.removeValue(forKey: id) }
              }, removeDelivered: { self.delivered.subtract($0) })
    }
}

private final class ScheduledTestSection: HostSectionModel {
    var calls = 0
    var shouldFail = false
    var queryError: Error?
    var delay = false
    @MainActor var beforeResult: (() async -> Void)?

    init(tool: HostTool) {
        let service: Service = tool.serviceID.map {
            WhoisXMLService(name: tool.serviceName, description: "Test", id: $0)
        } ?? ScheduledTestService(name: tool.serviceName)
        super.init(WhoisXml.current, service: service)
    }

    required init() { fatalError("Use init(tool:)") }

    @MainActor override func query(url _: URL? = nil) async throws -> Data {
        calls += 1
        await beforeResult?()
        if delay { try await Task.sleep(for: .seconds(30)) }
        if shouldFail { throw URLError(.notConnectedToInternet) }
        if let queryError { throw queryError }
        dataToCopy = "saved"
        return Data("saved".utf8)
    }
}

private final class ScheduledTestService: Service {
    let name: String
    var description: String { name }
    init(name: String) { self.name = name }
    func endpoint(_: [String: Any?]?) -> DataFeedEndpoint? { nil }
    func query<T: Codable>(_: [String: Any?]?) async throws -> T { throw URLError(.unsupportedURL) }
}
