import SwiftUI

struct InterfaceConnectionBarView: View {
    @ObservedObject var model: ReachabilityModel

    var body: some View {
        GlassCapsuleBar {
            HStack(spacing: 12) {
                connectionText
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, 14)
                Spacer(minLength: 8)
                ConnectionStatusDot(isConnected: model.connectionAvailable)
                    .padding(.trailing, 14)
            }
            .frame(minHeight: 44)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("connection-status")
    }

    @ViewBuilder var connectionText: some View {
        switch model.connection {
        case .cellular:
            Text("Connected via cellular")
        case .wifi:
            if let ssid = model.ssid {
                Text("Connected via WiFi on \(ssid)")
            } else {
                Text("Connected via WiFi")
            }
        case .unavailable:
            Text("Network is unavailable")
        }
    }
}

private struct ConnectionStatusDot: View {
    var isConnected: Bool

    var body: some View {
        Group {
            if #available(iOS 26, *) {
                Color.clear
                    .frame(width: 22, height: 22)
                    .glassEffect(.regular.tint(isConnected ? .green : nil), in: .circle)
            } else {
                Circle()
                    .fill(isConnected ? Color.green : Color.clear)
                    .frame(width: 22, height: 22)
            }
        }
        .overlay {
            Circle()
                .strokeBorder(isConnected ? Color.clear : Color.secondary, lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}
