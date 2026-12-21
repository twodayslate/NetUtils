import SimpleCommon
import SwiftUI

struct PagesView: View {
    @Environment(\.selectedScreen) private var selectedScreen
    @Environment(\.pageLayout) private var layout
    @Environment(\.pageNavigation) private var navigation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        SimplePageGrid(layout: layout.shared) { page in
            tile(page)
        }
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
        SimplePageGridButton(action: {
            if layout.wrappedValue.isVisible(page) {
                selectedScreen.wrappedValue = page
            } else {
                navigation?.open(page)
            }
        }) {
            page.tabImage
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 32)
        } title: {
            Text(page.title)
        }
        .accessibilityLabel(page.title)
        .accessibilityIdentifier("launch-page-\(page.pageID)")
        // Keep actions on the SwiftUI button, which owns accessibility inside the cell.
        .accessibilityActions {
            let tiles = layout.wrappedValue.tiles
            if let index = tiles.firstIndex(of: page) {
                if index > 0 {
                    Button("Move Earlier") { layout.wrappedValue.moveTile(page, to: tiles[index - 1]) }
                }
                if index + 1 < tiles.count {
                    Button("Move Later") { layout.wrappedValue.moveTile(page, to: tiles[index + 1]) }
                }
            }
        }
        .contextMenu {
            SimplePageTabVisibilityButton(page, layout: layout.shared)
            SimplePageGridVisibilityButton(page, layout: layout.shared)
        }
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
