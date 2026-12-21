import SwiftUI
import WebKit

struct WebWrapperView: UIViewRepresentable {
    @Binding var webView: WKWebView
    @Binding var source: String
    @Binding var url: URL
    @Binding var isLoading: Bool

    func makeUIView(context: Context) -> WKWebView {
        let view = webView
        view.navigationDelegate = context.coordinator
        return view
    }

    func updateUIView(_: WKWebView, context: Context) {
        context.coordinator.wrapper = self
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, WKNavigationDelegate {
        var wrapper: WebWrapperView
        private var activeNavigation: WKNavigation?

        init(_ wrapper: WebWrapperView) {
            self.wrapper = wrapper
            super.init()
        }

        private func finish(_ webView: WKWebView, navigation: WKNavigation) {
            guard navigation === activeNavigation else { return }
            if let address = webView.url { wrapper.url = address }
            webView.evaluateJavaScript("document.documentElement.outerHTML") { [weak self] source, _ in
                guard let self, navigation === activeNavigation else { return }
                if let source = source as? String { wrapper.source = source }
                wrapper.isLoading = false
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            finish(webView, navigation: navigation)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            finish(webView, navigation: navigation)
        }

        func webView(_: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard navigation === activeNavigation, (error as NSError).code != NSURLErrorCancelled else { return }
            wrapper.isLoading = false
        }

        func webView(_: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            activeNavigation = navigation
            wrapper.isLoading = true
            wrapper.source = ""
        }
    }
}
