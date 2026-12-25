import CoreData
import SwiftUI

struct HostQueryChangesView: View {
    @ObservedObject var group: HostDataGroup
    @FetchRequest private var queries: FetchedResults<HostDataGroup>
    @State private var earlierID: NSManagedObjectID?
    @State private var laterID: NSManagedObjectID?
    @AppStorage("hostQueryDiffLayout") private var layout: HostQueryDiffLayout = .inline
    private let dateFormat = Date.FormatStyle(date: .numeric, time: .standard)

    init(group: HostDataGroup, earlierID: NSManagedObjectID? = nil) {
        self.group = group
        _earlierID = State(initialValue: earlierID)
        _laterID = State(initialValue: group.objectID)
        _queries = FetchRequest(fetchRequest: HostDataGroup.queriesRequest(for: group))
    }

    var body: some View {
        let snapshots = HostQueryThread.ordered(Array(queries))
        let pair = HostQueryThread.comparisonPair(in: snapshots, laterID: laterID, earlierID: earlierID)

        Group {
            if !group.isAvailable {
                ContentUnavailableView("Lookup Deleted", systemImage: "clock")
            } else if let pair, let laterIndex = snapshots.firstIndex(of: pair.later) {
                List {
                    Section {
                        Text(group.url.absoluteString)
                            .font(.subheadline)
                            .textSelection(.enabled)
                        Picker("Later lookup", selection: Binding(
                            get: { pair.later.objectID },
                            set: {
                                earlierID = pair.earlier.objectID
                                laterID = $0
                            }
                        )) {
                            ForEach(snapshots.dropLast()) { entry in
                                Text(entry.date, format: dateFormat).tag(entry.objectID)
                            }
                        }
                        .pickerStyle(.navigationLink)
                        .accessibilityIdentifier("laterLookupPicker")
                        Picker("Earlier lookup", selection: Binding(
                            get: { pair.earlier.objectID },
                            set: { earlierID = $0 }
                        )) {
                            ForEach(snapshots.dropFirst(laterIndex + 1)) { entry in
                                Text(entry.date, format: dateFormat).tag(entry.objectID)
                            }
                        }
                        .pickerStyle(.navigationLink)
                        .accessibilityIdentifier("earlierLookupPicker")
                    } footer: {
                        Text("""
                        Choose two saved lookups for this exact URL. \
                        The earlier lookup must precede the later lookup. \
                        A missing service result may have been skipped or failed.
                        """)
                    }

                    HostQueryChangesContent(earlier: pair.earlier, later: pair.later, layout: layout)
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    HostQueryDiffLayoutPicker(selection: $layout)
                }
            } else {
                ContentUnavailableView {
                    Label("No Other Lookup", systemImage: "clock")
                } description: {
                    Text("""
                    This URL needs at least two saved lookups to compare changes. \
                    Run another lookup to save a second result.
                    """)
                }
            }
        }
        .navigationTitle("Query Changes")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private enum HostQueryDiffLayout: String {
    case inline, sideBySide
}

private struct HostQueryDiffLayoutPicker: View {
    @Binding var selection: HostQueryDiffLayout

    var body: some View {
        Picker("Diff layout", selection: $selection) {
            Text("Inline").tag(HostQueryDiffLayout.inline)
            Text("Side by Side").tag(HostQueryDiffLayout.sideBySide)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("diffLayoutPicker")
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

private struct HostQueryChangesContent: View {
    @ObservedObject var earlier: HostDataGroup
    @ObservedObject var later: HostDataGroup
    let layout: HostQueryDiffLayout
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
            HostServiceChangesSection(service: service, layout: layout)
        }
    }
}

private struct HostServiceChangesSection: View {
    let service: HostQueryComparison.ServiceChange
    let layout: HostQueryDiffLayout

    var body: some View {
        let sectionModel = HostSectionModel.availableModels().first { $0.service.name == service.service }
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
                HostFieldChangeRow(change: field, layout: layout)
            }
        } header: {
            HostServiceTitle(serviceName: sectionModel?.title ?? service.service,
                             sourceName: sectionModel?.sourceLabel)
                .textCase(nil)
        }
    }
}

private struct HostFieldChangeRow: View {
    let change: HostQueryComparison.FieldChange
    let layout: HostQueryDiffLayout

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if change.path.isEmpty {
                Text("Result").font(.headline)
            } else {
                Text(change.field)
                    .font(.subheadline.monospaced().weight(.semibold))
                    .textSelection(.enabled)
            }
            HostFieldChangeValues(change: change, layout: layout)
        }
        .padding(.vertical, 4)
    }
}

private struct HostFieldChangeValues: View {
    let change: HostQueryComparison.FieldChange
    let layout: HostQueryDiffLayout

    var body: some View {
        if layout == .inline {
            VStack(alignment: .leading, spacing: 1) {
                HostChangeValue(value: change.earlier, isEarlier: true)
                HostChangeValue(value: change.later, isEarlier: false)
            }
            .clipShape(.rect(cornerRadius: 12))
        } else {
            HStack(alignment: .top, spacing: 1) {
                HostChangeValue(value: change.earlier, isEarlier: true)
                HostChangeValue(value: change.later, isEarlier: false)
            }
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(.rect(cornerRadius: 12))
        }
    }
}

private struct HostChangeValue: View {
    let value: String?
    let isEarlier: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                if isEarlier {
                    Text("Earlier")
                } else {
                    Text("Later")
                }
            } icon: {
                Image(systemName: isEarlier ? "minus" : "plus")
                    .foregroundStyle(isEarlier ? Color.orange : Color.green)
            }
            .font(.caption.bold())
            if let value {
                Text(value)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Not recorded").foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background((isEarlier ? Color.orange : Color.green).opacity(0.1))
        .accessibilityElement(children: .combine)
    }
}
