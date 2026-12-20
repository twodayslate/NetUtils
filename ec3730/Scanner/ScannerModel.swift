import Foundation
import Observation

@MainActor
@Observable
final class ScannerModel {
    var host = "" {
        didSet { if host != oldValue { interfaceIndex = 0 } }
    }

    private(set) var interfaceIndex: UInt32 = 0
    var protocolSelection = ScanProtocolSelection.tcp
    var preset = ScanPreset.common
    var customPorts = "80,443,8000-8010"
    var timing = ScanTiming.normal
    var retries = 0
    var readServiceDetails = true
    var addressFamily = ScanAddressFamily.automatic
    private(set) var results: [ScanPortResult] = []
    private(set) var report: ScanReport?
    private(set) var isRunning = false
    private(set) var status = "Ready to scan"
    private(set) var total = 0
    private(set) var error: String?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var resultBuffer: ScanResultBuffer?
    @ObservationIgnored var scanner = PortScanner()
    @ObservationIgnored var resolver: @Sendable (String, ScanAddressFamily, UInt32) async throws -> ScanTarget = {
        try await ScanTarget.resolve(host: $0, family: $1, interfaceIndex: $2)
    }

    var openCount: Int {
        results.filter { $0.state == .open }.count
    }

    var needsPermission: Bool {
        results.contains { $0.state == .permissionDenied }
    }

    func start() {
        guard !isRunning else { return }
        do {
            let host = try ScanConfiguration.normalizedHost(host)
            let ports = try Dictionary(uniqueKeysWithValues: protocolSelection.transports.map { transport in
                try (transport, ScanConfiguration.parsePorts(preset == .custom ? customPorts : preset.ports(for: transport)))
            })
            let configuration = ScanConfiguration(host: host, ports: ports, timing: timing, retries: retries,
                                                  readServiceDetails: readServiceDetails, addressFamily: addressFamily)
            let token = UUID()
            let interfaceIndex = interfaceIndex
            let buffer = ScanResultBuffer()
            resultBuffer = buffer
            generation = token
            results = []
            report = nil
            error = nil
            total = configuration.count
            isRunning = true
            status = "Resolving host…"
            scanTask = Task { [weak self, scanner, resolver] in
                do {
                    let target = try await resolver(configuration.host, configuration.addressFamily, interfaceIndex)
                    guard let self, generation == token, !Task.isCancelled else { return }
                    report = ScanReport(target: target, started: Date(), timing: configuration.timing,
                                        requestedCount: configuration.count)
                    status = "Scanning \(target.address)…"
                    await scanner.scan(target: target, configuration: configuration, results: buffer) { [weak self] batch in
                        await self?.append(batch, generation: token)
                    }
                    guard generation == token, !Task.isCancelled else { return }
                    results = buffer.finish()
                    resultBuffer = nil
                    report?.finished = Date()
                    report?.results = results
                    report?.completed = results.count == total
                    isRunning = false
                    status = needsPermission ? "Network permission needed"
                        : results.count == total ? "Scan complete" : "Scan incomplete"
                    scanTask = nil
                } catch is CancellationError {
                    // Cancellation keeps the partial report and is not an error.
                } catch {
                    guard let self, generation == token else { return }
                    self.error = error.localizedDescription
                    resultBuffer = nil
                    status = "Unable to scan"
                    isRunning = false
                    scanTask = nil
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func cancel() {
        guard isRunning else { return }
        results = resultBuffer?.finish() ?? results
        resultBuffer = nil
        generation = UUID()
        scanTask?.cancel()
        scanTask = nil
        report?.finished = Date()
        report?.results = results
        report?.completed = false
        isRunning = false
        status = "Scan stopped"
    }

    func useBonjourService(_ service: ResolvedBonjourService, transport: ScanTransport) {
        prepareHost(service.hostname, interfaceIndex: service.interfaceIndex)
        preset = .custom
        customPorts = String(service.port)
        protocolSelection = transport == .tcp ? .tcp : .udp
    }

    func useLANHost(_ host: String, interfaceIndex: UInt32) {
        prepareHost(host, interfaceIndex: interfaceIndex)
        preset = .common
        protocolSelection = .tcp
        addressFamily = .ipv4
    }

    private func prepareHost(_ host: String, interfaceIndex: UInt32) {
        cancel()
        self.host = host
        self.interfaceIndex = interfaceIndex
        results = []
        report = nil
        total = 0
        status = "Ready to scan"
        error = nil
        addressFamily = .automatic
    }

    private func append(_ batch: [ScanPortResult], generation token: UUID) {
        guard generation == token, isRunning else { return }
        results.append(contentsOf: batch)
    }
}
