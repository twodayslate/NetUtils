import SwiftUI

struct CopyCellMultipleTypesView: View {
    var title: String
    var contents: [CopyCellType]

    @Binding var expanded: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $expanded, content: {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(contents.enumerated()), id: \.offset) { _, content in
                    content
                }
            }
        }, label: {
            Text(title)
        })
        .padding()
    }
}
