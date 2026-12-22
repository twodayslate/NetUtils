import Darwin
import Foundation
import NetUtils

/// One physical or virtual interface, with all of its IP addresses and one set of counters.
struct NetworkInterfaceSnapshot: Identifiable {
    let name: String
    var addresses: [Interface] = []
    var flags: UInt32?
    var statistics: InterfaceStatistics?

    var id: String { name }
    var isUp: Bool { flags.map { $0 & UInt32(IFF_UP) != 0 } ?? addresses.contains(where: \.isUp) }

    var supportsMulticast: Bool? {
        if let flags { return flags & UInt32(IFF_MULTICAST) != 0 }
        guard !addresses.isEmpty else { return nil }
        return addresses.contains(where: \.supportsMulticast)
    }

    private var displayOrder: Int {
        guard isUp else { return 4 }
        if isEnabled(.loopback) == true { return 1 }
        if addresses(for: .ipv4).contains(where: { !$0.hasPrefix("169.254.") }) { return 0 }
        return addresses.isEmpty ? 3 : 2
    }

    func isEnabled(_ flag: InterfaceFlag) -> Bool? {
        flags.map { $0 & flag.mask != 0 }
    }

    func addresses(for family: Interface.Family) -> [String] {
        Array(Set(addresses.filter { $0.family == family }.compactMap(\.address))).sorted()
    }

    func kind(wifiInterfaces: Set<String>) -> LocalizedStringResource {
        if isEnabled(.loopback) == true { return "Loopback" }
        if wifiInterfaces.contains(name) { return "Wi-Fi" }
        if name.hasPrefix("pdp_ip") { return "Cellular" }
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") { return "Tunnel" }
        if name.hasPrefix("awdl") { return "Wi-Fi Peer-to-Peer" }
        if name.hasPrefix("llw") { return "Low-Latency Wi-Fi" }
        if name.hasPrefix("en") { return "Ethernet" }
        if name.hasPrefix("bridge") { return "Bridge" }
        if isEnabled(.pointToPoint) == true { return "Point-to-Point" }
        return "Network"
    }

    static func grouped(
        addresses: [Interface],
        linkInterfaces: [String: UInt32],
        statistics: [String: InterfaceStatistics]
    ) -> [Self] {
        let groupedAddresses = Dictionary(grouping: addresses, by: \.name)
        let names = Set(groupedAddresses.keys).union(linkInterfaces.keys)
        return names.map { name in
            Self(name: name, addresses: groupedAddresses[name] ?? [],
                 flags: linkInterfaces[name], statistics: statistics[name])
        }.sorted {
            if $0.displayOrder != $1.displayOrder { return $0.displayOrder < $1.displayOrder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    static func capture(addresses: [Interface]) -> [Self] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }

        var linkInterfaces: [String: UInt32] = [:]
        var cursor = head
        while let pointer = cursor {
            let entry = pointer.pointee
            cursor = entry.ifa_next
            guard let address = entry.ifa_addr, address.pointee.sa_family == AF_LINK else { continue }
            linkInterfaces[String(cString: entry.ifa_name)] = entry.ifa_flags
        }

        let countersByIndex = InterfaceStatistics.capture()
        let statistics = Dictionary(uniqueKeysWithValues: linkInterfaces.keys.compactMap { name in
            countersByIndex[if_nametoindex(name)].map { (name, $0) }
        })
        return grouped(addresses: addresses, linkInterfaces: linkInterfaces, statistics: statistics)
    }
}

struct InterfaceStatistics {
    // Darwin routing message constants are not exported by the iOS SDK's Swift module.
    private static let routingMessageVersion: UInt8 = 5
    private static let interfaceInfoMessageType: UInt8 = 0x12
    let bytesSent: UInt64
    let bytesReceived: UInt64
    let packetsSent: UInt64
    let packetsReceived: UInt64
    let sentErrors: UInt64
    let receivedErrors: UInt64
    let linkSpeed: UInt64

    init(data: if_data64) {
        bytesSent = data.ifi_obytes
        bytesReceived = data.ifi_ibytes
        packetsSent = data.ifi_opackets
        packetsReceived = data.ifi_ipackets
        sentErrors = data.ifi_oerrors
        receivedErrors = data.ifi_ierrors
        linkSpeed = data.ifi_baudrate
    }

    /// NET_RT_IFLIST2 supplies 64-bit counters; getifaddrs only supplies 32-bit counters on Darwin.
    static func capture() -> [UInt32: Self] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return [:] }
        var data = Data(count: length)
        let result = data.withUnsafeMutableBytes { buffer in
            sysctl(&mib, UInt32(mib.count), buffer.baseAddress, &length, nil, 0)
        }
        guard result == 0, length <= data.count else { return [:] }
        return decode(Data(data.prefix(length)))
    }

    static func decode(_ data: Data) -> [UInt32: Self] {
        data.withUnsafeBytes { buffer in
            var result: [UInt32: Self] = [:]
            var offset = 0
            while offset + 4 <= buffer.count {
                let length = Int(buffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard length >= 4, length <= buffer.count - offset else { break }
                let version = buffer[offset + 2]
                let type = buffer[offset + 3]
                if version == routingMessageVersion, type == interfaceInfoMessageType,
                   length >= MemoryLayout<if_msghdr2>.size {
                    let message = buffer.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    result[UInt32(message.ifm_index)] = Self(data: message.ifm_data)
                }
                offset += length
            }
            return result
        }
    }
}

enum InterfaceFlag: String, CaseIterable, Identifiable {
    case broadcast = "BRC"
    case loopback = "LPB"
    case pointToPoint = "P2P"
    case running = "RUN"
    case noARP = "NRP"
    case promiscuous = "ALP"
    case allMulticast = "ALM"
    case transmitting = "TRS"
    case simplex = "SPX"

    var id: String { rawValue }

    var mask: UInt32 {
        switch self {
        case .broadcast: UInt32(IFF_BROADCAST)
        case .loopback: UInt32(IFF_LOOPBACK)
        case .pointToPoint: UInt32(IFF_POINTOPOINT)
        case .running: UInt32(IFF_RUNNING)
        case .noARP: UInt32(IFF_NOARP)
        case .promiscuous: UInt32(IFF_PROMISC)
        case .allMulticast: UInt32(IFF_ALLMULTI)
        case .transmitting: UInt32(IFF_OACTIVE)
        case .simplex: UInt32(IFF_SIMPLEX)
        }
    }

    var explanation: LocalizedStringResource {
        switch self {
        case .broadcast: "Has a valid broadcast address"
        case .loopback: "Interface is a loopback network"
        case .pointToPoint: "Interface is a point-to-point link"
        case .running: "Necessary resources are allocated for this interface"
        case .noARP: "Interface does not use address resolution protocol (No ARP)"
        case .promiscuous: "Interface receives all packets (promiscuous mode)"
        case .allMulticast: "Interface receives all multicast packets"
        case .transmitting: "Transmission is in progress"
        case .simplex: "Interface cannot hear its own transmissions"
        }
    }
}
