import SimpleCommon
import SwiftUI

struct PageSettingsSection: View {
    @Environment(\.pageLayout) private var layout
    @Environment(\.pageTabLimit) private var tabLimit

    var body: some View {
        SimplePageSettingsSection(layout: layout.shared, tabLimit: tabLimit) { page in
            NavigationLink(value: page) {
                SimpleIconLabel(image: page.tabImage, text: page.title)
            }
            .accessibilityIdentifier("\(page.pageID)-settings-link")
        } footer: { _, editing in
            if editing {
                if tabLimit >= ScreenId.allPages.count {
                    Text("All pages fit in the tab bar.")
                } else {
                    Text("Show up to \(tabLimit) tabs to keep More out of the tab bar.")
                }
            }
        }
        .pageSettingsEditButtonHidden()
    }
}

struct PageSettings: View {
    let page: ScreenId
    @Environment(\.pageLayout) private var layout

    var body: some View {
        List {
            SimplePageTabVisibilitySection(page, layout: layout.shared) { Text($0.title) }
                .accessibilityIdentifier("show-page-\(page.pageID)")
            if ScreenId.featurePages.contains(page) {
                Section {
                    SimplePageGridVisibilityToggle(page, layout: layout.shared)
                        .accessibilityIdentifier("show-grid-page-\(page.pageID)")
                }
            }

            if page == .host {
                Section {
                    NavigationLink(value: PageRoute.hostTools) {
                        SimpleIconLabel(systemImage: "slider.horizontal.3", text: "Tools")
                    }
                    .accessibilityIdentifier("host-tools-settings")
                    NavigationLink(value: PageRoute.hostSectionOrder, label: {
                        SimpleIconLabel(systemImage: "line.3.horizontal.decrease", text: "Manage Tools")
                    })
                    .accessibilityIdentifier("host-manage-tools-settings")
                }
            }
        }
        .navigationTitle(page == .settings ? "Settings Tab" : page.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
