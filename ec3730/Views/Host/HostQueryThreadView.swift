import CoreData
import SwiftUI

struct HostQueryThreadView: View {
    let address: URL
    @FetchRequest private var lookups: FetchedResults<HostDataGroup>

    init(url address: URL) {
        self.address = address
        _lookups = FetchRequest(fetchRequest: HostDataGroup.queriesRequest(for: address))
    }

    var body: some View {
        let snapshots = HostQueryThread.ordered(Array(lookups))

        Group {
            if let latest = snapshots.first {
                HostResult(latest)
                    .id(latest.objectID)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            NavigationLink {
                                HostQueryChangesView(group: latest)
                            } label: {
                                Text("Compare")
                            }
                            .disabled(snapshots.count < 2)
                            .accessibilityIdentifier("queryChanges")
                            .accessibilityHint("Compare with the previous saved lookup")
                        }
                    }
            } else {
                ContentUnavailableView("No Saved Lookups", systemImage: "clock")
            }
        }
        .navigationTitle(address.host ?? address.absoluteString)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct HostQueryTimeTravelView: View {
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
                HostQueryTimeMachine(
                    snapshots: snapshots, selectedIndex: selectedIndex,
                    select: { selectedID = snapshots[$0].objectID },
                    timeline: { showTimeline = true }
                )
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if selectedIndex > 0 {
                            Button("Latest") { selectedID = nil }
                                .accessibilityIdentifier("latestLookup")
                        }
                        NavigationLink {
                            HostQueryChangesView(group: selected)
                        } label: {
                            Text("Compare")
                        }
                        .disabled(snapshots.count < 2)
                        .accessibilityIdentifier("queryChanges")
                        .accessibilityHint("Choose two saved lookups to compare changes")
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
        .navigationTitle("Time Machine")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A saved snapshot uses the full viewport, with its date and results in one scroller.
struct HostQuerySnapshotView: View {
    @ObservedObject var group: HostDataGroup
    @FetchRequest private var lookups: FetchedResults<HostDataGroup>

    init(group: HostDataGroup) {
        self.group = group
        _lookups = FetchRequest(fetchRequest: HostDataGroup.queriesRequest(for: group))
    }

    var body: some View {
        Group {
            if group.isAvailable {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.date, format: .dateTime
                                .month(.abbreviated).day().year().hour().minute().second())
                                .font(.headline)
                                .accessibilityIdentifier("expandedLookupDate")
                            Text(group.url.absoluteString)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .textSelection(.enabled)
                        .padding()

                        HostSavedResultSections(group: group)
                    }
                }
                .accessibilityIdentifier("savedLookupResults")
                .background(Color(uiColor: .systemGroupedBackground))
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink("Compare") {
                            HostQueryChangesView(group: group)
                        }
                        .disabled(HostQueryThread.ordered(Array(lookups)).count < 2)
                        .accessibilityIdentifier("queryChanges")
                        .accessibilityHint("Choose two saved lookups to compare changes")
                    }
                }
            } else {
                ContentUnavailableView("Lookup Deleted", systemImage: "clock")
            }
        }
        .navigationTitle("Saved Lookup")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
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
