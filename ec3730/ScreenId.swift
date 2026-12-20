import CoreData
import Reachability
import SwiftUI

enum ScreenId: CaseIterable, Codable, Hashable, Identifiable, View {
    case host
    case connectivity
    case ping
    case scanner
    case device
    case viewSource
    case wakeOnLAN
    case pages
    case settings

    static let featurePages: [ScreenId] = [.host, .connectivity, .ping, .scanner, .device, .viewSource, .wakeOnLAN]
    static let allPages = featurePages + [.pages, .settings]

    var pageID: String {
        switch self {
        case .host: return "host"
        case .connectivity: return "connectivity"
        case .ping: return "ping"
        case .scanner: return "scanner"
        case .viewSource: return "viewSource"
        case .wakeOnLAN: return "wakeOnLAN"
        case .device: return "device"
        case .pages: return "pages"
        case .settings: return "settings"
        }
    }

    var body: some View {
        ScreenContent(screen: self)
    }

    var id: Self {
        self
    }

    var tabImage: Image {
        tabImage(isSelected: false, connection: Reachability.shared.connection)
    }

    func tabImage(isSelected: Bool, connection: Reachability.Connection) -> Image {
        let name: String
        switch self {
        case .host:
            name = "Network"
        case .connectivity:
            name = connection == .wifi || connection == .cellular ? "Connected" : "Disconnected"
        case .ping:
            name = "Ping"
        case .scanner:
            return Image(systemName: isSelected ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right")
        case .viewSource:
            name = "Source"
        case .device:
            name = "Device"
        case .pages:
            return Image(systemName: isSelected ? "square.grid.2x2.fill" : "square.grid.2x2")
        case .wakeOnLAN:
            return Image(systemName: "power")
        case .settings:
            name = "Settings"
        }

        return Image(isSelected ? "\(name)_selected" : name).renderingMode(.template)
    }

    var title: String {
        switch self {
        case .host:
            return "Host"
        case .connectivity:
            return "Connectivity"
        case .ping:
            return "Ping"
        case .scanner:
            return "Scanner"
        case .viewSource:
            return "View Source"
        case .wakeOnLAN:
            return "Wake-on-LAN"
        case .device:
            return "Device"
        case .pages:
            return "Pages"
        case .settings:
            return "Settings"
        }
    }
}

private enum ScreenDefaults {
    static let selection = Binding.constant(ScreenId.host)
}

extension EnvironmentValues {
    @Entry var selectedScreen: Binding<ScreenId> = ScreenDefaults.selection
}

private struct ScreenContent: View {
    let screen: ScreenId
    @Environment(\.pageSession) private var providedSession
    @State private var fallbackSession = PageSession()
    private var session: PageSession {
        providedSession ?? fallbackSession
    }

    var body: some View {
        switch screen {
        case .host: HostView(draft: session.host)
        case .connectivity: InterfaceListView(state: session.interfaces)
        case .ping: PingSwiftUIViewController(draft: session.ping)
        case .scanner: ScannerView()
        case .viewSource: SourceCardView(draft: session.source)
        case .wakeOnLAN: WakeOnLANView()
        case .device: DeviceInfoView(state: session.device)
        case .pages: PagesView()
        case .settings: Settings()
        }
    }
}

struct PageRouteDestination: View {
    let route: PageRoute
    @Environment(\.pageSession) private var providedSession
    @Environment(\.managedObjectContext) private var context
    @State private var fallbackSession = PageSession()
    private var session: PageSession {
        providedSession ?? fallbackSession
    }

    var body: some View {
        switch route {
        case let .page(page): page
        case .pingHistory: PingSetList()
        case let .pingResult(id):
            if let entry = try? context.existingObject(with: id) as? PingSet {
                PingSetView(ping: entry)
            } else {
                Text("Ping result is no longer available.")
            }
        case let .interface(name, address, family):
            if let interface = session.interfaces.model.interfaces.first(where: {
                $0.name == name && $0.address == address && $0.family.rawValue == family
            }) {
                InterfaceView(model: session.interfaces.model, interface: interface)
            } else {
                Text("Interface is no longer available.")
            }
        case .hostSectionOrder: HostModelWrapperView(view: HostSectionOrganizerView())
        case .appIcon: AppIconChooser()
        case .dataFeeds: UIViewControllerView(DataFeedsTableViewController(style: .grouped))
        }
    }
}
