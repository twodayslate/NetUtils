import SwiftUI
import WebKit

struct WebWrapperView: UIViewRepresentable {
    let draft: SourcePageState
    let bottomContentInset: CGFloat

    func makeUIView(context _: Context) -> WKWebView {
        let view = draft.webView
        updateInsets(view)
        return view
    }

    func updateUIView(_ webView: WKWebView, context _: Context) {
        updateInsets(webView)
    }

    private func updateInsets(_ webView: WKWebView) {
        // Keep the page behind the glass while allowing its last controls to clear it.
        if webView.scrollView.contentInset.bottom != bottomContentInset {
            webView.scrollView.contentInset.bottom = bottomContentInset
            webView.scrollView.verticalScrollIndicatorInsets.bottom = bottomContentInset
        }
    }
}

/// Navigation continues when SwiftUI removes and recreates the page's views.
@MainActor
final class SourceNavigationDelegate: NSObject, WKNavigationDelegate {
    private weak var draft: SourcePageState?
    private var activeNavigation: WKNavigation?

    init(draft: SourcePageState) {
        self.draft = draft
        super.init()
    }

    private func finish(_ webView: WKWebView, navigation: WKNavigation) {
        guard navigation === activeNavigation else { return }
        if let address = webView.url { draft?.url = address }
        webView.evaluateJavaScript("document.documentElement.outerHTML") { [weak self] source, _ in
            guard let self, navigation === activeNavigation else { return }
            if let source = source as? String { draft?.source = source }
            draft?.isLoading = false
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
        draft?.isLoading = false
    }

    func webView(_: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        activeNavigation = navigation
        draft?.isLoading = true
        draft?.source = ""
    }
}
