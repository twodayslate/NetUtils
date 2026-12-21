import Runestone
import SwiftUI

struct RunestoneView: UIViewRepresentable {
    @Binding var text: String
    @Binding var textView: TextView

    func makeUIView(context _: Context) -> TextView {
        let view = textView
        view.backgroundColor = .clear
        view.isEditable = false
        view.contentInset = .init(top: 12, left: 16, bottom: 16, right: 16)
        view.keyboardDismissMode = .interactive
        view.accessibilityLabel = "Source code"
        return view
    }

    func updateUIView(_ uiView: TextView, context _: Context) {
        if uiView.text != text {
            uiView.text = text
        }
    }
}
