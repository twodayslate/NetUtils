import SwiftUI

struct ScheduledQueriesView: View {
    @State private var store = ScheduledQueryStore.shared
    @State private var mode: EditMode = .inactive

    var body: some View {
        List {
            Section {
                if store.queries.isEmpty {
                    ContentUnavailableView("No Scheduled Queries", systemImage: "clock.badge.checkmark", description: Text("Use Schedule Query beside Send on Host to schedule a query with its current tools and options."))
                }
                ForEach(store.queries.sorted { $0.nextRun < $1.nextRun }) { query in
                    NavigationLink {
                        ScheduledQueryEditorView(query: query, isNew: false)
                    } label: {
                        ScheduledQueryRow(query: query, isRunning: store.runningID == query.id)
                    }
                    .accessibilityIdentifier("scheduled-query-\(query.id)")
                }
                .onDelete { offsets in
                    let sorted = store.queries.sorted { $0.nextRun < $1.nextRun }
                    for offset in offsets { store.delete(sorted[offset].id) }
                }
            } footer: {
                LocalSchedulingExplanation()
            }
            if store.backgroundSchedulingUnavailable {
                Section {
                    Text("Background scheduling is unavailable. Due queries will run when you open NetUtils.")
                        .foregroundStyle(.secondary)
                }
            }
            if store.storageUnavailable {
                Section {
                    Text("Schedules could not be read or saved on this device. A query cannot start until its scheduled attempt is saved.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                NavigationLink("Notifications") { ScheduledQueryNotificationSettingsView() }
            }
        }
        .toolbar {
            EditButton().disabled(store.queries.isEmpty)
        }
        .environment(\.editMode, $mode)
    }
}

private struct ScheduledQueryRow: View {
    let query: ScheduledQuery
    let isRunning: Bool

    var body: some View {
        let hasValidURL = query.hasValidURL
        VStack(alignment: .leading, spacing: 5) {
            Text(query.url.absoluteString).lineLimit(2)
            HStack {
                Text(query.frequency.title)
                Text("·")
                if isRunning {
                    Text("Running")
                } else if query.isEnabled {
                    Text(query.nextRun, format: .dateTime.month().day().hour().minute())
                } else if hasValidURL, query.frequency == .once, query.lastAttempt != nil {
                    Text("Finished")
                } else {
                    Text("Paused")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if !hasValidURL {
                Label("Invalid URL", systemImage: "exclamationmark.triangle")
                    .font(.caption)
            } else if query.needsPricingReview {
                Label("Review changes to free lookups", systemImage: "exclamationmark.triangle")
                    .font(.caption)
            }
            if hasValidURL, let result = query.lastResult {
                Text(result.title).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct ScheduledQueryEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ScheduledQueryDraft
    @State private var store = ScheduledQueryStore.shared
    @State private var showStorageError = false
    let isNew: Bool

    init(query: ScheduledQuery, isNew: Bool = true) {
        _draft = State(initialValue: ScheduledQueryDraft(query: query))
        self.isNew = isNew
    }

    private var query: ScheduledQuery {
        draft.resolvingChanges(from: store.queries.first { $0.id == draft.query.id })
    }

    private var selectedTools: [HostTool] {
        query.toolIDs().compactMap(HostTool.init(rawValue:))
    }

    var body: some View {
        let hasValidURL = query.hasValidURL
        Form {
            Section("Query") {
                Text(query.url.absoluteString).textSelection(.enabled)
                Text("\(selectedTools.count) tools saved")
                    .foregroundStyle(.secondary)
                if !hasValidURL {
                    Label("Invalid URL. Create a new schedule from Host with a valid domain or URL.",
                          systemImage: "exclamationmark.triangle")
                } else if query.needsPricingReview {
                    Text("This address is no longer a free example. Hosted tools may use credits on each run. Review the saved tools before enabling this schedule again.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Enabled", isOn: Binding(get: { query.isEnabled }, set: { draft.setEnabled($0) }))
                    .accessibilityIdentifier("scheduled-query-enabled")
                DatePicker("Next Run", selection: Binding(get: { query.nextRun }, set: { draft.setNextRun($0) }), in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                    .accessibilityIdentifier("scheduled-query-date")
                Picker("Repeat", selection: $draft.query.frequency) {
                    ForEach(ScheduledQuery.Frequency.allCases) { frequency in
                        Text(frequency.title).tag(frequency)
                    }
                }
                .accessibilityIdentifier("scheduled-query-frequency")
            } header: {
                Text("Schedule")
            } footer: {
                LocalSchedulingExplanation()
            }
            .disabled(!hasValidURL)
            Section {
                Toggle("Automatically Add New Tools", isOn: $draft.query.includeNewTools)
                    .accessibilityIdentifier("scheduled-query-new-tools")
            } footer: {
                Text("Includes tools released after this schedule was created, using their built-in settings. New paid tools may increase the credit cost. Existing tool selections and options stay saved even if your defaults change.")
            }
            .disabled(!hasValidURL)
            Section {
                ForEach(selectedTools) { tool in
                    ScheduledToolSnapshotView(tool: tool, configuration: query.configuration(for: tool))
                }
            } header: {
                Text("Saved Query Settings")
            } footer: {
                Text("To change saved tools or options, create a new schedule from Host with the settings you want.")
            }
            if let attempt = query.lastAttempt, let result = query.lastResult {
                Section("Last Attempt") {
                    Text(attempt, format: .dateTime)
                    Text(result.title)
                }
            }
            Section {
                NavigationLink("Notifications") { ScheduledQueryNotificationSettingsView() }
                if !isNew {
                    Button("Delete Schedule", role: .destructive) {
                        if store.delete(query.id) { dismiss() } else { showStorageError = true }
                    }
                    .accessibilityIdentifier("delete-scheduled-query")
                }
            }
        }
        .navigationTitle(isNew ? "Schedule Query" : "Scheduled Query")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if store.save(query) { dismiss() } else { showStorageError = true }
                }
                .disabled(!hasValidURL || selectedTools.isEmpty || store.runningID == query.id
                    || (query.isEnabled && query.nextRun <= .now))
                .accessibilityIdentifier("save-scheduled-query")
            }
        }
        .alert("Could Not Save Schedule", isPresented: $showStorageError) {} message: {
            Text("Check available device storage and try again. Your changes have not been saved.")
        }
    }
}

private struct ScheduledToolSnapshotView: View {
    let tool: HostTool
    let configuration: HostToolConfiguration

    var body: some View {
        DisclosureGroup(tool.serviceName) {
            ForEach(tool.options.filter { $0.id != "enabled" }) { option in
                LabeledContent {
                    let value = configuration.values[option.id] ?? option.defaultValue
                    if option.kind == .toggle {
                        Text(value == "1" ? "On" : "Off")
                    } else if let choice = option.choices.first(where: { $0.id == value }) {
                        Text(choice.title)
                    } else {
                        Text(value)
                    }
                } label: {
                    Text(option.title)
                }
            }
            if tool.options.count == 1 { Text("Included in this query").foregroundStyle(.secondary) }
        }
    }
}

private struct LocalSchedulingExplanation: View {
    var body: some View {
        Text("Schedules run on this device. iOS chooses background run times, so runs may be delayed. Overdue queries run when you open NetUtils; missed repeats run only once. Background App Refresh must be enabled, and force-quitting prevents background runs. Free queries do not require credits. Queries with paid tools are skipped if credits are insufficient or unavailable. Results appear in Host History.")
    }
}
