import SwiftUI
import WebKit

struct WebWrapperView: UIViewRepresentable {
    let draft: SourcePageState
    let obscuredInsets: UIEdgeInsets

    func makeUIView(context _: Context) -> WKWebView {
        let webView = draft.webView
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        updateInsets(webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context _: Context) {
        updateInsets(webView)
    }

    private func updateInsets(_ webView: WKWebView) {
        // Keep the scrolling surface behind the glass. WebKit adjusts fixed/sticky elements
        // within the unobscured viewport, while scroll insets make both endpoints reachable.
        webView.obscuredContentInsets = obscuredInsets
        webView.scrollView.contentInset = obscuredInsets
        webView.scrollView.verticalScrollIndicatorInsets = obscuredInsets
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
