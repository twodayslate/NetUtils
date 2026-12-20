import Foundation
import Network

/// All connection state, deadlines, cancellation and continuations are confined to one queue.
final class ScanConnection: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "NetUtils.scanner.connections", qos: .userInitiated)
    private let target: ScanTarget
    private let port: UInt16
    private let transport: ScanTransport
    private let timeout: TimeInterval
    private let readDetails: Bool
    private var connection: NWConnection?
    private var continuation: CheckedContinuation<ScanPortResult?, Never>?
    private var deadline: DispatchWorkItem?
    private var completed = false
    private var cancelled = false
    private var started = DispatchTime.now()
    private var openResult: ScanPortResult?

    init(target: ScanTarget, port: UInt16, transport: ScanTransport,
         timeout: TimeInterval, readDetails: Bool) {
        self.target = target
        self.port = port
        self.transport = transport
        self.timeout = timeout
        self.readDetails = readDetails
    }

    func run() async -> ScanPortResult? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                Self.queue.async {
                    self.continuation = continuation
                    if self.cancelled {
                        self.finish(nil)
                    } else {
                        self.start()
                    }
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
        started = .now()
        let parameters: NWParameters = transport == .tcp ? .tcp : .udp
        parameters.prohibitedInterfaceTypes = [.cellular]
        let host: NWEndpoint.Host
        do {
            host = try target.connectionHost()
        } catch {
            finish(result(.unreachable, detail: error.localizedDescription))
            return
        }
        parameters.requiredInterface = host.interface
        let connection = NWConnection(host: host,
                                      port: NWEndpoint.Port(rawValue: port)!, using: parameters)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !completed else { return }
            switch state {
            case .ready: ready()
            case let .failed(error): fail(error)
            case let .waiting(error):
                if connection.currentPath?.unsatisfiedReason == .localNetworkDenied {
                    finish(result(.permissionDenied, detail: "Allow Local Network access in Settings to reach this device."))
                } else if case .posix(.ECONNREFUSED) = error {
                    fail(error)
                }
            case .cancelled: finish(nil)
            default: break
            }
        }
        let deadline = DispatchWorkItem { [weak self] in
            guard let self else { return }
            finish(openResult ?? result(.noReply, detail: transport == .udp
                    ? "No UDP reply. The port may be open, filtered, or ignoring this request."
                    : "The connection timed out. Filtering, packet loss, or an unavailable host can cause this."))
        }
        self.deadline = deadline
        Self.queue.asyncAfter(deadline: .now() + timeout, execute: deadline)
        connection.start(queue: Self.queue)
    }

    private func ready() {
        guard let connection else { return }
        if transport == .udp {
            connection.receiveMessage { [weak self] data, context, _, error in
                guard let self, !completed else { return }
                if let error { fail(error) } else if data != nil || context != nil {
                    var response = result(.open, detail: "Received a UDP reply (\(data?.count ?? 0) bytes).")
                    // UDP payloads can be binary. Do not misrepresent them as a version banner.
                    if let data { response.banner = data.prefix(64).map { String(format: "%02X", $0) }.joined(separator: " ") }
                    finish(response)
                }
            }
            connection.send(content: ScanServices.udpPayload(port: port), completion: .contentProcessed { [weak self] error in
                if let error { self?.fail(error) }
            })
            return
        }

        openResult = result(.open, detail: "The device accepted a TCP connection.")
        let httpPorts: Set<UInt16> = [80, 3000, 5000, 8000, 8080, 8081, 8888]
        guard readDetails else {
            finish(openResult)
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 2048) { [weak self] data, _, _, _ in
            guard let self, !completed else { return }
            if let data { openResult?.banner = ScanServices.readableBanner(data) }
            finish(openResult)
        }
        if httpPorts.contains(port) {
            let request = "HEAD / HTTP/1.0\r\nHost: \(target.hostname)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(request.utf8), completion: .contentProcessed { [weak self] error in
                if error != nil { self?.finish(self?.openResult) }
            })
        }
        // Do not make an open TCP port wait for a full probe timeout just for a banner.
        Self.queue.asyncAfter(deadline: .now() + min(timeout, 0.5)) { [weak self] in
            guard let self, !completed else { return }
            finish(openResult)
        }
    }

    private func fail(_ error: NWError) {
        guard !completed else { return }
        if let openResult { finish(openResult); return }
        let state: ScanPortState
        switch error {
        case .posix(.ECONNREFUSED): state = .closed
        case .posix(.ETIMEDOUT): state = .noReply
        case .posix(.EACCES), .posix(.EPERM): state = .permissionDenied
        case .posix(.ENETDOWN), .posix(.ENETUNREACH), .posix(.EHOSTUNREACH): state = .unreachable
        default: state = .failed
        }
        let detail = state == .closed ? "The connection was explicitly refused."
            : state == .permissionDenied ? "Network access was denied. Check Local Network permission in Settings."
            : error.localizedDescription
        finish(result(state, detail: detail))
    }

    private func result(_ state: ScanPortState, detail: String) -> ScanPortResult {
        ScanPortResult(port: port, transport: transport, state: state,
                       milliseconds: Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000,
                       detail: detail)
    }

    private func finish(_ result: ScanPortResult?) {
        guard !completed else { return }
        completed = true
        deadline?.cancel()
        deadline = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        let completion = continuation
        continuation = nil
        completion?.resume(returning: result)
    }
}
