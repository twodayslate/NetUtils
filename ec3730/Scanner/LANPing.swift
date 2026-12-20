import Foundation
import SwiftyPing

/// Adapts the app's existing ICMP implementation into one cancellable echo check.
final class LANPing: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "NetUtils.scanner.lan.pings")
    private let address: String
    private let timeout: TimeInterval
    private var pinger: SwiftyPing?
    private var continuation: CheckedContinuation<LANHostResult?, Never>?
    private var deadline: DispatchWorkItem?
    private var cancelled = false
    private var completed = false

    init(address: String, timeout: TimeInterval) {
        self.address = address
        self.timeout = timeout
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
        do {
            var configuration = PingConfiguration(interval: timeout, with: timeout)
            configuration.handleBackgroundTransitions = false
            configuration.haltAfterTarget = false
            let pinger = try SwiftyPing(ipv4Address: address, config: configuration, queue: Self.queue)
            self.pinger = pinger
            pinger.targetCount = 1
            pinger.observer = { [weak self] response in
                // SwiftyPing invokes observers synchronously. Release its callback before teardown.
                Self.queue.async {
                    guard let self, !self.completed else { return }
                    let state: LANHostState = response.error == nil ? .replied
                        : response.error == .responseTimeout || response.error == .requestTimeout ? .noReply : .failed
                    self.finish(LANHostResult(address: self.address, state: state,
                                              milliseconds: state == .replied ? response.duration * 1000 : nil,
                                              detail: state == .replied ? "Received an ICMP echo reply."
                                                  : state == .noReply ? "No ping reply. The device may ignore ICMP or be unavailable."
                                                  : "The ping check failed: \(String(describing: response.error))"))
                }
            }
            let deadline = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.finish(LANHostResult(address: self.address, state: .noReply, milliseconds: nil,
                                          detail: "No ping reply before the deadline."))
            }
            self.deadline = deadline
            Self.queue.asyncAfter(deadline: .now() + timeout + 0.1, execute: deadline)
            try pinger.startPinging()
        } catch {
            finish(LANHostResult(address: address, state: .failed, milliseconds: nil,
                                 detail: "Couldn’t start ping. Check Local Network access and your connection. \(error.localizedDescription)"))
        }
    }

    private func finish(_ result: LANHostResult?) {
        guard !completed else { return }
        completed = true
        deadline?.cancel()
        deadline = nil
        pinger?.observer = nil
        pinger?.haltPinging()
        pinger = nil
        let completion = continuation
        continuation = nil
        completion?.resume(returning: result)
    }
}
