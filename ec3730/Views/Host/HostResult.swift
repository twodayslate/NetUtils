import SwiftUI

struct HostResult: View {
    @ObservedObject var group: HostDataGroup
    let showsQueryBar: Bool

    init(_ group: HostDataGroup, showsQueryBar: Bool = true) {
        self.group = group
        self.showsQueryBar = showsQueryBar
    }

    var body: some View {
        if group.isAvailable {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    HostSavedResultSections(group: group)
                }
                .accessibilityIdentifier("savedLookupResults")
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if showsQueryBar {
                        HostBarView(url: group.url, date: group.date, showsTimeMachine: true)
                    }
                }
            }
            .background(Color(UIColor.systemGroupedBackground))
            .padding(.top, 0.15)
        }
    }
}

/// Shared by the regular result scroller and the history window with a scrolling date header.
struct HostSavedResultSections: View {
    @ObservedObject var group: HostDataGroup

    var body: some View {
        if group.isAvailable {
            LazyVStack(alignment: .leading, spacing: 0) {
                if group.results.isEmpty {
                    ContentUnavailableView("No Saved Results", systemImage: "tray",
                                           description: Text("This lookup has no saved tool results."))
                }
                ForEach(group.results.sorted(by: { $0.date < $1.date }), id: \.self) { result in
                    if let data = HostSectionModel.configure(with: result, group: group) {
                        HostResultSection(data: data)
                    } else {
                        VStack {
                            Text("Error - please contact the developer")
                            Text("\(result)")
                        }
                    }
                }
            }
        }
    }
}
