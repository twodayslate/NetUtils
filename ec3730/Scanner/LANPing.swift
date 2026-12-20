import Darwin
import Foundation

/// One ICMP echo on the selected interface. All socket state is confined to one queue.
final class LANPing: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "NetUtils.scanner.lan.pings")
    private let address: String
    private let interfaceIndex: UInt32
    private let timeout: TimeInterval
    private let payload: [UInt8]
    private var descriptor: Int32 = -1
    private var source: DispatchSourceRead?
    private var continuation: CheckedContinuation<LANHostResult?, Never>?
    private var deadline: DispatchWorkItem?
    private var cancelled = false
    private var completed = false
    private var started = DispatchTime.now()
    private var destination = sockaddr_in()

    init(address: String, interfaceIndex: UInt32, timeout: TimeInterval) {
        self.address = address
        self.interfaceIndex = interfaceIndex
        self.timeout = timeout
        var fingerprint = UUID().uuid
        payload = withUnsafeBytes(of: &fingerprint) { Array($0) }
    }

    func run() async -> LANHostResult? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                Self.queue.async {
                    self.continuation = continuation
                    if self.cancelled { self.finish(nil) } else { self.start() }
                }
            }
        } onCancel: {
            Self.queue.async {
                self.cancelled = true
                if self.continuation != nil { self.finish(nil) }
            }
        }
    }

    private func start() {
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        guard interfaceIndex != 0, inet_pton(AF_INET, address, &destination.sin_addr) == 1 else {
            finish(result(.failed, detail: "Choose an IPv4 device and a local network interface."))
            return
        }
        descriptor = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard descriptor >= 0 else { fail(); return }
        var boundInterface = interfaceIndex
        guard setsockopt(descriptor, IPPROTO_IP, IP_BOUND_IF, &boundInterface,
                         socklen_t(MemoryLayout<UInt32>.size)) == 0,
            fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { fail(); return }

        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: Self.queue)
        let socketDescriptor = descriptor
        source.setCancelHandler { Darwin.close(socketDescriptor) }
        source.setEventHandler { [weak self] in self?.receive() }
        self.source = source
        source.resume()

        let packet = Self.echoRequest(payload: payload)
        started = .now()
        let sent = withUnsafePointer(to: &destination) { destination in
            destination.withMemoryRebound(to: sockaddr.self, capacity: 1) { destination in
                packet.withUnsafeBytes { bytes in
                    sendto(descriptor, bytes.baseAddress, bytes.count, 0, destination,
                           socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == packet.count else { fail(); return }
        let deadline = DispatchWorkItem { [weak self] in
            guard let self else { return }
            finish(result(.noReply, detail: "No ping reply. The device may ignore ICMP or be unavailable."))
        }
        self.deadline = deadline
        Self.queue.asyncAfter(deadline: .now() + timeout, execute: deadline)
    }

    private func receive() {
        // Bound each callback so unrelated ICMP traffic cannot starve cancellation or deadlines.
        for _ in 0 ..< 16 {
            guard !completed else { return }
            var bytes = [UInt8](repeating: 0, count: 4096)
            var sender = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &sender) { sender in
                sender.withMemoryRebound(to: sockaddr.self, capacity: 1) { sender in
                    recvfrom(descriptor, &bytes, bytes.count, 0, sender, &length)
                }
            }
            if count < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                if errno == EINTR { continue }
                fail()
                return
            }
            guard sender.sin_family == sa_family_t(AF_INET),
                  sender.sin_addr.s_addr == destination.sin_addr.s_addr,
                  Self.isEchoReply(Array(bytes.prefix(count)), payload: payload) else { continue }
            finish(result(.replied, detail: "Received an ICMP echo reply."))
            return
        }
    }

    static func echoRequest(payload: [UInt8]) -> [UInt8] {
        let identifier = UInt16.random(in: .min ... .max)
        var bytes: [UInt8] = [8, 0, 0, 0, UInt8(identifier >> 8), UInt8(identifier & 255), 0, 1] + payload
        let checksum = checksum(bytes)
        bytes[2] = UInt8(checksum >> 8)
        bytes[3] = UInt8(checksum & 255)
        return bytes
    }

    static func isEchoReply(_ packet: [UInt8], payload: [UInt8]) -> Bool {
        var offset = 0
        if packet.first.map({ $0 >> 4 == 4 }) == true {
            guard packet.count >= 20, packet[9] == UInt8(IPPROTO_ICMP) else { return false }
            offset = Int(packet[0] & 15) * 4
            guard offset >= 20, offset <= packet.count else { return false }
        }
        let bytes = Array(packet.dropFirst(offset))
        return bytes.count == 8 + payload.count && bytes[0] == 0 && bytes[1] == 0
            && bytes[6] == 0 && bytes[7] == 1 && Array(bytes.dropFirst(8)) == payload && checksum(bytes) == 0
    }

    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        for index in stride(from: 0, to: bytes.count, by: 2) {
            sum += UInt32(bytes[index]) << 8
            if index + 1 < bytes.count { sum += UInt32(bytes[index + 1]) }
        }
        while sum >> 16 != 0 {
            sum = (sum & 0xFFFF) + (sum >> 16)
        }
        return ~UInt16(sum)
    }

    private func fail() {
        let message = String(cString: strerror(errno))
        finish(result(.failed, detail: "Couldn’t ping on the selected interface: \(message)"))
    }

    private func result(_ state: LANHostState, detail: String) -> LANHostResult {
        LANHostResult(address: address, state: state,
                      milliseconds: state == .replied
                          ? Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000 : nil,
                      detail: detail, interfaceIndex: interfaceIndex)
    }

    private func finish(_ result: LANHostResult?) {
        guard !completed else { return }
        completed = true
        deadline?.cancel()
        deadline = nil
        if let source {
            source.cancel()
            self.source = nil
        } else if descriptor >= 0 {
            Darwin.close(descriptor)
        }
        descriptor = -1
        let completion = continuation
        continuation = nil
        completion?.resume(returning: result)
    }
}
