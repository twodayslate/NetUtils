import SimpleCommon
import SwiftUI

struct PageSettingsSection: View {
    @Environment(\.pageLayout) private var layout
    @Environment(\.settingsNavigation) private var navigation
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
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(navigation.wrappedValue.editMode.isEditing ? "Done" : "Edit") {
                    withAnimation {
                        navigation.wrappedValue.editMode = navigation.wrappedValue.editMode.isEditing ? .inactive : .active
                    }
                }
                .accessibilityIdentifier("edit-page-order")
            }
        }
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
                    NavigationLink(value: PageRoute.hostSectionOrder, label: {
                        SimpleIconLabel(systemImage: "text.line.first.and.arrowtriangle.forward", text: "Section Order")
                    })
                }
            }
        }
        .navigationTitle(page == .settings ? "Settings Tab" : page.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
