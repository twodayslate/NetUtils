import SimpleCommon
import SwiftUI

struct PageSettingsSection: View {
    @Environment(\.pageLayout) private var layout
    @Environment(\.settingsNavigation) private var navigation
    @Environment(\.pageTabLimit) private var tabLimit

    var body: some View {
        let editing = navigation.wrappedValue.editMode.isEditing
        let overflow = layout.wrappedValue.overflowPages(limit: tabLimit)
        Section {
            ForEach(layout.wrappedValue.order, id: \.pageID) { page in
                NavigationLink(value: page) {
                    HStack {
                        SimpleIconLabel(image: page.tabImage, text: page.title)
                        if editing {
                            Spacer()
                            if !layout.wrappedValue.isVisible(page) {
                                Text("Hidden").foregroundStyle(.secondary)
                            } else if overflow.contains(page) {
                                Text("More").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .accessibilityIdentifier("\(page.pageID)-settings-link")
            }
            .onMove(perform: editing ? { offsets, destination in
                layout.wrappedValue.moveTabs(from: offsets, to: destination)
            } : nil)
        } header: {
            HStack {
                Text(editing ? "Tab Order" : "Pages")
                Spacer()
                Button(editing ? "Done" : "Edit") {
                    withAnimation {
                        navigation.wrappedValue.editMode = editing ? .inactive : .active
                    }
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("edit-page-order")
            }
        } footer: {
            if editing {
                if tabLimit >= ScreenId.allPages.count {
                    Text("All pages fit in the tab bar.")
                } else {
                    Text("Show up to \(tabLimit) tabs to keep More out of the tab bar.")
                }
            }
        }
    }
}

struct PageSettings: View {
    let page: ScreenId
    @Environment(\.pageLayout) private var layout

    var body: some View {
        List {
            Section {
                Toggle("Show in tab bar", isOn: Binding(
                    get: { layout.wrappedValue.isVisible(page) },
                    set: { layout.wrappedValue.setVisible($0, for: page) }
                ))
                .disabled(!layout.wrappedValue.canHide(page))
                .accessibilityIdentifier("show-page-\(page.pageID)")
            } footer: {
                if !layout.wrappedValue.canHide(page) {
                    Text(page == .pages
                        ? "Show Settings in the tab bar to hide Pages."
                        : "Show Pages in the tab bar to hide Settings.")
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
