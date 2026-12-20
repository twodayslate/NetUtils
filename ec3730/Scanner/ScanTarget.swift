import Darwin
import dnssd
import Foundation
import Network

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

    /// A scoped numeric endpoint also provides the public NWInterface value needed by NWParameters.
    func connectionHost() throws -> NWEndpoint.Host {
        guard interfaceIndex != 0 else { return NWEndpoint.Host(address) }
        var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        guard if_indextoname(interfaceIndex, &name) != nil else { throw ScanInputError.interfaceUnavailable }
        let literal = address.split(separator: "%").first.map(String.init) ?? address
        let host = NWEndpoint.Host("\(literal)%\(String(cString: name))")
        guard host.interface?.index == Int(interfaceIndex) else { throw ScanInputError.interfaceUnavailable }
        return host
    }

    static func resolve(host: String, family: ScanAddressFamily, interfaceIndex: UInt32 = 0) async throws -> ScanTarget {
        try Task.checkCancellation()
        let lookupHost: String
        // Localhost is provided by the system resolver, not interface-scoped DNS-SD.
        let isLocalhost = ["localhost", "localhost."].contains(host.lowercased())
        if interfaceIndex != 0, ScanIPAddress(literal: host) == nil, !isLocalhost {
            lookupHost = try await ScopedScanAddressLookup(host: host, family: family, interfaceIndex: interfaceIndex).resolve()
        } else {
            lookupHost = host
        }
        let target: ScanTarget = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { try continuation.resume(returning: resolveBlocking(host: lookupHost, family: family, interfaceIndex: interfaceIndex)) } catch { continuation.resume(throwing: error) }
            }
        }
        try Task.checkCancellation()
        return ScanTarget(hostname: host, address: target.address, family: target.family, interfaceIndex: target.interfaceIndex)
    }

    private static func resolveBlocking(host: String, family: ScanAddressFamily, interfaceIndex: UInt32) throws -> ScanTarget {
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
            let matchingNetworks = networks.filter {
                (scope == 0 || scope == $0.interfaceIndex) && ipAddress.isOnSubnet(address: $0.address, mask: $0.mask)
            }
            guard ipAddress.isUnicast, ipAddress.isLoopback || !matchingNetworks.isEmpty else { throw ScanInputError.noLocalAddress }
            let network = matchingNetworks.first { interfaceIndex == 0 || $0.interfaceIndex == interfaceIndex }
            if interfaceIndex != 0, network == nil { continue }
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

/// Resolve a discovered hostname on the same interface that advertised it.
private final class ScopedScanAddressLookup: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "NetUtils.scanner.addresses")
    private let host: String
    private let family: ScanAddressFamily
    private let interfaceIndex: UInt32
    private var reference: DNSServiceRef?
    private var continuation: CheckedContinuation<String, Error>?
    private var deadline: DispatchWorkItem?
    private var cancelled = false
    private var completed = false

    init(host: String, family: ScanAddressFamily, interfaceIndex: UInt32) {
        self.host = host
        self.family = family
        self.interfaceIndex = interfaceIndex
    }

    func resolve() async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                Self.queue.async {
                    self.continuation = continuation
                    if self.cancelled { self.finish(.failure(CancellationError())) } else { self.start() }
                }
            }
        } onCancel: {
            Self.queue.async {
                self.cancelled = true
                if self.continuation != nil { self.finish(.failure(CancellationError())) }
            }
        }
    }

    private func start() {
        let protocols = DNSServiceProtocol(family == .ipv4 ? kDNSServiceProtocol_IPv4
            : family == .ipv6 ? kDNSServiceProtocol_IPv6 : kDNSServiceProtocol_IPv4 | kDNSServiceProtocol_IPv6)
        let status = DNSServiceGetAddrInfo(&reference, 0, interfaceIndex, protocols, host,
                                           { _, flags, interfaceIndex, error, _, address, _, context in
                                               guard let context else { return }
                                               let lookup = Unmanaged<ScopedScanAddressLookup>.fromOpaque(context).takeUnretainedValue()
                                               if error == kDNSServiceErr_NoSuchRecord, lookup.family == .automatic { return }
                                               guard error == kDNSServiceErr_NoError else { lookup.fail(error); return }
                                               // Unicast DNS can return interface 0 for an interface-scoped query.
                                               guard flags & kDNSServiceFlagsAdd != 0,
                                                     interfaceIndex == 0 || interfaceIndex == lookup.interfaceIndex,
                                                     let address else { return }
                                               var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                                               guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer,
                                                                 socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { return }
                                               lookup.finish(.success(String(cString: buffer)))
                                           }, Unmanaged.passUnretained(self).toOpaque())
        guard status == kDNSServiceErr_NoError, let reference else { fail(status); return }
        let queueStatus = DNSServiceSetDispatchQueue(reference, Self.queue)
        guard queueStatus == kDNSServiceErr_NoError else { fail(queueStatus); return }
        let deadline = DispatchWorkItem { [weak self] in self?.finish(.failure(URLError(.timedOut))) }
        self.deadline = deadline
        Self.queue.asyncAfter(deadline: .now() + 8, execute: deadline)
    }

    private func fail(_ code: DNSServiceErrorType) {
        finish(.failure(ScanInputError.resolutionFailed(code == kDNSServiceErr_PolicyDenied
                ? "Allow Local Network access in Settings."
                : "The hostname is unavailable on the selected network (\(code)).")))
    }

    private func finish(_ result: Result<String, Error>) {
        guard !completed else { return }
        completed = true
        deadline?.cancel()
        deadline = nil
        if let reference { DNSServiceRefDeallocate(reference) }
        reference = nil
        let completion = continuation
        continuation = nil
        completion?.resume(with: result)
    }
}
