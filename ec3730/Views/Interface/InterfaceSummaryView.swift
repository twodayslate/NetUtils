import NetUtils
import SwiftUI

struct InterfaceSummaryView: View {
    let interface: NetworkInterfaceSnapshot
    let isSelected: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(interface.name)
                        .font(.headline.monospaced())
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                let ipv4 = interface.addresses(for: .ipv4)
                let ipv6 = interface.addresses(for: .ipv6)
                ForEach(ipv4 + ipv6, id: \.self) { address in
                    InterfaceAddressText(address: address, interfaceName: interface.name, location: .summary)
                }
                if ipv4.isEmpty, ipv6.isEmpty {
                    Text("No addresses assigned")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(16)
            .background(.background, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
            .transformAnchorPreference(key: InterfaceBoundsPreference.self, value: .bounds) { frames, bounds in
                frames[InterfaceElementKey(name: interface.name, address: nil, location: .summary)] = bounds
            }
            // Keep the source layout mounted so returning preserves the exact scroll position.
            .opacity(isSelected ? 0 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("interface-details-\(interface.name)")
    }
}

struct InterfaceAddressText: View {
    let address: String
    let interfaceName: String
    let location: InterfaceElementKey.Location
    var isHidden = false

    var body: some View {
        InterfaceAddressLabel(address: address)
            .anchorPreference(key: InterfaceBoundsPreference.self, value: .bounds) {
                [InterfaceElementKey(name: interfaceName, address: address, location: location): $0]
            }
            .opacity(isHidden ? 0 : 1)
    }
}

struct InterfaceAddressLabel: View {
    let address: String

    var body: some View {
        Text(address)
            .font(.subheadline.monospaced())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct InterfaceAddressesView: View {
    let interface: NetworkInterfaceSnapshot
    let isAnimatingAddresses: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InterfaceAddressFamilyView(title: "IPv4", addresses: interface.addresses(for: .ipv4),
                                       interfaceName: interface.name, isAnimatingAddresses: isAnimatingAddresses)
            InterfaceAddressFamilyView(title: "IPv6", addresses: interface.addresses(for: .ipv6),
                                       interfaceName: interface.name, isAnimatingAddresses: isAnimatingAddresses)
        }
        .textSelection(.enabled)
    }
}

private struct InterfaceAddressFamilyView: View {
    let title: LocalizedStringKey
    let addresses: [String]
    let interfaceName: String
    let isAnimatingAddresses: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            if addresses.isEmpty {
                Text("Not assigned")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(addresses, id: \.self) { address in
                    InterfaceAddressText(address: address, interfaceName: interfaceName, location: .detail,
                                         isHidden: isAnimatingAddresses)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InterfaceStatisticsView: View {
    let statistics: InterfaceStatistics?
    let systemBootDate: Date?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), alignment: .topLeading),
                            count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            InterfaceMetricView(title: "Link Speed", value: InterfaceDisplayFormat.linkSpeed(statistics?.linkSpeed))
            InterfaceMetricView(title: "Statistics Since",
                                value: systemBootDate == nil ? String(localized: "Unavailable") : String(localized: "System boot"),
                                detail: systemBootDate?.formatted(.relative(presentation: .numeric)))
            InterfaceMetricView(title: "Bytes Sent", value: InterfaceDisplayFormat.bytes(statistics?.bytesSent))
            InterfaceMetricView(title: "Bytes Received", value: InterfaceDisplayFormat.bytes(statistics?.bytesReceived))
            InterfaceMetricView(title: "Packets Sent", value: InterfaceDisplayFormat.count(statistics?.packetsSent))
            InterfaceMetricView(title: "Packets Received", value: InterfaceDisplayFormat.count(statistics?.packetsReceived))
            InterfaceMetricView(title: "Packets Sent Error", value: InterfaceDisplayFormat.count(statistics?.sentErrors))
            InterfaceMetricView(title: "Packets Received Error", value: InterfaceDisplayFormat.count(statistics?.receivedErrors))
        }
    }
}

private struct InterfaceMetricView: View {
    let title: LocalizedStringKey
    let value: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .textSelection(.enabled)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct InterfaceFlagStrip: View {
    let interface: NetworkInterfaceSnapshot
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4),
                                 count: dynamicTypeSize.isAccessibilitySize ? 3 : 9), spacing: 10) {
            ForEach(InterfaceFlag.allCases) { flag in
                VStack(spacing: 6) {
                    Text(flag.rawValue)
                        .font(.caption2.monospaced().weight(.medium))
                        .foregroundStyle(.secondary)
                    InterfaceFlagIndicator(isEnabled: interface.isEnabled(flag))
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct InterfaceFlagIndicator: View {
    let isEnabled: Bool?

    var body: some View {
        Image(systemName: isEnabled.map { $0 ? "checkmark.circle.fill" : "circle" } ?? "questionmark.circle")
            .foregroundStyle(isEnabled == true ? Color.accentColor : Color.secondary)
            .accessibilityLabel(isEnabled.map { $0 ? "Enabled" : "Disabled" } ?? "Unavailable")
    }
}

struct InterfaceFlagsView: View {
    let interface: NetworkInterfaceSnapshot
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(InterfaceFlag.allCases) { flag in
                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(flag.rawValue)
                            .font(.subheadline.monospaced().weight(.semibold))
                            .foregroundStyle(.tint)
                        Text(flag.explanation)
                            .font(.subheadline)
                    }
                    Spacer(minLength: 0)
                    InterfaceFlagIndicator(isEnabled: interface.isEnabled(flag))
                        .font(.title3)
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
            }
            .navigationTitle("Interface Flags (\(interface.name))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }
}

enum InterfaceDisplayFormat {
    static func report(_ interfaces: [NetworkInterfaceSnapshot], wifiInterfaces: Set<String>, systemBootDate: Date?) -> String {
        interfaces.map { interface in
            let statistics = interface.statistics
            let flags = InterfaceFlag.allCases.map { flag in
                let state = interface.isEnabled(flag).map { $0 ? String(localized: "Yes") : String(localized: "No") }
                    ?? String(localized: "Unavailable")
                return "\(flag.rawValue): \(state) — \(String(localized: flag.explanation))"
            }.joined(separator: "\n")
            return """
            \(interface.name) · \(String(localized: interface.kind(wifiInterfaces: wifiInterfaces)))
            \(String(localized: "Up")): \(interface.isUp ? String(localized: "Yes") : String(localized: "No"))
            IPv4: \(interface.addresses(for: .ipv4).joined(separator: ", "))
            IPv6: \(interface.addresses(for: .ipv6).joined(separator: ", "))
            \(String(localized: "Link Speed")): \(linkSpeed(statistics?.linkSpeed))
            \(String(localized: "Statistics Since")): \(systemBootDate?.formatted() ?? String(localized: "Unavailable"))
            \(String(localized: "Bytes Sent")): \(bytes(statistics?.bytesSent))
            \(String(localized: "Bytes Received")): \(bytes(statistics?.bytesReceived))
            \(String(localized: "Packets Sent")): \(count(statistics?.packetsSent))
            \(String(localized: "Packets Received")): \(count(statistics?.packetsReceived))
            \(String(localized: "Packets Sent Error")): \(count(statistics?.sentErrors))
            \(String(localized: "Packets Received Error")): \(count(statistics?.receivedErrors))
            \(flags)
            """
        }.joined(separator: "\n\n")
    }

    static func count(_ value: UInt64?) -> String {
        value?.formatted() ?? String(localized: "Unavailable")
    }

    static func bytes(_ value: UInt64?) -> String {
        guard let value else { return String(localized: "Unavailable") }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .decimal
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(clamping: value))
    }

    static func linkSpeed(_ value: UInt64?) -> String {
        guard let value, value > 0 else { return String(localized: "Unavailable") }
        let speed = (Double(value) / 1_000_000).formatted(.number.precision(.fractionLength(0 ... 2)))
        return "\(speed) Mbps"
    }
}
