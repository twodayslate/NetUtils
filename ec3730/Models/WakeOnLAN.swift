import Darwin
import Foundation

struct WakeDevice: Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var macAddress = ""
    var address = "255.255.255.255"
    var port = "9"
    var requiresSecureOn = false
    /// Used only by the editor and packet sender; never encoded with the profile.
    var secureOnPassword = ""

    func validated() throws -> WakeDevice {
        var device = self
        device.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !device.name.isEmpty else { throw WakeOnLANError.name }
        let bytes = try WakeOnLAN.hexBytes(macAddress)
        guard bytes[0] & 1 == 0, bytes.contains(where: { $0 != 0 }) else {
            throw WakeOnLANError.macAddress
        }
        device.macAddress = bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
        device.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard WakeOnLAN.isValidDestination(device.address) else {
            throw WakeOnLANError.address
        }
        let portText = port.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !portText.isEmpty, portText.utf8.allSatisfy({ (48 ... 57).contains($0) }),
              let portNumber = UInt16(portText), portNumber > 0 else { throw WakeOnLANError.port }
        device.port = String(portNumber)
        device.secureOnPassword = secureOnPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !device.secureOnPassword.isEmpty {
            guard let password = try? WakeOnLAN.hexBytes(device.secureOnPassword) else {
                throw WakeOnLANError.password
            }
            device.secureOnPassword = password.map { String(format: "%02X", $0) }.joined(separator: ":")
            device.requiresSecureOn = true
        }
        return device
    }
}

extension WakeDevice: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, macAddress, address, port, requiresSecureOn
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        macAddress = try values.decode(String.self, forKey: .macAddress)
        address = try values.decode(String.self, forKey: .address)
        port = try values.decode(String.self, forKey: .port)
        requiresSecureOn = try values.decodeIfPresent(Bool.self, forKey: .requiresSecureOn) ?? false
    }
}

enum WakeOnLANError: LocalizedError, CustomLocalizedStringResourceConvertible {
    case name, macAddress, address, port, password
    case network(Int32)
    case incompleteSend
    case deviceNotFound, sendInProgress
    case storedDevices(String)
    case resolution(String)
    case missingPassword, unavailablePassword, passwordSaveFailed

    var errorDescription: String? {
        String(localized: localizedStringResource)
    }

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .name:
            return "Enter a name for this device."
        case .macAddress:
            return "Enter a device MAC address, such as 00:11:22:33:44:55."
        case .address:
            return "Enter a broadcast IPv4 address, device IPv4 address, or hostname."
        case .port:
            return """
            Enter a UDP port from 1 to 65535. Wake-on-LAN usually uses port 9 or 7.
            """
        case .password:
            return """
            Enter the six-byte SecureOn password as 12 hexadecimal digits, or leave it empty.
            """
        case let .network(code):
            if code == EACCES || code == EPERM {
                return """
                Allow NetUtils to access the Local Network in Settings, \
                check your Wi-Fi or Ethernet connection, then try again.
                """
            }
            return """
            Could not send the magic packet. Check your Wi-Fi or Ethernet connection and destination, \
            then try again. \(String(cString: strerror(code)))
            """
        case .incompleteSend:
            return "The complete magic packet could not be sent. Please try again."
        case .deviceNotFound:
            return """
            This device is no longer saved. Add it in NetUtils → Pages → Wake-on-LAN, then select it again.
            """
        case .sendInProgress:
            return "A magic packet is already being sent. Try again in a moment."
        case let .storedDevices(details):
            return """
            Saved wake-on-LAN devices could not be loaded. Open NetUtils to check your devices. \(details)
            """
        case let .resolution(host):
            return """
            Could not resolve \(host) to an IPv4 address. Check the hostname, DNS, and Local Network access.
            """
        case .missingPassword:
            return """
            This device requires a SecureOn password. Edit the device in NetUtils → Pages → Wake-on-LAN \
            and re-enter its password, or turn off Use SecureOn if the computer no longer requires it.
            """
        case .unavailablePassword:
            return """
            The SecureOn password is currently unavailable. Unlock this iPhone or iPad and try again. \
            Your saved devices have been kept.
            """
        case .passwordSaveFailed:
            return """
            The device changes and SecureOn password could not be saved together. \
            Re-enter the SecureOn password and try saving again.
            """
        }
    }
}

