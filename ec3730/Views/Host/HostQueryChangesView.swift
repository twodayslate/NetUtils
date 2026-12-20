import CoreData
import SwiftUI

struct HostQueryChangesView: View {
    @ObservedObject var group: HostDataGroup
    @FetchRequest private var earlierQueries: FetchedResults<HostDataGroup>
    @State private var selectedID: NSManagedObjectID?
    private let dateFormat = Date.FormatStyle(date: .numeric, time: .standard)

    init(group: HostDataGroup) {
        self.group = group
        _earlierQueries = FetchRequest(fetchRequest: HostDataGroup.earlierQueriesRequest(for: group))
    }

    private var earlierQuery: HostDataGroup? {
        earlierQueries.first { $0.objectID == selectedID } ?? earlierQueries.first
    }

    var body: some View {
        Group {
            if let earlierQuery {
                List {
                    Section {
                        Text(group.url.absoluteString)
                            .font(.subheadline)
                            .textSelection(.enabled)
                        LabeledContent("Later lookup") {
                            Text(group.date, format: dateFormat)
                        }
                        Picker("Earlier lookup", selection: Binding(
                            get: { earlierQuery.objectID },
                            set: { selectedID = $0 }
                        )) {
                            ForEach(earlierQueries) { entry in
                                Text(entry.date, format: dateFormat).tag(entry.objectID)
                            }
                        }
                        .pickerStyle(.navigationLink)
                        .accessibilityIdentifier("earlierLookupPicker")
                    } footer: {
                        Text("""
                        Comparing saved results for this exact URL. \
                        A missing service result may have been skipped or failed.
                        """)
                    }

                    HostQueryChangesContent(earlier: earlierQuery, later: group)
                }
            } else {
                ContentUnavailableView {
                    Label("No Earlier Lookup", systemImage: "clock")
                } description: {
                    Text("""
                    This lookup has no earlier saved result for the exact same URL. \
                    Open a newer lookup from History or run another lookup to compare changes.
                    """)
                }
            }
        }
        .navigationTitle("Query Changes")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct HostQueryChangesContent: View {
    @ObservedObject var earlier: HostDataGroup
    @ObservedObject var later: HostDataGroup
    @State private var showUnchanged = false

    var body: some View {
        let comparison = HostQueryComparison(
            earlier: earlier.savedQueryResults, later: later.savedQueryResults
        )

        Section {
            LabeledContent {
                Text("\(comparison.changedServiceCount) of \(comparison.services.count)")
            } label: {
                Text("Changed services")
            }
            Toggle("Show unchanged services", isOn: $showUnchanged)
        }

        if comparison.services.isEmpty {
            Section {
                Label("No Saved Results", systemImage: "tray")
                Text("Neither lookup has service results to compare.")
                    .foregroundStyle(.secondary)
            }
        } else if comparison.changedServiceCount == 0 {
            Section {
                Label("No Changes", systemImage: "checkmark.circle")
                Text("The saved service results are identical.")
                    .foregroundStyle(.secondary)
            }
        }

        ForEach(comparison.services.filter { showUnchanged || $0.hasChanges }) { service in
            HostServiceChangesSection(service: service)
        }
    }
}

private struct HostServiceChangesSection: View {
    let service: HostQueryComparison.ServiceChange

    var body: some View {
        Section {
            switch service.availability {
            case .earlierOnly:
                Label("Only in earlier lookup", systemImage: "minus.circle")
                    .foregroundStyle(.secondary)
            case .laterOnly:
                Label("Only in later lookup", systemImage: "plus.circle")
                    .foregroundStyle(.secondary)
            case .both:
                if !service.hasChanges {
                    Label("Unchanged", systemImage: "equal.circle")
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(service.fields) { field in
                HostFieldChangeRow(change: field)
            }
        } header: {
            Text(service.service)
                .textCase(nil)
        }
    }
}

private struct HostFieldChangeRow: View {
    let change: HostQueryComparison.FieldChange

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if change.path.isEmpty {
                Text("Result").font(.headline)
            } else {
                Text(change.field)
                    .font(.headline.monospaced())
                    .textSelection(.enabled)
            }
            HostChangeValue(value: change.earlier, isEarlier: true)
            HostChangeValue(value: change.later, isEarlier: false)
        }
        .padding(.vertical, 4)
    }
}

private struct HostChangeValue: View {
    let value: String?
    let isEarlier: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                if isEarlier {
                    Text("Earlier")
                } else {
                    Text("Later")
                }
            } icon: {
                Image(systemName: isEarlier ? "minus.circle" : "plus.circle")
            }
            .font(.caption.bold())
            .foregroundStyle(isEarlier ? Color.orange : Color.green)
            if let value {
                Text(value)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Not recorded").foregroundStyle(.secondary)
            }
        }
    }
}
