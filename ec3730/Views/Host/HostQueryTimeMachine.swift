import CoreData
import SwiftUI

/// Only the front window renders result payloads; the receding windows show saved dates.
struct HostQueryTimeMachine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var expandedLookup: HostDataGroup?
    let snapshots: [HostDataGroup]
    let selectedIndex: Int
    let select: (Int) -> Void
    let timeline: () -> Void

    var body: some View {
        let selected = snapshots[selectedIndex]
        let windows = snapshots.dropFirst(selectedIndex).prefix(4)
        let isCompact = verticalSizeClass == .compact
        let usesDepth = snapshots.count > 1 && !dynamicTypeSize.isAccessibilitySize && !isCompact
        let layout = isCompact ? AnyLayout(HStackLayout(spacing: 18)) : AnyLayout(VStackLayout(spacing: 18))

        layout {
            ZStack(alignment: .top) {
                ForEach(windows.enumerated().reversed(), id: \.element.objectID) { depth, lookup in
                    HostHistoryWindow(
                        lookup: lookup, isSelected: depth == 0, isLatest: selectedIndex == 0,
                        timeline: timeline,
                        expand: { expandedLookup = lookup },
                        travel: { direction in
                            let next = selectedIndex + direction
                            if snapshots.indices.contains(next) { select(next) }
                        }
                    )
                    .scaleEffect(usesDepth ? 1 - Double(depth) * 0.065 : 1, anchor: .top)
                    .rotation3DEffect(
                        .degrees(usesDepth ? -Double(depth) * 3 : 0),
                        axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.4
                    )
                    .offset(y: usesDepth ? -CGFloat(depth) * 30 : 0)
                    .opacity(depth == 0 ? 1 : (usesDepth ? 1 - Double(depth) * 0.16 : 0))
                    .zIndex(-Double(depth))
                    .allowsHitTesting(depth == 0)
                    .accessibilityHidden(depth != 0)
                    .transition(reduceMotion ? .opacity : .offset(y: 100).combined(with: .opacity))
                }
            }
            .padding(.top, usesDepth ? 100 : 12)
            .padding(.horizontal, usesDepth ? 22 : 12)
            .animation(
                reduceMotion ? nil : .spring(response: 0.44, dampingFraction: 0.86), value: selectedIndex
            )

            HostHistoryScrubber(
                date: selected.date, oldestDate: snapshots[snapshots.count - 1].date,
                count: snapshots.count, selectedIndex: selectedIndex, select: select
            )
            .frame(width: isCompact ? 190 : nil)
            .padding(.horizontal, 22)
            .padding(.bottom, 12)
        }
        .background {
            HostHistoryBackdrop().ignoresSafeArea()
        }
        .sensoryFeedback(.selection, trigger: selected.objectID)
        .navigationDestination(item: $expandedLookup) { lookup in
            HostQuerySnapshotView(group: lookup)
        }
    }
}

private struct HostHistoryBackdrop: View {
    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
            RadialGradient(
                colors: [.indigo.opacity(0.28), .blue.opacity(0.08), .clear],
                center: .top, startRadius: 20, endRadius: 650
            )
        }
    }
}

private struct HostHistoryWindow: View {
    @ObservedObject var lookup: HostDataGroup
    let isSelected: Bool
    let isLatest: Bool
    let timeline: () -> Void
    let expand: () -> Void
    let travel: (Int) -> Void

