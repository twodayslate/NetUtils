import Runestone
import RunestoneTomorrowTheme
import SwiftUI
import TreeSitterCSSRunestone
import TreeSitterHTMLRunestone
import TreeSitterJavaRunestone
import TreeSitterJavaScriptRunestone
import TreeSitterJSON5Runestone
import TreeSitterJSONRunestone
import TreeSitterMarkdownRunestone
import WebKit

extension TreeSitterLanguage: @retroactive Hashable {
    public static func == (lhs: TreeSitterLanguage, rhs: TreeSitterLanguage) -> Bool {
        lhs.hashValue == rhs.hashValue
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(languagePointer.debugDescription)
    }
}

struct SourceCardView: View {
    @Bindable var draft: SourcePageState

    init(draft: SourcePageState? = nil) {
        self.draft = draft ?? SourcePageState()
    }

    @State var showShareSheet = false

    let availableLanguages: [(String, TreeSitterLanguage)] = [
        ("HTML", .html),
        ("CSS", .css),
        ("Markdown", .markdown),
        ("JSON", .json),
        ("JSON5", .json5),
        ("JavaScript", .javaScript),
        ("Java", .java),
    ]

    enum Style {
        static let minimumSizeFration = 0.25
    }

    var body: some View {
        VStack {
            ZStack(alignment: .bottom) {
                GeometryReader { reader in
                    WebWrapperView(webView: $draft.webView, source: $draft.source, url: $draft.url, isLoading: $draft.isLoading)
                        .padding(.bottom, max(0, reader.size.height * Style.minimumSizeFration - 10)) // 10 is the shadow of the SnapDrawer
                }
                GeometryReader { reader in
                    VStack {
                        Spacer()
                        SnapDrawer(snaps: [
                            SnapPointCalculator.Input(state: NetUtilsSnapState.full, point: SnapPoint.fraction(1.0)),
                            SnapPointCalculator.Input(state: NetUtilsSnapState.large, point: SnapPoint.fraction(0.75)),
                            SnapPointCalculator.Input(state: NetUtilsSnapState.medium, point: SnapPoint.fraction(0.5)),
                            SnapPointCalculator.Input(state: NetUtilsSnapState.tiny, point: SnapPoint.fraction(0.25)),
                        ],
                        height: reader.size.height,
                        state: $draft.drawerState,
                        background: { _ in VisualEffectView(effect: UIBlurEffect(style: .systemMaterial)) }) { state in
                            VStack(spacing: 0) {
                                if state != .tiny {
                                    VStack {
                                        ZStack {
                                            HStack {
                                                Spacer()
                                                Picker(selection: $draft.language, content: {
                                                    ForEach(availableLanguages, id: \.self.0) { language in
                                                        Text(language.0)
                                                            .id(language.1)
                                                            .tag(language.1)
                                                    }
                                                }, label: {
                                                    Text("HTML")
                                                        .bold()
                                                })
                                                .pickerStyle(.menu)
                                                .labelsHidden()
                                                Spacer()
                                            }

                                            HStack {
                                                Spacer()
                                                Button {
                                                    showShareSheet.toggle()
                                                } label: {
                                                    Image(systemName: "square.and.arrow.up")
                                                }
                                            }
                                        }
                                        .padding(.horizontal)
                                        Divider()
                                    }
                                }
                                RunestoneView(text: $draft.source, textView: $draft.textView)
                            }
                        }
                    }
                    .id(reader.size.height)
                }
            }
            SourceUrlBarView(text: $draft.urlText, refresh: {
                draft.webView.reload()
            }, go: query, isQuerying: .constant(false))
        }
        .navigationBarTitle("View Source", displayMode: .inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    draft.webView.reload()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .padding(.top, 0.5)
        .background(Color(UIColor.systemGroupedBackground))
        .onChange(of: draft.url) {
            draft.urlText = draft.url.absoluteString
        }
        .onAppear {
            if draft.webView.url == nil {
                draft.webView.load(URLRequest(url: draft.url))
            }
        }
        .onChange(of: draft.source) { _, text in
            updateTextView(text: text, language: draft.language)
        }
        .onChange(of: draft.language) { _, lang in
            updateTextView(text: draft.source, language: lang)
        }
        .sheet(isPresented: $showShareSheet, content: {
            ShareSheetView(activityItems: [draft.source])
        })
        .alert("Unable to parse URL", isPresented: $draft.errorParsingUrl) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(draft.urlText)")
        }
    }

    private func query() {
        let text = draft.urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        if var url = URL(string: text) {
            if url.scheme == nil {
                url = url.with(scheme: "https") ?? url
            }
            draft.webView.evaluateJavaScript("document.body.remove()") { _, _ in
                draft.webView.load(URLRequest(url: url))
            }
        } else {
            draft.errorParsingUrl.toggle()
        }
    }

    private func updateTextView(text: String, language lang: TreeSitterLanguage) {
        DispatchQueue.global(qos: .userInitiated).async {
            let state = TextViewState(text: text, theme: TomorrowTheme(), language: lang)
            DispatchQueue.main.async {
                draft.textView.selectedRange = .init(location: 0, length: 0)
                draft.textView.setState(state)
            }
        }
    }
}

#if DEBUG
    struct SourceCardViewPreview: PreviewProvider {
        static var previews: some View {
            Group {
                NavigationView {
                    SourceCardView()
                }
            }.preferredColorScheme(.light)
            Group {
                NavigationView {
                    SourceCardView()
                }
            }.preferredColorScheme(.dark)
        }
    }
#endif

@MainActor @Observable
final class SourcePageState {
    var source = ""
    var url = URL(staticString: "https://google.com")
    var isLoading = false
    var urlText = ""
    var textView = TextView()
    var webView = WKWebView()
    var language: TreeSitterLanguage = .javaScript
    var errorParsingUrl = false
    var drawerState: NetUtilsSnapState = .largeState
}
