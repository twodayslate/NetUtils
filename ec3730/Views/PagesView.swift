import SwiftUI
import UniformTypeIdentifiers

struct PagesView: View {
    @Environment(\.selectedScreen) private var selectedScreen
    @Environment(\.pageLayout) private var layout
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var tileHeight: CGFloat = 108
    @State private var draggingPage: ScreenId?

    var body: some View {
        GeometryReader { geometry in
            let regions = BookLayoutRegions(geometry: geometry)
            let columns = regions.map {
                // Keep one column on each side of the fold, including at accessibility text sizes.
                [GridItem(.fixed(max(0, $0.leadingWidth - 32)), spacing: $0.gap + 32),
                 GridItem(.fixed(max(0, $0.trailingWidth - 32)))]
            } ?? Array(
                repeating: GridItem(.flexible(), spacing: 12),
                count: dynamicTypeSize.isAccessibilitySize ? 1 : 2
            )
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(layout.wrappedValue.tiles, id: \.pageID) { page in
                        tile(page)
                    }
                }
                .padding(16)
            }
        }
        .background(Color(UIColor.systemGroupedBackground))
        .navigationTitle("Pages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                settingsButton
                    .accessibilityIdentifier("pages-toolbar-settings")
            }
        }
    }

    private var settingsButton: some View {
        Button {
            if !layout.wrappedValue.isVisible(.pages) {
                dismiss()
            } else if layout.wrappedValue.isVisible(.settings) {
                selectedScreen.wrappedValue = .settings
            } else {
                openSettings()
            }
        } label: {
            Label("Settings", systemImage: "gearshape")
        }
    }

    private func tile(_ page: ScreenId) -> some View {
        let visible = layout.wrappedValue.isVisible(page)
        return Group {
            if visible {
                Button {
                    selectedScreen.wrappedValue = page
                } label: {
                    tileLabel(page)
                }
            } else {
                NavigationLink(value: PageRoute.page(page)) {
                    tileLabel(page)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(page.title)
        .accessibilityIdentifier("launch-page-\(page.pageID)")
        .accessibilityActions {
            let tiles = layout.wrappedValue.tiles
            if let index = tiles.firstIndex(of: page) {
                if index > 0 {
                    Button("Move Earlier") { layout.wrappedValue.moveTile(page, to: tiles[index - 1]) }
                }
                if index + 1 < tiles.count {
                    Button("Move Later") {
                        layout.wrappedValue.moveTile(page, to: tiles[index + 1])
                    }
                }
            }
        }
        .contextMenu {
            Button {
                layout.wrappedValue.setVisible(!visible, for: page)
            } label: {
                Label(
                    visible ? "Remove from Tab Bar" : "Add to Tab Bar",
                    systemImage: visible ? "minus" : "plus"
                )
            }
        }
        .overlay(alignment: .topTrailing) {
            Image(systemName: "line.3.horizontal")
                .font(.callout)
                .foregroundColor(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .onDrag {
                    draggingPage = page
                    return NSItemProvider(object: page.pageID as NSString)
                }
                .accessibilityHidden(true)
        }
        .onDrop(
            of: [UTType.text],
            delegate: PageTileDropDelegate(page: page, layout: layout, draggingPage: $draggingPage)
        )
    }

    private func tileLabel(_ page: ScreenId) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            page.tabImage
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 32)
                .foregroundColor(.accentColor)
            Text(page.title)
                .font(.headline)
                .foregroundColor(.primary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: tileHeight, alignment: .leading)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }
}

/// The usable widths on either side of an active vertical division, in local coordinates.
struct BookLayoutRegions: Equatable {
    let leadingWidth: CGFloat
    let trailingWidth: CGFloat
    let gap: CGFloat

    init?(size: CGSize, divisionFrames: [CGRect]) {
        guard let division = divisionFrames.first(where: {
            $0.height > $0.width && $0.width > 0 &&
                $0.minX > 0 && $0.maxX < size.width &&
                $0.maxY > 0 && $0.minY < size.height
        }) else { return nil }
        leadingWidth = division.minX
        trailingWidth = size.width - division.maxX
        // Reserved-region frames already include the system's recommended margins.
        gap = division.width
    }

    init?(geometry: GeometryProxy) {
        if #available(iOS 27.1, *) {
            self.init(size: geometry.size, divisionFrames: geometry.reservedRegions(kind: .division).map(\.frame))
        } else {
            return nil
        }
    }
}

private struct PageTileDropDelegate: DropDelegate {
    let page: ScreenId
    @Binding var layout: PageLayout
    @Binding var draggingPage: ScreenId?

    func validateDrop(info _: DropInfo) -> Bool {
        draggingPage != nil
    }

    func dropEntered(info _: DropInfo) {
        guard let draggingPage, draggingPage != page else { return }
        withAnimation {
            layout.moveTile(draggingPage, to: page)
        }
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info _: DropInfo) -> Bool {
        draggingPage = nil
        return true
    }
}

#if DEBUG
    struct PagesViewPreview: PreviewProvider {
        static var previews: some View {
            NavigationStack {
                PagesView()
            }
            .environment(\.selectedScreen, .constant(.pages))
        }
    }
#endif
