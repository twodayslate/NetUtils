import SwiftUI

struct PageSettings: View {
    @Environment(\.pageLayout) private var layout

    var body: some View {
        List {
            Section {
                ForEach(layout.wrappedValue.order, id: \.pageID) { page in
                    Toggle(isOn: Binding(
                        get: { layout.wrappedValue.isVisible(page) },
                        set: { layout.wrappedValue.setVisible($0, for: page) }
                    )) {
                        Label {
                            Text(page.title)
                        } icon: {
                            page.tabImage
                                .resizable()
                                .scaledToFit()
                                .frame(width: 24, height: 24)
                        }
                    }
                    .disabled(!layout.wrappedValue.canHide(page))
                    .accessibilityIdentifier("show-page-\(page.pageID)")
                }
                .onMove { offsets, destination in
                    layout.wrappedValue.moveTabs(from: offsets, to: destination)
                }
            } header: {
                Text("Show in Tab Bar")
            } footer: {
                Text("""
                Show up to five tabs to keep More out of the tab bar. \
                Pages or Settings must stay visible so you can reach every page. \
                Use Edit to change the tab order.
                """)
            }
        }
        .navigationTitle("Pages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                EditButton()
            }
        }
    }
}
