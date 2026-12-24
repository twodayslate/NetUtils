// https://github.com/lyft/Kronos/blob/master/Sources/DNSResolver.swift

import Foundation

private let kDefaultTimeout = 8.0

enum DNSResolverError: Error {
    case timeout
}

final class SimpleDNSResolver: DataFeedSingleton {
    static var current: SimpleDNSResolver = .init()

    static var session: URLSession = .shared

    var name: String = "DNS Resolver"

    var userKey: String?

    var webpage: URL = .init(staticString: "https://zac.gorak.us")
}

final class DNSResolver {
    private var completion: ((Error?, [String]?) -> Void)?
    private var timer: Timer?
    private var hostReference: CFHost?
    private var hasCompleted = false

    private init() {}

    /// Performs DNS lookups and calls the given completion with the answers that are returned from the name
    /// server(s) that were queried.
    ///
    /// - parameter host:       The host to be looked up.
    /// - parameter timeout:    The connection timeout.
    /// - parameter completion: A completion block that will be called both on failure and success with a list
    ///                         of IPs.
    static func resolve(host: String, timeout: TimeInterval = kDefaultTimeout,
                        completion block: ((Error?, [String]?) -> Void)?) {
        // Async service queries can enter from a worker thread without a run
        // loop. Serialize the timer, CFHost callback, and cleanup on the main loop.
        let start = {
            let resolver = DNSResolver()
            resolver.completion = block
            resolver.start(host: host, timeout: timeout)
        }
        if Thread.isMainThread { start() } else { DispatchQueue.main.async(execute: start) }
    }

    private func start(host: String, timeout: TimeInterval) {
        guard timeout > 0 else {
            finish(error: DNSResolverError.timeout, addresses: nil)
            return
        }
        let reference = CFHostCreateWithName(kCFAllocatorDefault, host as CFString).takeRetainedValue()
        hostReference = reference
        var context = CFHostClientContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                _ = Unmanaged<DNSResolver>.fromOpaque(info).retain()
                return info
            },
            release: { info in
                guard let info else { return }
                Unmanaged<DNSResolver>.fromOpaque(info).release()
            }, copyDescription: nil
        )
        guard CFHostSetClient(reference, { host, _, _, info in
            guard let info else { return }
            let resolver = Unmanaged<DNSResolver>.fromOpaque(info).takeUnretainedValue()
            resolver.didResolve(host)
        }, &context) else {
            finish(error: URLError(.cannotFindHost), addresses: nil)
            return
        }

        CFHostScheduleWithRunLoop(reference, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let timer = Timer(timeInterval: timeout, repeats: false) { [weak self] _ in
            self?.finish(error: DNSResolverError.timeout, addresses: nil)
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        if !CFHostStartInfoResolution(reference, .addresses, nil) {
            finish(error: URLError(.cannotFindHost), addresses: nil)
        }
    }

    private func didResolve(_ host: CFHost) {
        var resolved: DarwinBoolean = false
        guard let addresses = CFHostGetAddressing(host, &resolved), resolved.boolValue else {
            finish(error: URLError(.cannotFindHost), addresses: nil)
            return
        }
        var answers = [String]()
        for case let address as NSData in addresses.takeUnretainedValue() as NSArray {
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address.bytes.assumingMemoryBound(to: sockaddr.self), socklen_t(address.length),
                           &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                answers.append(String(cString: hostname))
            }
        }
        finish(error: nil, addresses: answers)
    }

    private func finish(error: Error?, addresses: [String]?) {
        guard !hasCompleted else { return }
        hasCompleted = true
        let block = completion
        completion = nil
        timer?.invalidate()
        timer = nil
        if let reference = hostReference {
            hostReference = nil
            CFHostCancelInfoResolution(reference, .addresses)
            CFHostUnscheduleFromRunLoop(reference, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            CFHostSetClient(reference, nil, nil)
        }
        // Release the CFHost context before calling clients, which may start
        // another lookup or resume a checked continuation immediately.
        block?(error, addresses)
    }
}
