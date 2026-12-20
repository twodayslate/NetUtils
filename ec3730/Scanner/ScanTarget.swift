import Darwin
import Foundation

struct ScanIPAddress: Equatable, Sendable {
    let bytes: [UInt8]
    let family: Int32

    init?(address: UnsafePointer<sockaddr>) {
        switch Int32(address.pointee.sa_family) {
        case AF_INET:
            family = AF_INET
            bytes = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) }
            }
        case AF_INET6:
            family = AF_INET6
            bytes = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) }
            }
        default: return nil
        }
    }

    init?(literal: String) {
        var address4 = in_addr()
        var address6 = in6_addr()
        let host = literal.split(separator: "%").first.map(String.init) ?? literal
        if inet_pton(AF_INET, host, &address4) == 1 {
            family = AF_INET
            bytes = withUnsafeBytes(of: address4) { Array($0) }
        } else if inet_pton(AF_INET6, host, &address6) == 1 {
            family = AF_INET6
            bytes = withUnsafeBytes(of: address6) { Array($0) }
        } else {
            return nil
        }
    }

    var isUnicast: Bool {
        if family == AF_INET {
            return bytes[0] != 0 && bytes[0] < 224 && bytes != [255, 255, 255, 255]
        }
        return bytes.first != 0xFF && bytes.contains(where: { $0 != 0 })
    }

    var isLoopback: Bool {
        family == AF_INET ? bytes[0] == 127 : bytes == Array(repeating: 0, count: 15) + [1]
    }

    func isOnSubnet(address: ScanIPAddress, mask: ScanIPAddress) -> Bool {
        guard family == address.family, family == mask.family, isUnicast,
              mask.bytes.contains(where: { $0 != 0 }) else { return false }
        let matches = zip(zip(bytes, address.bytes), mask.bytes).allSatisfy {
            ($0.0.0 & $0.1) == ($0.0.1 & $0.1)
        }
        // Do not send probes to IPv4 network or directed-broadcast addresses.
        if family == AF_INET, mask.bytes != [255, 255, 255, 255] {
            let hostBits = zip(bytes, mask.bytes).map { $0 & ~$1 }
            if hostBits.allSatisfy({ $0 == 0 }) || zip(hostBits, mask.bytes).allSatisfy({ $0 == ~$1 }) {
                return false
            }
        }
        return matches
    }
}

struct ScanLocalNetwork: Sendable {
    let address: ScanIPAddress
    let mask: ScanIPAddress
    let interfaceIndex: UInt32

    static func connected() -> [ScanLocalNetwork] {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0 else { return [] }
        defer { freeifaddrs(interfaces) }
        var networks: [ScanLocalNetwork] = []
        var current = interfaces
        while let interface = current {
            defer { current = interface.pointee.ifa_next }
            let flags = interface.pointee.ifa_flags
            guard flags & UInt32(IFF_UP) != 0, flags & UInt32(IFF_POINTOPOINT) == 0,
                  flags & UInt32(IFF_BROADCAST | IFF_LOOPBACK) != 0,
                  let rawAddress = interface.pointee.ifa_addr, let rawMask = interface.pointee.ifa_netmask,
                  let address = ScanIPAddress(address: rawAddress), let mask = ScanIPAddress(address: rawMask) else { continue }
            networks.append(ScanLocalNetwork(address: address, mask: mask,
                                             interfaceIndex: if_nametoindex(interface.pointee.ifa_name)))
        }
        return networks
    }
}

struct ScanTarget: Codable, Sendable, Equatable {
    let hostname: String
    let address: String
    let family: String
    var interfaceIndex: UInt32 = 0

    static func resolve(host: String, family: ScanAddressFamily) async throws -> ScanTarget {
        try Task.checkCancellation()
        let target: ScanTarget = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { try continuation.resume(returning: resolveBlocking(host: host, family: family)) } catch { continuation.resume(throwing: error) }
            }
        }
        try Task.checkCancellation()
        return target
    }

    private static func resolveBlocking(host: String, family: ScanAddressFamily) throws -> ScanTarget {
        var hints = addrinfo()
        hints.ai_family = family == .ipv4 ? AF_INET : family == .ipv6 ? AF_INET6 : AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var addresses: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, nil, &hints, &addresses)
        guard status == 0 else { throw ScanInputError.resolutionFailed(String(cString: gai_strerror(status))) }
        defer { freeaddrinfo(addresses) }

        let networks = ScanLocalNetwork.connected()
        var targets: [ScanTarget] = []
        var current = addresses
        while let entry = current {
            defer { current = entry.pointee.ai_next }
            guard let rawAddress = entry.pointee.ai_addr, let ipAddress = ScanIPAddress(address: rawAddress) else { continue }
            let scope = ipAddress.family == AF_INET6
                ? rawAddress.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_scope_id } : 0
            let network = networks.first {
                (scope == 0 || scope == $0.interfaceIndex) && ipAddress.isOnSubnet(address: $0.address, mask: $0.mask)
            }
            guard ipAddress.isUnicast, ipAddress.isLoopback || network != nil else { throw ScanInputError.noLocalAddress }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(rawAddress, entry.pointee.ai_addrlen, &buffer, socklen_t(buffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            targets.append(ScanTarget(hostname: host, address: String(cString: buffer),
                                      family: ipAddress.family == AF_INET ? "IPv4" : "IPv6",
                                      interfaceIndex: scope == 0 ? network?.interfaceIndex ?? 0 : scope))
        }
        guard let target = targets.first(where: { $0.family == "IPv4" }) ?? targets.first else {
            throw ScanInputError.noLocalAddress
        }
        // Pin the numeric address so that subsequent connections cannot resolve elsewhere.
        return target
    }
}
