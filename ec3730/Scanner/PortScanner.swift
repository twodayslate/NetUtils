import Foundation

/// Keeps completed checks available even while their UI batch is still pending.
final class ScanResultBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [ScanPortResult] = []
    private var acceptingResults = true

    func append(_ result: ScanPortResult) -> Bool {
        lock.withLock {
            guard acceptingResults else { return false }
            results.append(result)
            return true
        }
    }

    func finish() -> [ScanPortResult] {
        lock.withLock {
            acceptingResults = false
            return results
        }
    }
}

struct PortScanner: Sendable {
    typealias Probe = @Sendable (ScanTarget, UInt16, ScanTransport, TimeInterval, Bool) async -> ScanPortResult?
    var probe: Probe = { target, port, transport, timeout, details in
        await ScanConnection(target: target, port: port, transport: transport,
                             timeout: timeout, readDetails: details).run()
    }

    func scan(target: ScanTarget, configuration: ScanConfiguration, results: ScanResultBuffer = ScanResultBuffer(),
              onResults: @Sendable ([ScanPortResult]) async -> Void) async {
        let jobs = ScanTransport.allCases.flatMap { transport in
            (configuration.ports[transport] ?? []).map { (transport, $0) }
        }
        await withTaskGroup(of: ScanPortResult?.self) { group in
            var nextIndex = 0
            func enqueue() {
                guard nextIndex < jobs.count, !Task.isCancelled else { return }
                let (transport, port) = jobs[nextIndex]
                nextIndex += 1
                group.addTask {
                    let retries = max(0, min(configuration.retries, 2))
                    for attempt in 0 ... retries {
                        guard !Task.isCancelled, var result = await probe(target, port, transport, configuration.timing.timeout,
                                                                          configuration.readServiceDetails), !Task.isCancelled else { return nil }
                        result.attempts = attempt + 1
                        if result.state != .noReply || attempt == retries {
                            return results.append(result) ? result : nil
                        }
                    }
                    return nil
                }
            }
            for _ in 0 ..< min(configuration.timing.concurrency, jobs.count) {
                enqueue()
            }
            var batch: [ScanPortResult] = []
            var lastUpdate = DispatchTime.now().uptimeNanoseconds
            while let result = await group.next() {
                if Task.isCancelled { group.cancelAll() }
                if let result { batch.append(result) }
                let now = DispatchTime.now().uptimeNanoseconds
                if batch.count >= 32 || now - lastUpdate > 150_000_000 || result?.state == .permissionDenied {
                    await onResults(batch)
                    batch.removeAll(keepingCapacity: true)
                    lastUpdate = now
                }
                if result?.state == .permissionDenied { group.cancelAll(); break }
                enqueue()
            }
            if !batch.isEmpty { await onResults(batch) }
        }
    }
}
