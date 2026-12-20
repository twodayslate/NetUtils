import Foundation
import Observation

enum LANHostState: String, Sendable {
    case replied = "Reply"
    case noReply = "No reply"
    case failed = "Error"

    var rank: Int {
        switch self {
        case .replied: return 0
        case .noReply: return 1
        case .failed: return 2
        }
    }
}

struct LANHostResult: Identifiable, Sendable, Equatable {
    let address: String
    let state: LANHostState
    let milliseconds: Double?
    let detail: String
    var interfaceIndex: UInt32 = 0
    var id: String {
        address
    }
}

struct LANDiscovery: Sendable {
    typealias Probe = @Sendable (String, UInt32, TimeInterval) async -> LANHostResult?
    var probe: Probe = { await LANPing(address: $0, interfaceIndex: $1, timeout: $2).run() }

    func scan(addresses: [String], interfaceIndex: UInt32, timeout: TimeInterval = 1, concurrency: Int = 16,
              onResult: @Sendable (LANHostResult) async -> Void) async {
        await withTaskGroup(of: LANHostResult?.self) { group in
            var nextIndex = 0
            func enqueue() {
                guard nextIndex < addresses.count, !Task.isCancelled else { return }
                let address = addresses[nextIndex]
                nextIndex += 1
                group.addTask {
                    guard var result = await probe(address, interfaceIndex, timeout) else { return nil }
                    result.interfaceIndex = interfaceIndex
                    return result
                }
            }
            for _ in 0 ..< min(max(1, min(concurrency, 16)), addresses.count) {
                enqueue()
            }
            while let result = await group.next() {
                guard !Task.isCancelled else { group.cancelAll(); break }
                if let result { await onResult(result) }
                enqueue()
            }
        }
    }
}

@MainActor
@Observable
final class LANDiscoveryModel {
    enum SortOrder: String, CaseIterable, Identifiable {
        case address = "IP address"
        case reachability = "Reachability"
        var id: String {
            rawValue
        }
    }

    private(set) var networks: [LANNetwork] = []
    var selectedNetworkID = "" {
        didSet { block = selectedNetwork?.currentBlock ?? 0 }
    }

    var block = 0
    var showAll = false
    var sortOrder = SortOrder.address
    private(set) var results: [LANHostResult] = []
    private(set) var isRunning = false
    private(set) var total = 0
    private(set) var status = "Ready to discover devices"
    private(set) var scannedRange = ""
    private(set) var error: String?
    @ObservationIgnored var discovery = LANDiscovery()
    @ObservationIgnored private let networksProvider: () -> [LANNetwork]
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()

    init(networksProvider: @escaping () -> [LANNetwork] = LANNetwork.connected) {
        self.networksProvider = networksProvider
        refreshNetworks()
    }

    var selectedNetwork: LANNetwork? {
        networks.first { $0.id == selectedNetworkID }
    }

    var addresses: [String] {
        selectedNetwork?.addresses(block: block) ?? []
    }

    var rangeLabel: String {
        guard let first = addresses.first, let last = addresses.last else { return "No address range" }
        return "\(first)–\(last)"
    }

    var replyCount: Int {
        results.filter { $0.state == .replied }.count
    }

    var visibleResults: [LANHostResult] {
        results.filter { showAll || $0.state != .noReply }.sorted {
            if sortOrder == .reachability, $0.state != $1.state { return $0.state.rank < $1.state.rank }
            return (LANNetwork.number($0.address) ?? 0) < (LANNetwork.number($1.address) ?? 0)
        }
    }

    var textReport: String {
        "NetUtils LAN discovery: \(scannedRange)\n\(status): \(results.count)/\(total) checks\n"
            + results.sorted { (LANNetwork.number($0.address) ?? 0) < (LANNetwork.number($1.address) ?? 0) }
            .map { "\($0.address)\t\($0.state.rawValue)\t\($0.detail)" }.joined(separator: "\n")
    }

    func refreshNetworks() {
        guard !isRunning else { return }
        networks = networksProvider()
        if selectedNetwork == nil { selectedNetworkID = networks.first?.id ?? "" }
        block = min(max(0, block), max(0, (selectedNetwork?.blockCount ?? 1) - 1))
    }

    func start() {
        guard !isRunning else { return }
        // Re-read interfaces before starting; never retain targets from a disconnected network.
        refreshNetworks()
        let addresses = addresses
        let interfaceIndex = selectedNetwork?.interfaceIndex ?? 0
        guard !addresses.isEmpty else {
            error = "Connect to a local IPv4 network, then refresh the network list."
            return
        }
        let token = UUID()
        generation = token
        results = []
        error = nil
        total = addresses.count
        scannedRange = rangeLabel
        status = "Discovering devices…"
        isRunning = true
        scanTask = Task { [weak self, discovery] in
            await discovery.scan(addresses: addresses, interfaceIndex: interfaceIndex) { [weak self] result in
                await self?.append(result, generation: token)
            }
            guard let self, generation == token, !Task.isCancelled else { return }
            isRunning = false
            status = results.count == total ? "Discovery complete" : "Discovery incomplete"
            scanTask = nil
        }
    }

    func cancel() {
        guard isRunning else { return }
        generation = UUID()
        scanTask?.cancel()
        scanTask = nil
        isRunning = false
        status = "Discovery stopped"
    }

    private func append(_ result: LANHostResult, generation token: UUID) {
        guard generation == token, isRunning else { return }
        results.append(result)
    }
}
