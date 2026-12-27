import Foundation
import Observation

@MainActor
@Observable
final class ScheduledQueryStore {
    static let shared = ScheduledQueryStore()
    nonisolated static var storageURL: URL? {
        storageURL(arguments: ProcessInfo.processInfo.arguments, environment: ProcessInfo.processInfo.environment)
    }

    nonisolated static func storageURL(arguments: [String], environment: [String: String]) -> URL? {
        #if DEBUG
            // The identifier survives relaunches that preserve preferences by removing UI-Testing.
            let storeIdentifier = environment["NETUTILS_UI_TEST_STORE_ID"].flatMap(UUID.init(uuidString:))
            if arguments.contains("UI-Testing") || storeIdentifier != nil { return nil }
        #endif
        return URL.applicationSupportDirectory.appending(path: "ScheduledQueries/queries-v1.json")
    }

    private(set) var queries: [ScheduledQuery]
    private(set) var runningID: UUID?
    var backgroundSchedulingUnavailable = false
    private(set) var storageUnavailable = false
    // A nil URL keeps UI fixtures editable in memory without scheduling or running them.
    private let storageURL: URL?
    private let execute: @MainActor (ScheduledQuery) async -> ScheduledQuery.RunResult
    private let notify: @MainActor (ScheduledQuery) async -> Void
    private let scheduleBackground: @MainActor ([ScheduledQuery]) -> Void
    private let updateReminders: @MainActor ([ScheduledQuery]) -> Task<Void, Never>?
    private let beginForegroundExecution: @MainActor (@escaping @MainActor () -> Void) -> (@MainActor () -> Void)?
    private var reminderUpdate: Task<Void, Never>?
    private var worker: Task<Bool, Never>?
    private var wakeTimer: Timer?
    private var isActive = false

    init(storageURL: URL? = ScheduledQueryStore.storageURL,
         execute: @escaping @MainActor (ScheduledQuery) async -> ScheduledQuery.RunResult = { await ScheduledQueryRunner.run($0) },
         notify: @escaping @MainActor (ScheduledQuery) async -> Void = { await ScheduledQueryNotifications.shared.sendResult(for: $0) },
         scheduleBackground: @escaping @MainActor ([ScheduledQuery]) -> Void = { LocalQueryScheduler.submit($0) },
         updateReminders: @escaping @MainActor ([ScheduledQuery]) -> Task<Void, Never>? = { ScheduledQueryNotifications.shared.updateReminders(for: $0) },
         beginForegroundExecution: @escaping @MainActor (@escaping @MainActor () -> Void) -> (@MainActor () -> Void)? = LocalQueryScheduler.beginForegroundExecution) {
        self.storageURL = storageURL
        self.execute = execute
        self.notify = notify
        self.scheduleBackground = scheduleBackground
        self.updateReminders = updateReminders
        self.beginForegroundExecution = beginForegroundExecution
        guard let storageURL else {
            queries = []
            return
        }
        do {
            queries = try JSONDecoder().decode([ScheduledQuery].self, from: Data(contentsOf: storageURL))
            // Apply before the first foreground or background wake, even if storage is read-only.
            for index in queries.indices
                where !queries[index].hasValidURL || queries[index].needsPricingReview {
                queries[index].isEnabled = false
            }
        } catch CocoaError.fileReadNoSuchFile {
            queries = []
        } catch {
            queries = []
            storageUnavailable = true
        }
    }

    @discardableResult
    func save(_ query: ScheduledQuery) -> Bool {
        guard query.hasValidURL else { return false }
        var query = query
        if query.isEnabled { query.reviewedExampleOnlyPricing = true }
        var updated = queries
        if let index = updated.firstIndex(where: { $0.id == query.id }) {
            if query.nextRun != updated[index].nextRun || query.frequency != updated[index].frequency {
                query.recurrenceAnchor = nil
            }
            updated[index] = query
        } else {
            updated.append(query)
        }
        guard persist(updated) else { return false }
        if runningID == query.id { worker?.cancel() }
        return true
    }

    @discardableResult
    func delete(_ id: UUID) -> Bool {
        guard persist(queries.filter { $0.id != id }) else { return false }
        if runningID == id { worker?.cancel() }
        return true
    }

    func setActive(_ active: Bool) {
        isActive = active
        reschedule()
        if active {
            Task {
                guard isActive else { return }
                _ = await runDueQueries()
            }
        }
    }

    func runDueQueries(now: Date = .now) async -> Bool {
        guard storageURL != nil else { return true }
        guard !Task.isCancelled else { return false }
        if let worker { return await worker.value }
        let startedInForeground = isActive
        let task = Task { await processDueQueries(now: now, startedInForeground: startedInForeground) }
        worker = task
        let needsAllowance = startedInForeground && queries.contains { $0.isEnabled && $0.nextRun <= now }
        let finishExecution = needsAllowance ? beginForegroundExecution { task.cancel() } : nil
        defer { finishExecution?() }
        // Do not consume an occurrence if iOS cannot protect its foreground work.
        if needsAllowance, finishExecution == nil { task.cancel() }
        let success = await task.value
        worker = nil
        reschedule()
        await reminderUpdate?.value
        return success
    }

    func cancelCurrentRun() { worker?.cancel() }

    private func processDueQueries(now: Date, startedInForeground: Bool) async -> Bool {
        let dueIDs = queries.filter { $0.isEnabled && $0.nextRun <= now }.sorted { $0.nextRun < $1.nextRun }.map(\.id)
        var success = true
        for identifier in dueIDs {
            guard !Task.isCancelled else { return false }
            guard let index = queries.firstIndex(where: { $0.id == identifier && $0.isEnabled && $0.nextRun <= now }) else { continue }
            let query = queries[index]
            runningID = identifier
            var claimed = queries
            claimed[index].beginAttempt(at: now)
            guard persist(claimed) else {
                runningID = nil
                return false
            }
            // Clear this occurrence's fallback alert before starting work, even for a credit skip.
            await reminderUpdate?.value
            guard !Task.isCancelled else {
                runningID = nil
                return false
            }
            let result = await execute(query)
            runningID = nil
            guard let current = queries.firstIndex(where: { $0.id == identifier }) else { continue }
            var completed = queries
            completed[current].lastResult = Task.isCancelled ? .interrupted : result
            guard persist(completed) else { return false }
            if !Task.isCancelled, result.didRun || result.needsCredits { await notify(queries[current]) }
            if result == .failed || result == .interrupted { success = false }
            // Finish the started query, then leave the rest for a background processing task.
            if startedInForeground, !isActive { break }
        }
        return success && !Task.isCancelled
    }

    private func persist(_ updated: [ScheduledQuery]) -> Bool {
        guard let storageURL else {
            queries = updated
            return true
        }
        do {
            var directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try JSONEncoder().encode(updated).write(to: storageURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            queries = updated
            storageUnavailable = false
            reschedule()
            return true
        } catch {
            storageUnavailable = true
            return false
        }
    }

    private func reschedule() {
        guard storageURL != nil else { return }
        scheduleBackground(queries)
        reminderUpdate = updateReminders(queries)
        wakeTimer?.invalidate()
        wakeTimer = nil
        guard isActive, let next = queries.filter(\.isEnabled).map(\.nextRun).min() else { return }
        let timer = Timer(timeInterval: max(storageUnavailable ? 60 : 1, next.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isActive else { return }
                _ = await self.runDueQueries()
            }
        }
        wakeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
