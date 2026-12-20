import Foundation

enum ScanTransport: String, CaseIterable, Codable, Identifiable, Sendable {
    case tcp = "TCP"
    case udp = "UDP"
    var id: String {
        rawValue
    }
}

enum ScanProtocolSelection: String, CaseIterable, Identifiable {
    case tcp = "TCP"
    case udp = "UDP"
    case both = "TCP + UDP"
    var id: String {
        rawValue
    }

    var transports: [ScanTransport] {
        switch self {
        case .tcp: return [.tcp]
        case .udp: return [.udp]
        case .both: return [.tcp, .udp]
        }
    }
}

enum ScanPreset: String, CaseIterable, Identifiable {
    case common = "Common ports"
    case web = "Web services"
    case wellKnown = "Ports 1–1024"
    case all = "All ports"
    case custom = "Custom"
    var id: String {
        rawValue
    }

    func ports(for transport: ScanTransport) -> String {
        switch self {
        case .common:
            return transport == .tcp
                ? "21,22,23,25,53,80,110,135,139,143,443,445,465,587,993,995,1433,3306,3389,5432,5900,6379,8000,8080,8443,9100,32400"
                : "53,67,68,69,123,137,138,161,162,500,514,1900,4500,5353"
        case .web: return "80,443,3000,5000,5001,8000,8080,8081,8443,8888"
        case .wellKnown: return "1-1024"
        case .all: return "1-65535"
        case .custom: return ""
        }
    }
}

enum ScanTiming: String, CaseIterable, Identifiable, Codable, Sendable {
    case gentle = "Gentle"
    case normal = "Normal"
    case fast = "Fast"
    var id: String {
        rawValue
    }

    var concurrency: Int {
        switch self {
        case .gentle: return 4
        case .normal: return 16
        case .fast: return 32
        }
    }

    var timeout: TimeInterval {
        switch self {
        case .gentle: return 3
        case .normal: return 1.5
        case .fast: return 0.75
        }
    }
}

enum ScanAddressFamily: String, CaseIterable, Identifiable, Sendable {
    case automatic = "Automatic"
    case ipv4 = "IPv4"
    case ipv6 = "IPv6"
    var id: String {
        rawValue
    }
}

enum ScanInputError: LocalizedError {
    case missingHost
    case invalidHost
    case invalidPorts
    case noLocalAddress
    case interfaceUnavailable
    case resolutionFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingHost: return "Enter a device’s IP address or hostname."
        case .invalidHost: return "Enter a single hostname or IP address without a URL, port, or subnet range."
        case .invalidPorts: return "Use port numbers from 1 to 65535, separated by commas, or ranges such as 8000-8010."
        case .noLocalAddress: return "Choose a device on your connected local network, or this device’s loopback address."
        case .interfaceUnavailable: return "The selected network interface is no longer available. Refresh discovery and select the device again."
        case let .resolutionFailed(message): return "Couldn’t resolve this host: \(message)"
        }
    }
}

struct ScanConfiguration: Sendable {
    let host: String
    let ports: [ScanTransport: [UInt16]]
    var timing: ScanTiming = .normal
    var retries = 0
    var readServiceDetails = true
    var addressFamily: ScanAddressFamily = .automatic

    var count: Int {
        ports.values.reduce(0) { $0 + $1.count }
    }

