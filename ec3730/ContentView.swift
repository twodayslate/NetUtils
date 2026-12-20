import SimpleCommon
import SwiftUI

struct ContentView: View {
    @State private var selectedScreen: ScreenId
    @AppStorage("theme") var theme: Int = 0

    @StateObject var reachability = ReachabilityModel()
    @Environment(\.simpleAppIconModel) var iconModel

    init() {
        let data = UserDefaults.standard.data(forKey: "lastScreen")
        let screen = data.flatMap { try? JSONDecoder().decode(ScreenId.self, from: $0) }
        _selectedScreen = State(initialValue: screen ?? .host)
    }

    var body: some View {
        tabs
            .onAppear {
                updateTheme(theme)
            }
            .onChange(of: selectedScreen) { _, value in
                setScreen(value)
            }
            .onChange(of: theme) { _, value in
                updateTheme(value)
            }
            .environmentObject(HostViewModel.shared)
            .environment(\.selectedScreen, $selectedScreen)
            .environment(\.simpleAppIconModel, iconModel)
            .environment(\.managedObjectContext, PersistenceController.shared.container.viewContext)
    }

    private var tabs: some View {
        TabView(selection: $selectedScreen) {
            ForEach(ScreenId.allCases) { screen in
                Tab(value: screen) {
                    navigation(for: screen)
                } label: {
                    tabLabel(for: screen)
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }

    private func navigation(for screen: ScreenId) -> some View {
        NavigationStack {
            screen
        }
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
