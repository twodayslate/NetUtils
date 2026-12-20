import CoreData
import SwiftUI

struct PageLayout: Equatable, RawRepresentable {
    static let defaultsKey = "pageLayout"

    private(set) var order = ScreenId.allPages
    private var visible: Set<ScreenId> = [.host, .connectivity, .ping, .scanner, .pages]
    private(set) var tiles = ScreenId.featurePages

    init() {}

    init(rawValue: String) {
        guard !rawValue.isEmpty else { return }
        let sections = rawValue.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard let tabs = sections.first else { return }
        var restored: [ScreenId] = []
        for token in tabs.split(separator: ",") {
            let hidden = token.hasPrefix("-")
            let id = hidden ? String(token.dropFirst()) : String(token)
            guard let page = ScreenId.allPages.first(where: { $0.pageID == id }),
                  !restored.contains(page) else { continue }
            restored.append(page)
            if hidden { visible.remove(page) } else { visible.insert(page) }
        }
        order = restored + order.filter { !restored.contains($0) }
        // Preserve explicit tab choices made before Scanner was introduced.
        if !restored.contains(.scanner) { visible.remove(.scanner) }
        if !visible.contains(.settings) { visible.insert(.pages) }

        if sections.count == 2 {
            var restoredTiles: [ScreenId] = []
            for id in sections[1].split(separator: ",") {
                guard let page = ScreenId.featurePages.first(where: { $0.pageID == id }),
                      !restoredTiles.contains(page) else { continue }
                restoredTiles.append(page)
            }
            tiles = restoredTiles + tiles.filter { !restoredTiles.contains($0) }
        }
    }

    var rawValue: String {
        order.map { (isVisible($0) ? "" : "-") + $0.pageID }.joined(separator: ",")
            + "|" + tiles.map(\.pageID).joined(separator: ",")
    }

    var navigationPage: ScreenId {
        isVisible(.pages) ? .pages : .settings
    }

    var tabs: [ScreenId] {
        order.filter(isVisible)
    }

    func tabs(limit: Int) -> [ScreenId] {
        var tabs = tabs
        // Overflow reserves the last slot for More. Keep the launcher accessible.
        if tabs.count > limit, limit > 1,
           let index = tabs.firstIndex(of: navigationPage), index >= limit - 1 {
            tabs.swapAt(limit - 2, index)
        }
        return tabs
    }

    func overflowPages(limit: Int) -> [ScreenId] {
        let tabs = tabs(limit: limit)
        return tabs.count > limit ? Array(tabs.dropFirst(max(0, limit - 1))) : []
    }

    var hiddenPages: [ScreenId] {
        order.filter { !isVisible($0) }
    }

    func isVisible(_ page: ScreenId) -> Bool {
        visible.contains(page)
    }

    func canHide(_ page: ScreenId) -> Bool {
        switch page {
        case .pages: return isVisible(.settings)
        case .settings: return isVisible(.pages)
        default: return true
        }
    }

    mutating func setVisible(_ show: Bool, for page: ScreenId) {
        if show {
            visible.insert(page)
        } else if canHide(page) {
            visible.remove(page)
        }
    }

    mutating func setTabs(_ pages: [ScreenId]) {
        let pages = pages.filter { ScreenId.allPages.contains($0) }
        visible = Set(pages)
        if !visible.contains(.settings) { visible.insert(.pages) }
        order = pages + order.filter { !pages.contains($0) }
    }

    mutating func moveTabs(from offsets: IndexSet, to destination: Int) {
        order.move(fromOffsets: offsets, toOffset: destination)
    }

    mutating func moveTile(_ page: ScreenId, to target: ScreenId) {
        guard let source = tiles.firstIndex(of: page),
              let destination = tiles.firstIndex(of: target) else { return }
        tiles.remove(at: source)
        tiles.insert(page, at: destination)
    }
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

struct SettingsNavigation {
    var path = NavigationPath()
    var editMode: EditMode = .inactive
}

private struct SettingsNavigationKey: EnvironmentKey {
    static let defaultValue = Binding.constant(SettingsNavigation())
}

extension EnvironmentValues {
    @Entry var pageSession: PageSession?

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
    case interface(name: String, address: String?, family: Int)
    case hostSectionOrder
    case appIcon
    case dataFeeds
}