    static func parsePorts(_ input: String) throws -> [UInt16] {
        var ports = Set<UInt16>()
        for token in input.split(separator: ",", omittingEmptySubsequences: false) {
            let bounds = token.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: "-", omittingEmptySubsequences: false)
            guard (1 ... 2).contains(bounds.count) else { throw ScanInputError.invalidPorts }
            let values = try bounds.map { bound -> UInt16 in
                let value = bound.trimmingCharacters(in: .whitespaces)
                guard !value.isEmpty, value.utf8.allSatisfy({ (48 ... 57).contains($0) }),
                      let port = UInt16(value), port > 0 else { throw ScanInputError.invalidPorts }
                return port
            }
            guard let first = values.first, let last = values.last, first <= last else {
                throw ScanInputError.invalidPorts
            }
            ports.formUnion(first ... last)
        }
        guard !ports.isEmpty else { throw ScanInputError.invalidPorts }
        return ports.sorted()
    }

    static func normalizedHost(_ input: String) throws -> String {
        var host = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { throw ScanInputError.missingHost }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        guard !host.isEmpty, !host.contains(where: { $0.isWhitespace || $0.isNewline }),
              !host.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !host.contains(where: { "/\\@?#[]".contains($0) }),
              !host.contains("://"), !host.contains(",") else { throw ScanInputError.invalidHost }
        if host.contains(":"), ScanIPAddress(literal: host) == nil { throw ScanInputError.invalidHost }
        return host
    }
}

enum ScanPortState: String, Codable, CaseIterable, Sendable {
    case open
    case closed
    case noReply
    case unreachable
    case failed
    case permissionDenied

    var title: String {
        switch self {
        case .open: return "Open"
        case .closed: return "Refused"
        case .noReply: return "No reply"
        case .unreachable: return "Unreachable"
        case .failed: return "Error"
        case .permissionDenied: return "Permission needed"
        }
    }
}

struct ScanPortResult: Codable, Identifiable, Sendable, Equatable {
    let port: UInt16
    let transport: ScanTransport
    let state: ScanPortState
    let milliseconds: Double
    var detail: String
    var banner: String?
    var attempts = 1

    var id: String {
        "\(transport.rawValue)/\(port)"
    }

    var serviceName: String {
        ScanServices.name(port: port, transport: transport)
    }
}

enum ScanServices {
    /// Conventional port names, not a claim that the service has been identified.
    static func name(port: UInt16, transport: ScanTransport) -> String {
        let names: [UInt16: String] = transport == .tcp ? [
            20: "FTP data", 21: "FTP", 22: "SSH", 23: "Telnet", 25: "SMTP", 53: "DNS",
            80: "HTTP", 110: "POP3", 111: "RPC", 135: "RPC", 139: "NetBIOS", 143: "IMAP",
            389: "LDAP", 443: "HTTPS", 445: "SMB", 465: "SMTPS", 587: "SMTP submission",
            631: "IPP", 636: "LDAPS", 993: "IMAPS", 995: "POP3S", 1433: "SQL Server",
            1883: "MQTT", 2049: "NFS", 3000: "Web development", 3306: "MySQL", 3389: "RDP",
            5000: "HTTP / NAS", 5001: "HTTPS / NAS", 5432: "PostgreSQL", 5900: "VNC",
            6379: "Redis", 8000: "HTTP alternate", 8080: "HTTP alternate", 8081: "HTTP alternate",
            8443: "HTTPS alternate", 8883: "MQTT TLS", 8888: "HTTP alternate", 9100: "Printing",
            27017: "MongoDB", 32400: "Plex",
        ] : [
            53: "DNS", 67: "DHCP server", 68: "DHCP client", 69: "TFTP", 123: "NTP",
            137: "NetBIOS name", 138: "NetBIOS datagram", 161: "SNMP", 162: "SNMP trap",
            500: "IKE", 514: "Syslog", 1900: "SSDP", 4500: "IPsec NAT", 5353: "mDNS",
        ]
        return names[port] ?? "Unknown service"
    }

    static func udpPayload(port: UInt16) -> Data {
        switch port {
        case 53:
            // A read-only DNS query for the root NS record.
            return Data([0x4E, 0x55, 0x01, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 1])
        case 123:
            var bytes = [UInt8](repeating: 0, count: 48)
            bytes[0] = 0x23 // NTP v4 client request.
            return Data(bytes)
        default: return Data()
        }
    }

    static func readableBanner(_ data: Data) -> String? {
        let text = String(decoding: data.prefix(2048), as: UTF8.self)
            .unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) || $0 == "\n" || $0 == "\t" }
        let value = String(String.UnicodeScalarView(text)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
