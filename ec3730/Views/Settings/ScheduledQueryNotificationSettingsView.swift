import SwiftUI
import UserNotifications

struct ScheduledQueryNotificationSettingsView: View {
    @AppStorage(ScheduledQueryNotifications.enabledKey) private var notificationsEnabled = false
    @AppStorage(ScheduledQueryNotifications.creditEnabledKey) private var creditNotificationsEnabled = false
    @AppStorage(ScheduledQueryNotifications.reminderEnabledKey) private var remindersEnabled = false
    @AppStorage(ScheduledQueryNotifications.reminderDelayKey) private var reminderMinutes = 5
    @Environment(\.scenePhase) private var scenePhase
    @State private var authorization: UNAuthorizationStatus = .notDetermined
    @State private var requestingPermission = false
    @State private var permissionError = false

    var body: some View {
        Form {
            Section {
                Toggle("Scheduled Query Completed", isOn: $notificationsEnabled)
                    .disabled(requestingPermission)
                    .accessibilityIdentifier("scheduled-query-notifications")
            } footer: {
                Text("Receive a notification after a scheduled query finishes and its results are saved. This does not include queries skipped for credits.")
            }
            Section {
                Toggle("Scheduled Query Needs Credits", isOn: $creditNotificationsEnabled)
                    .disabled(requestingPermission)
                    .accessibilityIdentifier("scheduled-query-credit-notifications")
            } footer: {
                Text("Receive a notification if a scheduled query is skipped because your balance is empty or too low, or if tools cannot run because credits run low during the query. Open NetUtils to add credits and review the schedule.")
            }
            Section {
                Toggle("Scheduled Query Overdue", isOn: $remindersEnabled)
                    .disabled(requestingPermission)
                    .accessibilityIdentifier("scheduled-query-overdue-notifications")
                if remindersEnabled {
                    Picker("Reminder Delay", selection: $reminderMinutes) {
                        ForEach(ScheduledQueryNotifications.reminderDelays, id: \.self) { minutes in
                            Text("\(minutes) minutes").tag(minutes)
                        }
                    }
                    .accessibilityIdentifier("scheduled-query-reminder-delay")
                }
            } footer: {
                Text("Remind me to open NetUtils if a schedule has not started after this delay. The default is 5 minutes. Starting a scheduled attempt cancels its reminder, including attempts skipped for credits. Each schedule has one reminder pending at a time.")
            }
            if authorization == .denied {
                Section {
                    Text("Notifications are turned off in iOS Settings.")
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        Link("Open Notification Settings", destination: url)
                    }
                }
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshAuthorization() }
        .onChange(of: notificationsEnabled) { _, enabled in
            if enabled { requestPermission(for: $notificationsEnabled) }
        }
        .onChange(of: creditNotificationsEnabled) { _, enabled in
            if enabled { requestPermission(for: $creditNotificationsEnabled) }
        }
        .onChange(of: remindersEnabled) { _, enabled in
            if enabled { requestPermission(for: $remindersEnabled) } else { refreshReminders() }
        }
        .onChange(of: reminderMinutes) { _, _ in refreshReminders() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshAuthorization() } }
        }
        .alert("Could Not Enable Notifications", isPresented: $permissionError) {} message: {
            Text("Try again or check notification permissions in iOS Settings.")
        }
    }

    private func refreshAuthorization() async {
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        await ScheduledQueryNotifications.shared.updateReminders(for: ScheduledQueryStore.shared.queries).value
    }

    private func refreshReminders() {
        ScheduledQueryNotifications.shared.updateReminders(for: ScheduledQueryStore.shared.queries)
    }

    private func requestPermission(for preference: Binding<Bool>) {
        requestingPermission = true
        Task {
            defer { requestingPermission = false }
            do {
                preference.wrappedValue = try await ScheduledQueryNotifications.shared.requestPermission()
            } catch {
                preference.wrappedValue = false
                permissionError = true
            }
            await refreshAuthorization()
        }
    }
}
