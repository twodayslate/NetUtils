import Reachability
import SwiftUI

enum ScreenId: CaseIterable, Codable, Hashable, Identifiable, View {
    case host
    case connectivity
    case ping
    case device
    case viewSource
    case settings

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
        case .settings:
            Settings()
        }
    }

    var id: Self {
        self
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
        case .settings:
            return "Settings"
        }
    }
}

private struct SelectedScreenKey: EnvironmentKey {
    static let defaultValue = Binding.constant(ScreenId.host)
}

extension EnvironmentValues {
    var selectedScreen: Binding<ScreenId> {
        get { self[SelectedScreenKey.self] }
        set { self[SelectedScreenKey.self] = newValue }
    }
}
