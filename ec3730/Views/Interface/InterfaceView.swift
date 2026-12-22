import Foundation
import NetUtils
import SwiftUI
import SystemConfiguration.CaptiveNetwork
import UIKit

struct InterfaceView: View {
    @ObservedObject var model: ReachabilityModel
    let name: String
    let isAnimatingAddresses: Bool
    @State private var showsFlags = false

    private var interface: NetworkInterfaceSnapshot? {
        model.networkInterfaces.first { $0.name == name }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let interface {
                    InterfaceDetailSection("Addresses") {
                        InterfaceAddressesView(interface: interface, isAnimatingAddresses: isAnimatingAddresses)
                            .padding(.horizontal, 32)
                            .padding(.vertical, 12)
                    }
                    InterfaceDetailSection("Statistics") {
                        InterfaceStatisticsView(statistics: interface.statistics, systemBootDate: model.systemBootDate)
                            .padding(20)
                        Text("Counters are reported by the system and may reset when an interface restarts.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 16)
                    }
                    InterfaceDetailSection("Interface Flags") {
                        InterfaceFlagStrip(interface: interface)
                            .padding(20)
                        Button { showsFlags = true } label: {
                            Label("Flag Details", systemImage: "info.circle")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .padding(.horizontal, 20)
                        .accessibilityHint("Shows the meaning and state of all nine flags")
                        .accessibilityIdentifier("interface-flags-\(interface.name)")
                    }
                    InterfaceDetailSection("Interface") {
                        CopyCellType.row(title: "Name", content: name)
                        CopyCellType.row(title: "Type", content: String(localized: interface.kind(wifiInterfaces: model.wifiInterfaceNames)))
                        CopyCellType.row(title: "Up", content: interface.isUp ? "Yes" : "No")
                        CopyCellType.row(title: "Supports Multicast", content: interface.supportsMulticast.map {
                            $0 ? String(localized: "Yes") : String(localized: "No")
                        } ?? String(localized: "Unavailable"))
                    }
                    InterfaceDetailSection("Address Details") {
                        ForEach(interface.addresses) { address in
                            InterfaceAddressDetailView(interfaceName: name, address: address)
                        }
                    }
                }

                wifiInfo()

                let proxyKeys = [
                    (key: "FTPPassive", title: "FTP Passive"),
                    (key: "ExceptionsList", title: "Exceptions List"),
                    (key: "RTSPEnable", title: "RTSP"),
                    (key: "GopherEnable", title: "Gopher"),
                    (key: "HTTPEnable", title: "HTTP"),
                    (key: "FTPEnable", title: "FTP"),
                    (key: "HTTPSEnable", title: "HTTPS"),
                    (key: "HTTPSProxy", title: "HTTPS Proxy"),
                    (key: "ProxyAutoConfigEnable", title: "Proxy Auto Configuration"),
                    (key: "HTTPSPort", title: "HTTPS Port"),
                    (key: "SOCKSEnable", title: "SOCKS"),
                    (key: "ProxyAutoDiscoveryEnable", title: "Proxy Auto Discovery"),
                    (key: "HTTPProxy", title: "HTTP Proxy"),
                    (key: "ExcludeSimpleHostnames", title: "Excludes Simple Hostnames"),
                ]

                if let proxyInfo = proxyInformation {
                    ForEach(proxyKeys, id: \.key) { item in
                        proxyView(item, info: proxyInfo)
                    }
                }
            }
            .padding(.bottom, 20)
        }
        .background(Color(UIColor.systemBackground).opacity(isAnimatingAddresses ? 0 : 1))
        .transformAnchorPreference(key: InterfaceBoundsPreference.self, value: .bounds) { frames, bounds in
            frames[InterfaceElementKey(name: name, address: nil, location: .detail)] = bounds
        }
        .refreshable { model.reload() }
        .sheet(isPresented: $showsFlags) {
            if let interface { InterfaceFlagsView(interface: interface) }
        }
    }

    @ViewBuilder private func proxyView(_ item: (key: String, title: String), info proxyInfo: [String: Any?]) -> some View {
        if let value = proxyInfo[item.key] as? String {
            CopyCellType.row(title: item.title, content: value)
        } else if let values = proxyInfo[item.key] as? [String] {
            CopyCellType.multiple(title: item.title, contents: values.map { .content($0, style: .expandable) })
        } else if let value = proxyInfo[item.key] as? Int {
            CopyCellType.row(title: item.title, content: String(describing: value))
        } else if let value = proxyInfo[item.key] as? Bool {
            CopyCellType.row(title: item.title, content: value ? "Yes" : "No")
        } else if let value = proxyInfo[item.key] {
            CopyCellType.row(title: item.key, content: String(describing: value))
        }
    }

    @ViewBuilder func wifiInfo() -> some View {
        if isCurrentWifiInterface, let interfaceInfo = model.wifiInterfaceInfo {
            if let SSID = interfaceInfo[kCNNetworkInfoKeySSID as String] as? String {
                CopyCellType.row(title: "SSID", content: SSID)
            }
            if let BSSID = interfaceInfo[kCNNetworkInfoKeyBSSID as String] as? String {
                CopyCellType.row(title: "BSSID", content: BSSID)
            }
        }
    }

    var isCurrentWifiInterface: Bool {
        name == model.wifiInterface
    }

    var proxyInformation: [String: Any?]? {
        WiFi.proxySettings(for: name)
    }
}

private struct InterfaceAddressDetailView: View {
    let interfaceName: String
    let address: Interface

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CopyCellType.row(title: address.family.toString(), content: address.address ?? String(localized: "Unavailable"))
                .font(.subheadline.monospaced().weight(.semibold))
            if let netmask = address.netmask {
                CopyCellType.row(title: String(localized: "Netmask"), content: netmask)
                    .padding(.leading, 12)
            }
            if let broadcast = address.broadcastAddress {
                CopyCellType.row(title: String(localized: "Broadcast Address"), content: broadcast)
                    .padding(.leading, 12)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("interface-address-details-\(interfaceName)-\(address.address ?? String(address.id))")
    }
}

private struct InterfaceDetailSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 4)
            content
            Divider().padding(.leading, 20)
        }
    }
}
