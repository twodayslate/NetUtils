import Foundation
import UserNotifications

@MainActor
final class ScheduledQueryNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ScheduledQueryNotifications()
    static let enabledKey = "notifications.scheduledQueryCompleted"
    static let creditEnabledKey = "notifications.scheduledQueryNeedsCredits"
    static let creditPrefix = "scheduled-query-credits."
    static let reminderEnabledKey = "notifications.scheduledQueryOverdue"
    static let reminderDelayKey = "notifications.scheduledQueryReminderMinutes"
    static let reminderDelays = [5, 15, 30, 60]
    static let reminderPrefix = "scheduled-query-reminder."

    /// Keep system notification calls injectable without requiring notification permission in tests.
    struct NotificationClient {
        var authorization: @MainActor () async -> UNAuthorizationStatus
        var pending: @MainActor () async -> [UNNotificationRequest]
        var deliveredIDs: @MainActor () async -> [String]
        var add: @MainActor (UNNotificationRequest) async throws -> Void
        var removePending: @MainActor ([String]) -> Void
        var removeDelivered: @MainActor ([String]) -> Void

        static var live: Self {
            let center = UNUserNotificationCenter.current()
            return Self(authorization: { await center.notificationSettings().authorizationStatus },
                        pending: { await center.pendingNotificationRequests() },
                        deliveredIDs: { await center.deliveredNotifications().map(\.request.identifier) },
                        add: { try await center.add($0) },
                        removePending: { center.removePendingNotificationRequests(withIdentifiers: $0) },
                        removeDelivered: { center.removeDeliveredNotifications(withIdentifiers: $0) })
        }
    }

    private let defaults: UserDefaults
    private let client: NotificationClient
    private let now: @MainActor () -> Date
    private var reminderQueries: [ScheduledQuery] = []
    private var reminderRevision = 0
    private var reminderWorker: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, client: NotificationClient = .live,
         now: @escaping @MainActor () -> Date = { .now }) {
        self.defaults = defaults
        self.client = client
        self.now = now
        super.init()
    }

    static func reminderID(for query: ScheduledQuery) -> String {
        "\(reminderPrefix)\(query.id).\(query.nextRun.timeIntervalSince1970)"
    }

    private var reminderDelay: TimeInterval {
        let minutes = defaults.integer(forKey: Self.reminderDelayKey)
        return TimeInterval(Self.reminderDelays.contains(minutes) ? minutes : 5) * 60
    }

    /// Serialize reconciliation so an older, suspended update cannot restore a canceled reminder.
    @discardableResult
    func updateReminders(for queries: [ScheduledQuery]) -> Task<Void, Never> {
        reminderQueries = queries
        reminderRevision += 1
        if let reminderWorker { return reminderWorker }
        let task = Task {
            var revision: Int
            repeat {
                revision = reminderRevision
                await reconcileReminders(for: reminderQueries, revision: revision)
            } while revision != reminderRevision
            reminderWorker = nil
        }
        reminderWorker = task
        return task
    }

    private func reconcileReminders(for queries: [ScheduledQuery], revision: Int) async {
        let pending = await client.pending()
        let deliveredIDs = await client.deliveredIDs()
        guard revision == reminderRevision else { return }
        var enabled = defaults.bool(forKey: Self.reminderEnabledKey)
        if enabled {
            let authorization = await client.authorization()
            enabled = authorization == .authorized || authorization == .provisional
        }
        guard revision == reminderRevision else { return }

        let active = enabled ? queries.filter(\.isEnabled) : []
        let activeIDs = Set(active.map(Self.reminderID))
        let delivered = Set(deliveredIDs)
        let pendingIDs = Set(pending.map(\.identifier))
        let date = now()
        let delay = reminderDelay
        // Leave room for notifications belonging to other features. Queue the earliest occurrences first.
        let otherCount = pending.filter { !$0.identifier.hasPrefix(Self.reminderPrefix) }.count
        let planned = active.filter { query in
            let id = Self.reminderID(for: query)
            return !delivered.contains(id) && (query.nextRun.addingTimeInterval(delay) > date || pendingIDs.contains(id))
        }.sorted { $0.nextRun < $1.nextRun }.prefix(max(0, 64 - otherCount))
        let plannedIDs = Set(planned.map(Self.reminderID))
        client.removePending(pending.map(\.identifier).filter {
            $0.hasPrefix(Self.reminderPrefix) && !plannedIDs.contains($0)
        })
        client.removeDelivered(deliveredIDs.filter {
            $0.hasPrefix(Self.reminderPrefix) && !activeIDs.contains($0)
        })

        for query in planned {
            guard revision == reminderRevision else { return }
            let fireDate = query.nextRun.addingTimeInterval(delay)
            // Do not reissue a reminder whose deadline passed while the app was closed.
            guard fireDate > now() else { continue }
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Open NetUtils for a Scheduled Query")
            let host = query.url.host ?? query.url.absoluteString
            content.body = String(localized: "The query for \(host) is waiting. Open NetUtils to run overdue queries. Paid tools require enough credits.")
            content.sound = .default
            content.threadIdentifier = "scheduled-query-reminders"
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
            components.calendar = calendar
            components.timeZone = .gmt
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let request = UNNotificationRequest(identifier: Self.reminderID(for: query), content: content, trigger: trigger)
            if let existing = pending.first(where: { $0.identifier == request.identifier }),
               existing.trigger?.isEqual(trigger) == true, existing.content.isEqual(content) { continue }
            try? await client.add(request)
        }
    }

    func requestPermission() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func sendResult(for query: ScheduledQuery) async {
        guard !Task.isCancelled, let result = query.lastResult, let attempt = query.lastAttempt else { return }
        let content = UNMutableNotificationContent()
        let host = query.url.host ?? query.url.absoluteString
        let preferenceKey: String
        let prefix: String
        if result.needsCredits, defaults.bool(forKey: Self.creditEnabledKey) {
            preferenceKey = Self.creditEnabledKey
            prefix = Self.creditPrefix
            content.title = String(localized: "Scheduled Query Needs Credits")
            content.body = result == .insufficientCredits
                ? String(localized: "The scheduled query for \(host) was skipped because there are not enough credits. Open NetUtils to add credits and review the schedule.")
                : String(localized: "Some tools for \(host) could not run because there are not enough credits. Check Host History for saved results. Open NetUtils to add credits and review the schedule.")
        } else if result.didRun, defaults.bool(forKey: Self.enabledKey) {
            preferenceKey = Self.enabledKey
            prefix = "scheduled-query."
            content.title = String(localized: "Scheduled Query Finished")
            content.body = result == .completed
                ? String(localized: "The query for \(host) finished. View results in Host History.")
                : String(localized: "The query for \(host) finished with some tool errors. View results in Host History.")
        } else { return }
        let authorization = await client.authorization()
        guard authorization == .authorized || authorization == .provisional else { return }
        // Settings and cancellation may change while checking system permission.
        guard !Task.isCancelled, defaults.bool(forKey: preferenceKey) else { return }
        content.sound = .default
        let request = UNNotificationRequest(identifier: "\(prefix)\(query.id).\(attempt.timeIntervalSince1970)", content: content, trigger: nil)
        try? await client.add(request)
    }

    func presentationOptions(for request: UNNotificationRequest) -> UNNotificationPresentationOptions {
        if request.identifier.hasPrefix(Self.creditPrefix) {
            return defaults.bool(forKey: Self.creditEnabledKey) ? [.banner, .list, .sound] : []
        }
        if request.identifier.hasPrefix(Self.reminderPrefix) {
            guard defaults.bool(forKey: Self.reminderEnabledKey),
                  reminderQueries.contains(where: { $0.isEnabled && Self.reminderID(for: $0) == request.identifier }) else { return [] }
            return [.banner, .list, .sound]
        }
        return defaults.bool(forKey: Self.enabledKey) ? [.banner, .list, .sound] : []
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        await MainActor.run {
            self.presentationOptions(for: notification.request)
        }
    }
}
