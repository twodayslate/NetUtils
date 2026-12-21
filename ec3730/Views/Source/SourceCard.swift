import Combine
import Runestone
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
    private let collapsedPanelHeight: CGFloat = 88
    private let panelSpacing: CGFloat = 8
    @Bindable var draft: SourcePageState

    init(draft: SourcePageState? = nil) {
        self.draft = draft ?? SourcePageState()
    }

    @State var showShareSheet = false
    @State private var pageBackgroundColor = UIColor.systemGroupedBackground
    @State private var pageColorScheme: ColorScheme?
    @FocusState private var isURLFocused: Bool

    var body: some View {
        GeometryReader { reader in
            ZStack(alignment: .bottom) {
                WebWrapperView(draft: draft, obscuredInsets: UIEdgeInsets(
                    top: reader.safeAreaInsets.top,
                    left: 0,
                    bottom: reader.safeAreaInsets.bottom + collapsedPanelHeight + 2 * panelSpacing,
                    right: 0
                ))
                // Underlap the floating bars while respecting Duo's sidebar and landscape notch.
                .ignoresSafeArea(.container, edges: .vertical)

                GlassEffectContainer(spacing: 8) {
                    SnapDrawer(snaps: [
                        .init(state: NetUtilsSnapState.full, point: .fraction(1)),
                        .init(state: .large, point: .fraction(0.75)),
                        .init(state: .medium, point: .fraction(0.5)),
                        .init(state: .tiny, point: .height(collapsedPanelHeight)),
                    ], height: max(collapsedPanelHeight, reader.size.height - 2 * panelSpacing),
                    collapsedHeight: collapsedPanelHeight,
                    state: $draft.drawerState) {
                        SourceUrlBarView(text: $draft.urlText, isLoading: draft.isLoading,
                                         reload: { draft.webView.reload() },
                                         stop: {
                                             draft.webView.stopLoading()
                                             draft.isLoading = false
                                         }, go: query, focus: $isURLFocused)
                    } content: {
                        SourceCodePanel(draft: draft, share: { showShareSheet = true })
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, panelSpacing)
            }
        }
        .navigationBarTitle("View Source", displayMode: .inline)
        .toolbarColorScheme(pageColorScheme, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    draft.webView.reload()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .background {
            Color(uiColor: pageBackgroundColor).ignoresSafeArea(.container, edges: .vertical)
        }
        .onReceive(draft.webView.publisher(for: \.underPageBackgroundColor)) { color in
            pageBackgroundColor = color ?? .systemGroupedBackground
            var red: CGFloat = 0
            var green: CGFloat = 0
            var blue: CGFloat = 0
            guard let color, color.getRed(&red, green: &green, blue: &blue, alpha: nil) else {
                pageColorScheme = nil
                return
            }
            let brightness = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            pageColorScheme = brightness < 0.5 ? .dark : .light
        }
        .onChange(of: draft.url) {
            if !isURLFocused { draft.urlText = draft.url.absoluteString }
        }
        .onAppear {
            if draft.urlText.isEmpty { draft.urlText = draft.url.absoluteString }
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
            draft.webView.load(URLRequest(url: url))
        } else {
            draft.errorParsingUrl.toggle()
        }
    }

    private func updateTextView(text: String, language lang: TreeSitterLanguage) {
        DispatchQueue.global(qos: .userInitiated).async {
            let state = TextViewState(text: text, theme: RunestoneDefaultTheme(), language: lang)
            DispatchQueue.main.async {
                draft.textView.selectedRange = .init(location: 0, length: 0)
                draft.textView.setState(state)
            }
        }
    }
}

private struct SourceCodePanel: View {
    @Bindable var draft: SourcePageState
    let share: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Source", systemImage: "chevron.left.forwardslash.chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                SourceLanguagePicker(language: $draft.language)
                Button(action: share) {
                    Image(systemName: "square.and.arrow.up")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Share source")
                .disabled(draft.source.isEmpty)
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)

            Divider().padding(.horizontal, 16)

            RunestoneView(text: $draft.source, textView: $draft.textView)
                .accessibilityIdentifier("source-code")
                .overlay {
                    if draft.isLoading, draft.source.isEmpty {
                        ProgressView("Loading source…")
                            .padding()
                    }
                }
        }
    }
}

private struct SourceLanguagePicker: View {
    @Binding var language: TreeSitterLanguage

    private let languages: [(String, TreeSitterLanguage)] = [
        ("HTML", .html), ("CSS", .css), ("Markdown", .markdown),
        ("JSON", .json), ("JSON5", .json5), ("JavaScript", .javaScript), ("Java", .java),
    ]

    var body: some View {
        Picker("Language", selection: $language) {
            ForEach(languages, id: \.0) { name, language in
                Text(name).tag(language)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("source-language")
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
    @ObservationIgnored let webView: WKWebView
    @ObservationIgnored private(set) lazy var navigationDelegate = SourceNavigationDelegate(draft: self)
    var language: TreeSitterLanguage = .html
    var errorParsingUrl = false
    var drawerState: NetUtilsSnapState = .largeState

    init(webView: WKWebView = WKWebView()) {
        self.webView = webView
        webView.navigationDelegate = navigationDelegate
    }
}
