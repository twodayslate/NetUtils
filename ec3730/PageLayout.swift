import CoreData
import SimpleCommon
import SwiftUI

/// App storage and migration policy around the shared, independent tab/grid layout.
struct PageLayout: Equatable, RawRepresentable {
    static let defaultsKey = "pageLayout"
    var shared: SimplePageLayout<ScreenId>

    private static var defaults: SimplePageLayout<ScreenId> {
        SimplePageLayout(tabOrder: ScreenId.allPages,
                         visibleTabs: [.host, .connectivity, .ping, .scanner, .pages],
                         gridPages: ScreenId.featurePages,
                         navigationPages: [.pages, .settings])
    }

    init() { shared = Self.defaults }

    init(rawValue: String) {
        guard !rawValue.isEmpty else { shared = Self.defaults; return }
        shared = SimplePageLayout(legacyRawValue: rawValue, defaults: Self.defaults,
                                  pageForID: { id in ScreenId.allPages.first { $0.pageID == id } },
                                  isLauncherPage: ScreenId.featurePages.contains)
        // Existing tab choices predate Scanner; add its grid card without pinning a new tab.
        let savedTabs = rawValue.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let hadScanner = savedTabs.split(separator: ",").contains { $0 == "scanner" || $0 == "-scanner" }
        if !hadScanner { shared.setTabVisible(false, for: .scanner) }
    }

    var rawValue: String {
        // ScreenId.pageID values are fixed, delimiter-free identifiers.
        try! shared.legacyRawValue { $0.pageID }
    }

    var order: [ScreenId] { shared.tabOrder }
    var tiles: [ScreenId] { shared.gridPages }
    var tabs: [ScreenId] { shared.visibleTabs }
    var hiddenPages: [ScreenId] { shared.tabOrder.filter { !shared.isTabVisible($0) } }
    var navigationPage: ScreenId { shared.navigationPage ?? .pages }
    func tabs(limit: Int) -> [ScreenId] { shared.presentation(tabLimit: limit).tabs }
    func overflowPages(limit: Int) -> [ScreenId] { shared.presentation(tabLimit: limit).overflow }
    func isVisible(_ page: ScreenId) -> Bool { shared.isTabVisible(page) }
    func canHide(_ page: ScreenId) -> Bool { shared.canHideTab(page) }
    mutating func setVisible(_ show: Bool, for page: ScreenId) { shared.setTabVisible(show, for: page) }
    mutating func setTabs(_ pages: [ScreenId]) { shared.setTabs(pages) }
    mutating func moveTabs(from offsets: IndexSet, to destination: Int) {
        shared.moveTabs(from: offsets, to: destination, in: shared.presentation())
    }

    mutating func moveTile(_ page: ScreenId, to target: ScreenId) { shared.moveGridPage(page, to: target) }
}

private struct PageLayoutKey: EnvironmentKey {
    static let defaultValue = Binding.constant(PageLayout())
}

private struct OpenSettingsKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private struct PageTabLimitKey: EnvironmentKey {
    static let defaultValue = 5
}

/// Routes shared grid buttons through the NavigationStack that actually owns the Pages screen.
struct PageNavigation {
    let path: Binding<NavigationPath>

    func open(_ page: ScreenId) { path.wrappedValue.append(PageRoute.page(page)) }
}

struct SettingsNavigation {
    var path = NavigationPath()
    var editMode: EditMode = .inactive
}

private struct SettingsNavigationKey: EnvironmentKey {
    static let defaultValue = Binding.constant(SettingsNavigation())
}

extension EnvironmentValues {
    @Entry var pageSession: PageSession?
    @Entry var pageNavigation: PageNavigation?

    var pageTabLimit: Int {
        get { self[PageTabLimitKey.self] }
        set { self[PageTabLimitKey.self] = newValue }
    }

    var pageLayout: Binding<PageLayout> {
        get { self[PageLayoutKey.self] }
        set { self[PageLayoutKey.self] = newValue }
    }

    var openSettings: () -> Void {
        get { self[OpenSettingsKey.self] }
        set { self[OpenSettingsKey.self] = newValue }
    }

    var settingsNavigation: Binding<SettingsNavigation> {
        get { self[SettingsNavigationKey.self] }
        set { self[SettingsNavigationKey.self] = newValue }
    }
}

/// Scene-owned state survives a native tab host refresh, independently for each stack.
@MainActor @Observable
final class PageSession {
    var path = NavigationPath()
    @ObservationIgnored lazy var host = HostPageState()
    @ObservationIgnored lazy var source = SourcePageState()
    @ObservationIgnored lazy var ping = PingPageState()
    @ObservationIgnored lazy var interfaces = InterfacePageState()
    @ObservationIgnored lazy var device = DevicePageState()
}

enum PageRoute: Hashable {
    case page(ScreenId)
    case pingHistory
    case pingResult(NSManagedObjectID)
    case hostSectionOrder
    case scheduledQueries
    case notifications
    case appIcon
    case credits
    case creditUsage
    case dataFeeds
}
