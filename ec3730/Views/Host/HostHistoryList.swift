import AddressURL
import CoreData
import SwiftUI

struct HostHistoryList: View {
    enum Tab: Hashable {
        case history
        case schedules
    }

    @State private var selection: Tab

    init(initialSelection: Tab = .history) {
        _selection = State(initialValue: initialSelection)
    }

    var body: some View {
        selectedList
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("History and schedules", selection: $selection) {
                        Text("History").tag(Tab.history)
                        Text("Schedules").tag(Tab.schedules)
                    }
                    .pickerStyle(.segmented)
                    .frame(idealWidth: 200, maxWidth: 240)
                    .accessibilityIdentifier("host-history-sections")
                }
            }
    }

    @ViewBuilder private var selectedList: some View {
        switch selection {
        case .history:
            HostHistoryEntriesView()
        case .schedules:
            ScheduledQueriesView()
        }
    }
}

private struct HostHistoryEntriesView: View {
    @State private var mode: EditMode = .inactive
    @State private var pendingDeletion: [HostDataGroup] = []
    @FetchRequest(fetchRequest: HostDataGroup.fetchAllRequest())
    private var entries: FetchedResults<HostDataGroup>

    var body: some View {
        let threads = HostQueryThread.grouped(Array(entries))

        List {
            ForEach(threads) { thread in
                NavigationLink(value: thread.address) {
                    HostHistoryThreadRow(latest: thread.latest, count: thread.lookups.count)
                }
                .accessibilityIdentifier("queryThread-\(thread.id)")
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            }
            .onDelete { offsets in
                pendingDeletion = offsets.flatMap { threads[$0].lookups }
            }
        }
        .listStyle(.plain)
        .overlay {
            if threads.isEmpty {
                ContentUnavailableView("No Saved Lookups", systemImage: "clock")
            }
        }
        .toolbar {
            EditButton().disabled(threads.isEmpty)
        }
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                if mode == .active, !entries.isEmpty {
                    Button("Delete All", role: .destructive) {
                        pendingDeletion = Array(entries)
                    }
                }
            }
        }
        .environment(\.editMode, $mode)
        .modifier(HostLookupDeletion(pending: $pendingDeletion))
        .navigationDestination(for: URL.self) { address in
            HostQueryThreadView(url: address)
        }
    }
}

private struct HostHistoryThreadRow: View {
    @ObservedObject var latest: HostDataGroup
    let count: Int
    private let dateFormat = Date.FormatStyle(date: .abbreviated, time: .shortened)

    var body: some View {
        if latest.isAvailable {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    if latest.url.isEmail {
                        Text(latest.url.emailAddress ?? latest.url.absoluteString).font(.headline)
                    } else {
                        Text(latest.url.host ?? latest.url.absoluteString).font(.headline)
                    }
                    Spacer()
                    Label("\(count)", systemImage: "square.stack")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(
                            count == 1 ? Text("1 saved lookup") : Text("\(count) saved lookups")
                        )
                }
                Text(latest.url.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text("Latest: \(latest.date, format: dateFormat)")
                    .font(.subheadline)
                HostSavedResultSummary(group: latest)
            }
            .padding(.vertical, 6)
        }
    }
}

struct HostSavedResultSummary: View {
    @ObservedObject var group: HostDataGroup
    @State private var legacy: (id: NSManagedObjectID, counts: HostDataGroup.ResultCounts)?

    var body: some View {
        if let counts = group.resultCounts {
            summary(counts)
        } else if let legacy, legacy.id == group.objectID {
            summary(legacy.counts)
        } else {
            Text(verbatim: "—")
                .font(.caption)
                .foregroundStyle(.secondary)
                .task(id: group.objectID) {
                    let identifier = group.objectID
                    guard let counts = try? await group.legacyResultCounts(),
                          !Task.isCancelled else { return }
                    legacy = (identifier, counts)
                }
        }
    }

    private func summary(_ counts: HostDataGroup.ResultCounts) -> some View {
        let (successes, failed) = counts
        return HStack {
            if successes > 0 || failed == 0 {
                if successes == 1 {
                    Text("1 result")
                } else {
                    Text("\(successes) results")
                }
            }
            if failed > 0 {
                Label {
                    if successes == 0 {
                        Text("Lookup failed")
                    } else {
                        Text("\(failed) failed")
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Both thread deletion and individual snapshot deletion show the affected lookup count.
struct HostLookupDeletion: ViewModifier {
    @Environment(\.managedObjectContext) private var viewContext
    @Binding var pending: [HostDataGroup]
    @State private var deletionError: String?

    func body(content: Content) -> some View {
        content
            .alert("Delete Saved Lookups?", isPresented: Binding(
                get: { !pending.isEmpty },
                set: { if !$0 { pending = [] } }
            ), presenting: pending) { lookups in
                Button(role: .destructive) {
                    do {
                        try HostDataGroup.deleteSavedLookups(lookups, in: viewContext)
                    } catch {
                        deletionError = error.localizedDescription
                    }
                    pending = []
                } label: {
                    if lookups.count == 1 {
                        Text("Delete Saved Lookup")
                    } else {
                        Text("Delete \(lookups.count) Saved Lookups")
                    }
                }
                Button("Cancel", role: .cancel) { pending = [] }
            } message: { _ in
                Text("""
                This permanently deletes these saved lookups and their results. \
                You cannot undo this action.
                """)
            }
            .alert("Couldn’t Delete Lookups", isPresented: Binding(
                get: { deletionError != nil }, set: { if !$0 { deletionError = nil } }
            )) {
                Button("OK", role: .cancel) { deletionError = nil }
            } message: {
                Text(deletionError ?? "")
            }
    }
}