    var body: some View {
        if lookup.isAvailable {
            VStack(spacing: 0) {
                if isSelected {
                    HostHistorySelectedWindow(
                        lookup: lookup, isLatest: isLatest, timeline: timeline, expand: expand, travel: travel
                    )
                } else {
                    HStack {
                        Image(systemName: "clock.arrow.circlepath")
                        Text(lookup.date, format: .dateTime.month(.abbreviated).day().year())
                        Spacer()
                        Text(lookup.date, format: .dateTime.hour().minute())
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(.rect(cornerRadius: 24))
            .overlay {
                RoundedRectangle(cornerRadius: 24)
                    .strokeBorder(.primary.opacity(isSelected ? 0.12 : 0.08))
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(isSelected ? 0.14 : 0.06), radius: 18, y: 8)
        }
    }
}

private struct HostHistorySelectedWindow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var lookup: HostDataGroup
    let isLatest: Bool
    let timeline: () -> Void
    let expand: () -> Void
    let travel: (Int) -> Void

    var body: some View {
        if lookup.isAvailable {
            let header = HostHistoryWindowHeader(
                date: lookup.date, address: lookup.url, isLatest: isLatest, timeline: timeline, expand: expand
            )
            .contentShape(.rect)
            .simultaneousGesture(
                DragGesture(minimumDistance: 28).onEnded { value in
                    if abs(value.translation.height) > abs(value.translation.width) {
                        travel(value.translation.height < 0 ? 1 : -1)
                    }
                },
                including: dynamicTypeSize.isAccessibilitySize ? .subviews : .all
            )

            if dynamicTypeSize.isAccessibilitySize {
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        Divider()
                        HostSavedResultSections(group: lookup)
                    }
                }
                .accessibilityIdentifier("savedLookupResults")
                .id(lookup.objectID)
            } else {
                VStack(spacing: 0) {
                    header
                    Divider()
                    HostResult(lookup, showsQueryBar: false)
                        .id(lookup.objectID)
                }
            }
        }
    }
}

private struct HostHistoryWindowHeader: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let date: Date
    let address: URL
    let isLatest: Bool
    let timeline: () -> Void
    let expand: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Label {
                    if isLatest { Text("Latest lookup") } else { Text("Saved lookup") }
                } icon: {
                    Image(systemName: isLatest ? "clock.badge.checkmark" : "clock.arrow.circlepath")
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(action: expand) {
                    Label("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.tint)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open lookup full screen")
                .accessibilityIdentifier("expandLookup")
                Menu {
                    Button("Copy URL", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = address.absoluteString
                    }
                    Button("Copy Date", systemImage: "calendar") {
                        UIPasteboard.general.string = date.ISO8601Format()
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Lookup actions")
                .accessibilityIdentifier("lookupActions")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)

            Button(action: timeline) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(date, format: .dateTime.month(.abbreviated).day().year())
                            .font(.title2.bold())
                        Text(date, format: .dateTime.hour().minute().second())
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if !dynamicTypeSize.isAccessibilitySize {
                        Image(systemName: "calendar.badge.clock").font(.title3)
                            .foregroundStyle(.tint)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Choose saved lookup")
            .accessibilityValue(Text(date, format: .dateTime.month().day().year().hour().minute().second()))
            .accessibilityHint(dynamicTypeSize.isAccessibilitySize
                ? Text("Choose a saved lookup from the timeline")
                : Text("Swipe up for an older lookup, or down for a newer lookup"))
            .accessibilityIdentifier("lookupTimeline")

            Text(address.absoluteString)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(18)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct HostHistoryScrubber: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let date: Date
    let oldestDate: Date
    let count: Int
    let selectedIndex: Int
    let select: (Int) -> Void

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Button {
                    select(selectedIndex + 1)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.backward")
                        if !dynamicTypeSize.isAccessibilitySize { Text("Older") }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                }
                .disabled(selectedIndex == count - 1)
                .accessibilityLabel("Older lookup")
                .accessibilityIdentifier("olderLookup")
                Spacer(minLength: 8)
                Text("\(count - selectedIndex) of \(count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                Button {
                    select(selectedIndex - 1)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.forward")
                        if !dynamicTypeSize.isAccessibilitySize { Text("Newer") }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                }
                .disabled(selectedIndex == 0)
                .accessibilityLabel("Newer lookup")
                .accessibilityIdentifier("newerLookup")
            }
            .font(.subheadline.weight(.medium))

            Slider(
                value: Binding(
                    get: { Double(count - 1 - selectedIndex) },
                    set: { select(count - 1 - Int($0.rounded())) }
                ),
                in: 0 ... Double(max(count - 1, 1)), step: 1
            ) {
                Text("History timeline")
            }
            .disabled(count < 2)
            .accessibilityValue(Text(date, format: .dateTime.month().day().year().hour().minute().second()))
            .accessibilityIdentifier("historyScrubber")

            HStack {
                Text(oldestDate, format: .dateTime.month(.abbreviated).day())
                Spacer()
                Text("Latest")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}
