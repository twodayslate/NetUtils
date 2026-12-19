import SwiftUI

/**
 An simple NavigationView that has an X in the top right
 */
struct EZPanel<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>

    var body: some View {
        NavigationView {
            content().navigationBarItems(trailing: Button(action: { presentationMode.wrappedValue.dismiss() }) {
                Image(systemName: "xmark.circle.fill").foregroundColor(Color(UIColor.systemGray3))
            })
        }
    }
}

#if DEBUG
    struct EZPanel_preview: PreviewProvider {
        static var previews: some View {
            EZPanel {
                Text("Hello World")
            }
        }
    }
#endif