enum WakeOnLAN {
    static func isValidDestination(_ text: String) -> Bool {
        var address = in_addr()
        if inet_pton(AF_INET, text, &address) == 1 { return isUsableIPv4(address) }
        let host = text.hasSuffix(".") ? String(text.dropLast()) : text
        guard !host.isEmpty, host.utf8.count <= 253,
              !host.utf8.allSatisfy({ (48 ... 57).contains($0) || $0 == 46 }) else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-" &&
                label.utf8.allSatisfy {
                    (48 ... 57).contains($0) || (65 ... 90).contains($0) ||
                        (97 ... 122).contains($0) || $0 == 45
                }
        }
    }

    private static func isUsableIPv4(_ address: in_addr) -> Bool {
        address.s_addr != 0 && (UInt32(bigEndian: address.s_addr) & 0xF000_0000) != 0xE000_0000
    }

    /// Resolve on every send so a saved DDNS name follows its current IPv4 address.
    static func resolveDestination(_ text: String) throws -> in_addr {
        guard isValidDestination(text) else { throw WakeOnLANError.address }
        var address = in_addr()
        if inet_pton(AF_INET, text, &address) == 1 { return address }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_protocol = IPPROTO_UDP
        var result: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(text, nil, &hints, &result)
        guard status == 0, let first = result else { throw WakeOnLANError.resolution(text) }
        defer { freeaddrinfo(first) }
        var entry: UnsafeMutablePointer<addrinfo>? = first
        while let current = entry {
            entry = current.pointee.ai_next
            guard current.pointee.ai_family == AF_INET,
                  current.pointee.ai_addrlen >= MemoryLayout<sockaddr_in>.size,
                  let pointer = current.pointee.ai_addr else { continue }
            address = UnsafeRawPointer(pointer).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
            if isUsableIPv4(address) { return address }
        }
        throw WakeOnLANError.resolution(text)
    }

    /// Accept the common colon, hyphen, dotted, and unseparated six-byte formats.
    static func hexBytes(_ text: String) throws -> [UInt8] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups: [Substring]
        if text.contains(":") || text.contains("-") {
            let separator: Character = text.contains(":") ? ":" : "-"
            groups = text.split(separator: separator, omittingEmptySubsequences: false)
            guard groups.count == 6, groups.allSatisfy({ $0.count == 2 }) else {
                throw WakeOnLANError.macAddress
            }
        } else if text.contains(".") {
            groups = text.split(separator: ".", omittingEmptySubsequences: false)
            guard groups.count == 3, groups.allSatisfy({ $0.count == 4 }) else {
                throw WakeOnLANError.macAddress
            }
        } else {
            groups = [Substring(text)]
        }
        let digits = Array(groups.joined().utf8)
        guard digits.count == 12, digits.allSatisfy({
            (48 ... 57).contains($0) || (65 ... 70).contains($0) || (97 ... 102).contains($0)
        }) else { throw WakeOnLANError.macAddress }
        return try stride(from: 0, to: 12, by: 2).map { index in
            guard let pair = String(bytes: digits[index ..< index + 2], encoding: .utf8),
                  let byte = UInt8(pair, radix: 16) else {
                throw WakeOnLANError.macAddress
            }
            return byte
        }
    }

    static func magicPacket(for device: WakeDevice) throws -> Data {
        let device = try device.validated()
        guard !device.requiresSecureOn || !device.secureOnPassword.isEmpty else {
            throw WakeOnLANError.missingPassword
        }
        let macBytes = try hexBytes(device.macAddress)
        var packet = Data(repeating: 0xFF, count: 6)
        for _ in 0 ..< 16 {
            packet.append(contentsOf: macBytes)
        }
        if !device.secureOnPassword.isEmpty {
            try packet.append(contentsOf: hexBytes(device.secureOnPassword))
        }
        return packet
    }

    static func send(to device: WakeDevice) async throws {
        // DNS and BSD socket operations stay off the main actor. UDP has no wake acknowledgement.
        try await Task.detached(priority: .userInitiated) {
            let device = try device.validated()
            let packet = try magicPacket(for: device)
            let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard descriptor >= 0 else { throw WakeOnLANError.network(errno) }
            defer { close(descriptor) }

            var broadcast: Int32 = 1
            guard setsockopt(descriptor, SOL_SOCKET, SO_BROADCAST, &broadcast,
                             socklen_t(MemoryLayout.size(ofValue: broadcast))) == 0 else {
                throw WakeOnLANError.network(errno)
            }
            var timeout = timeval(tv_sec: 3, tv_usec: 0)
            guard setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout,
                             socklen_t(MemoryLayout.size(ofValue: timeout))) == 0 else {
                throw WakeOnLANError.network(errno)
            }
            var destination = sockaddr_in()
            destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            destination.sin_family = sa_family_t(AF_INET)
            destination.sin_addr = try resolveDestination(device.address)
            guard let port = UInt16(device.port) else { throw WakeOnLANError.port }
            destination.sin_port = port.bigEndian
            let sent = packet.withUnsafeBytes { bytes in
                withUnsafePointer(to: &destination) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                        sendto(descriptor, bytes.baseAddress, bytes.count, 0, address,
                               socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            guard sent >= 0 else { throw WakeOnLANError.network(errno) }
            guard sent == packet.count else { throw WakeOnLANError.incompleteSend }
        }.value
    }
}
