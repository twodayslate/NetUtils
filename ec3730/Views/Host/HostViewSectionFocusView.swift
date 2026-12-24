import SwiftUI

struct HostViewSectionFocusView: View {
    @ObservedObject var model: HostSectionModel
    var url: URL
    var date: Date
    var body: some View {
        EZPanel {
            VStack(spacing: 0) {
                ScrollView {
                    HostViewSectionContent(sectionModel: model, canQuery: true)
                }.safeAreaInset(edge: .bottom) {
                    HostBarView(url: url, date: date)
                }
            }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HostServiceTitle(serviceName: model.title, sourceName: model.sourceLabel)
                        .font(.headline)
                }
            }
        }
    }
}
