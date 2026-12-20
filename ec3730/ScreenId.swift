import Reachability
import SwiftUI

enum ScreenId: CaseIterable, Codable, Hashable, Identifiable, View {
    case host
    case connectivity
    case ping
    case device
    case viewSource
    case pages
    case settings

    static let featurePages: [ScreenId] = [.host, .connectivity, .ping, .device, .viewSource]
    static let allPages = featurePages + [.pages, .settings]

    var pageID: String {
        switch self {
        case .host: return "host"
        case .connectivity: return "connectivity"
        case .ping: return "ping"
        case .viewSource: return "viewSource"
        case .device: return "device"
        case .pages: return "pages"
        case .settings: return "settings"
        }
    }

    var body: some View {
        switch self {
        case .host:
            HostView()
        case .connectivity:
            InterfaceListView()
        case .ping:
            PingSwiftUIViewController()
        case .viewSource:
            SourceCardView()
        case .device:
            DeviceInfoView()
        case .pages:
            PagesView()
        case .settings:
            Settings()
        }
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
        case .viewSource:
            name = "Source"
        case .device:
            name = "Device"
        case .pages:
            return Image(systemName: isSelected ? "square.grid.2x2.fill" : "square.grid.2x2")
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
        case .viewSource:
            return "View Source"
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
