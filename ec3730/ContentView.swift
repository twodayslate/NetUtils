import SimpleCommon
import SwiftUI

struct ContentView: View {
    @State private var selectedScreen: ScreenId
    @AppStorage("theme") var theme: Int = 0
    @AppStorage(PageLayout.defaultsKey) private var pageLayout = PageLayout()
    @State private var showingSettings = false
    @State private var settingsTabNavigation = SettingsNavigation()
    @State private var settingsSheetNavigation = SettingsNavigation()
    @State private var pageSessions = Dictionary(uniqueKeysWithValues: ScreenId.allPages.map { ($0, PageSession()) })
    @State private var settingsSheetSession = PageSession()

    @StateObject var reachability = ReachabilityModel()
    @Environment(\.simpleAppIconModel) var iconModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init() {
        let data = UserDefaults.standard.data(forKey: "lastScreen")
        let screen = data.flatMap { try? JSONDecoder().decode(ScreenId.self, from: $0) }
        let layout = UserDefaults.standard.string(forKey: PageLayout.defaultsKey).map(PageLayout.init(rawValue:)) ?? PageLayout()
        let restored = screen ?? .host
        _selectedScreen = State(initialValue: layout.shared.resolvedSelection(restored) ?? layout.navigationPage)
    }

    var body: some View {
        tabs
            .onAppear {
                updateTheme(theme)
            }
            .onChange(of: selectedScreen) { _, value in
                setScreen(value)
            }
            .onChange(of: pageLayout) { _, layout in
                updateNavigation(layout)
            }
            .onChange(of: theme) { _, value in
                updateTheme(value)
            }
            .sheet(isPresented: $showingSettings, onDismiss: {
                settingsSheetNavigation = SettingsNavigation()
            }) {
                Settings(showsCloseButton: true)
                    .environment(\.pageSession, settingsSheetSession)
                    .environment(\.pageLayout, $pageLayout)
                    .environment(\.settingsNavigation, $settingsSheetNavigation)
            }
            .scrollDismissesKeyboard(.interactively)
            .environment(\.pageLayout, $pageLayout)
            .environment(\.pageTabLimit, tabLimit)
            .environment(\.openSettings) { showingSettings = true }
            .environment(\.settingsNavigation, $settingsTabNavigation)
            .environmentObject(HostViewModel.shared)
            .environment(\.selectedScreen, screenSelection)
            .environment(\.simpleAppIconModel, iconModel)
            .environment(\.managedObjectContext, PersistenceController.shared.container.viewContext)
    }

    private var tabLimit: Int {
        // iPhone keeps its five-tab limit even with a regular size class in landscape.
        if UIDevice.current.userInterfaceIdiom == .phone {
            return 5
        }
        return horizontalSizeClass == .compact ? 5 : ScreenId.allPages.count
    }

    private var tabs: some View {
        TabView(selection: $selectedScreen) {
            ForEach(pageLayout.tabs(limit: tabLimit)) { screen in
                Tab(value: screen) {
                    navigation(for: screen)
                } label: {
                    tabLabel(for: screen)
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // iOS 27 can retain stale native item frames when overflow or order changes.
        // Keep page state above this host so refreshing it preserves ongoing work.
        .id(nativeTabIdentity)
    }

    private var nativeTabIdentity: [ScreenId] {
        if #available(iOS 27, *), UIDevice.current.userInterfaceIdiom == .phone {
            return pageLayout.tabs(limit: tabLimit)
        }
        return []
    }

    private func navigation(for screen: ScreenId) -> some View {
        let session = pageSessions[screen]!
        return Group {
            if screen == .settings {
                Settings()
            } else {
                NavigationStack(path: Bindable(session).path) {
                    screen
                        .navigationDestination(for: PageRoute.self) { route in
                            PageRouteDestination(route: route)
                        }
                }
                .environment(\.pageNavigation, PageNavigation(path: Bindable(session).path))
            }
        }
        .environment(\.pageSession, session)
        // Observe the outer More controller without hiding this stack's navigation bar.
        .background(MoreNavigationBarHider())
        .onAppear {
            selectedScreen = screen
        }
    }

    private func tabLabel(for screen: ScreenId) -> some View {
        Label {
            Text(screen.title)
        } icon: {
            screen.tabImage(isSelected: selectedScreen == screen, connection: reachability.connection)
        }
    }

    private var screenSelection: Binding<ScreenId> {
        Binding(get: { selectedScreen }, set: { screen in
            if screen == .settings, !pageLayout.isVisible(.settings) {
                showingSettings = true
            } else {
                showingSettings = false
                selectedScreen = screen
            }
        })
    }

    private func updateNavigation(_ layout: PageLayout) {
        let selection = layout.shared.resolvedSelection(selectedScreen) ?? layout.navigationPage
        if selection != selectedScreen { selectedScreen = selection }
    }

    private func setScreen(_ value: ScreenId) {
        do {
            let data = try JSONEncoder().encode(value)
            UserDefaults.standard.set(data, forKey: "lastScreen")
        } catch {
            print("Failed to encode", value)
        }
    }

    func updateTheme(_ value: Int) {
        // https://stackoverflow.com/a/68989580
        UIApplication.shared.connectedScenes
            // Get its associated windows
            .compactMap { $0 as? UIWindowScene }.forEach { scene in
                for window in scene.windows {
                    switch value {
                    case 1:
                        window.rootViewController?.overrideUserInterfaceStyle = .light
                    case 2:
                        window.rootViewController?.overrideUserInterfaceStyle = .dark
                    default:
                        window.rootViewController?.overrideUserInterfaceStyle = .unspecified
                    }
                }
            }
    }
}

private struct MoreNavigationBarHider: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ controller: Controller, context _: Context) {
        controller.hideMoreNavigationBar()
    }

    final class Controller: UIViewController {
        private weak var moreNavigationController: UINavigationController?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            hideMoreNavigationBar()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            moreNavigationController?.setNavigationBarHidden(false, animated: false)
            moreNavigationController = nil
        }

        func hideMoreNavigationBar() {
            guard let tabBarController,
                  let navigationController,
                  navigationController === tabBarController.moreNavigationController
            else {
                return
            }
            moreNavigationController = navigationController
            navigationController.setNavigationBarHidden(true, animated: false)
        }
    }
}

#if DEBUG
    struct ContentViewPreview: PreviewProvider {
        static var previews: some View {
            ContentView()
        }
    }
#endif
