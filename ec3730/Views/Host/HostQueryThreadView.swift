import CoreData
import SwiftUI

struct HostQueryThreadView: View {
    let address: URL
    @FetchRequest private var lookups: FetchedResults<HostDataGroup>
    @State private var selectedID: NSManagedObjectID?
    @State private var showTimeline = false

    init(url address: URL) {
        self.address = address
        _lookups = FetchRequest(fetchRequest: HostDataGroup.queriesRequest(for: address))
    }

    var body: some View {
        let snapshots = HostQueryThread.ordered(Array(lookups))
        let selectedIndex = snapshots.firstIndex { $0.objectID == selectedID }
            ?? (snapshots.isEmpty ? nil : 0)

        Group {
            if let selectedIndex {
                let selected = snapshots[selectedIndex]
                let latest = snapshots[0]
                VStack(spacing: 0) {
                    HostSnapshotNavigator(
                        date: selected.date, position: snapshots.count - selectedIndex,
                        count: snapshots.count, isLatest: selectedIndex == 0,
                        older: selectedIndex + 1 < snapshots.count
                            ? { selectedID = snapshots[selectedIndex + 1].objectID } : nil,
                        newer: selectedIndex > 0
                            ? { selectedID = snapshots[selectedIndex - 1].objectID } : nil,
                        timeline: { showTimeline = true }
                    )
                    HostResult(selected)
                        .id(selected.objectID)
                }
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if selectedIndex > 0 {
                            Button("Latest") { selectedID = nil }
                                .accessibilityIdentifier("latestLookup")
                        }
                        NavigationLink {
                            HostQueryChangesView(
                                group: latest,
                                earlierID: selected.date < latest.date ? selected.objectID : nil
                            )
                        } label: {
                            Text("Compare")
                        }
                        .disabled(!snapshots.contains { $0.date < latest.date })
                        .accessibilityIdentifier("queryChanges")
                        .accessibilityHint(selectedIndex > 0
                            ? Text("Compare this saved lookup with the latest result")
                            : Text("Compare with the previous saved lookup"))
                    }
                }
                .sheet(isPresented: $showTimeline) {
                    HostQueryTimelineView(url: address, selectedID: $selectedID, currentID: selected.objectID)
                        .presentationDetents([.medium, .large])
                }
            } else {
                ContentUnavailableView("No Saved Lookups", systemImage: "clock")
            }
        }
        .navigationTitle(address.host ?? address.absoluteString)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct HostSnapshotNavigator: View {
    let date: Date
    let position: Int
    let count: Int
    let isLatest: Bool
    let older: (() -> Void)?
    let newer: (() -> Void)?
    let timeline: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                if isLatest {
                    Label("Latest lookup", systemImage: "clock")
                } else {
                    Label("Saved lookup", systemImage: "clock.arrow.circlepath")
                }
                Spacer()
                Text("\(position) of \(count)")
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button {
                    older?()
                } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .disabled(older == nil)
                .accessibilityLabel("Older lookup")
                .accessibilityIdentifier("olderLookup")

                Button(action: timeline) {
                    VStack(spacing: 4) {
                        Text(date, format: .dateTime.month(.abbreviated).day().year())
                            .font(.headline)
                        HStack(spacing: 4) {
                            Text(date, format: .dateTime.hour().minute().second())
                            Image(systemName: "chevron.down").imageScale(.small)
                        }
                        .font(.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose saved lookup")
                .accessibilityValue(Text(
                    date, format: .dateTime.month().day().year().hour().minute().second()
                ))
                .accessibilityIdentifier("lookupTimeline")

                Button {
                    newer?()
                } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled(newer == nil)
                .accessibilityLabel("Newer lookup")
                .accessibilityIdentifier("newerLookup")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

private struct HostQueryTimelineView: View {
    @Environment(\.dismiss) private var dismiss
    let address: URL
    @Binding var selectedID: NSManagedObjectID?
    let currentID: NSManagedObjectID
    @FetchRequest private var lookups: FetchedResults<HostDataGroup>
    @State private var pendingDeletion: [HostDataGroup] = []
    @State private var mode: EditMode = .inactive

    init(url address: URL, selectedID: Binding<NSManagedObjectID?>, currentID: NSManagedObjectID) {
        self.address = address
        _selectedID = selectedID
        self.currentID = currentID
        _lookups = FetchRequest(fetchRequest: HostDataGroup.queriesRequest(for: address))
    }

    var body: some View {
        let snapshots = HostQueryThread.ordered(Array(lookups))

        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        ForEach(snapshots) { lookup in
                            Button {
                                selectedID = lookup.objectID
                                dismiss()
                            } label: {
                                HostQueryTimelineRow(
                                    lookup: lookup, isSelected: lookup.objectID == currentID,
                                    isLatest: lookup.objectID == snapshots.first?.objectID
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("timelineLookup-\(lookup.objectID.uriRepresentation())")
                            .accessibilityAddTraits(lookup.objectID == currentID ? .isSelected : [])
                            .listRowSeparator(.hidden)
                            .id(lookup.objectID)
                        }
                        .onDelete { offsets in
                            pendingDeletion = offsets.map { snapshots[$0] }
                        }
                    } header: {
                        Text(address.absoluteString).textCase(nil)
                    }
                }
                .listStyle(.plain)
                .onAppear { proxy.scrollTo(currentID, anchor: .center) }
            }
            .navigationTitle("Lookup Timeline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .modifier(HostLookupDeletion(pending: $pendingDeletion))
        }
        .environment(\.editMode, $mode)
        .onChange(of: lookups.isEmpty) { _, isEmpty in
            if isEmpty { dismiss() }
        }
    }
}

private struct HostQueryTimelineRow: View {
    @ObservedObject var lookup: HostDataGroup
    let isSelected: Bool
    let isLatest: Bool

    var body: some View {
        if lookup.isAvailable {
            HStack(spacing: 16) {
                ZStack {
                    Rectangle().fill(.quaternary).frame(width: 2)
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle.fill")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .background(.background, in: .circle)
                }
                .frame(width: 24)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(lookup.date, format: .dateTime.month(.abbreviated).day().year())
                            .font(.headline)
                        if isLatest {
                            Text("Latest").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text(lookup.date, format: .dateTime.hour().minute().second())
                        .font(.subheadline)
                    Group {
                        if lookup.results.count == 1 {
                            Text("1 result")
                        } else {
                            Text("\(lookup.results.count) results")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }
}
