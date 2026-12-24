import BackgroundTasks
import Foundation

@MainActor
enum LocalQueryScheduler {
    static let identifier = "com.twodayslate.netutils.scheduledQueries"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            Task { @MainActor in
                let store = ScheduledQueryStore.shared
                let completion = BackgroundQueryCompletion(task: task)
                let work = Task { await store.runDueQueries() }
                task.expirationHandler = {
                    work.cancel()
                    Task { @MainActor in
                        store.cancelCurrentRun()
                        completion.finish(success: false)
                    }
                }
                let success = await work.value
                submit(store.queries)
                completion.finish(success: success && !work.isCancelled)
            }
        }
    }

    static func submit(_ queries: [ScheduledQuery]) {
        guard let next = queries.filter(\.isEnabled).map(\.nextRun).min() else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            ScheduledQueryStore.shared.backgroundSchedulingUnavailable = false
            return
        }
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.earliestBeginDate = max(next, Date(timeIntervalSinceNow: 60))
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        do {
            try BGTaskScheduler.shared.submit(request)
            ScheduledQueryStore.shared.backgroundSchedulingUnavailable = false
        } catch {
            ScheduledQueryStore.shared.backgroundSchedulingUnavailable = true
        }
    }
}

@MainActor
private final class BackgroundQueryCompletion {
    private let task: BGTask
    private var finished = false

    init(task: BGTask) { self.task = task }

    func finish(success: Bool) {
        guard !finished else { return }
        finished = true
        task.setTaskCompleted(success: success)
    }
}
