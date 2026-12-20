import XCTest
@testable import ec3730

final class LANDiscoveryTests: XCTestCase {
    func testSubnetTargetsExcludeNetworkAndBroadcastAndRejectInvalidMasks() throws {
        let network = try XCTUnwrap(LANNetwork(address: "192.168.7.42", mask: "255.255.255.0",
                                               interfaceIndex: 4, interfaceName: "fixture"))
        XCTAssertEqual(network.subnet, "192.168.7.0/24")
        XCTAssertEqual(network.blockCount, 1)
        XCTAssertEqual(network.addresses(block: 0).count, 254)
        XCTAssertEqual(network.addresses(block: 0).first, "192.168.7.1")
        XCTAssertEqual(network.addresses(block: 0).last, "192.168.7.254")
        for mask in ["0.0.0.0", "255.0.255.0", "255.255.255.254", "255.255.255.255", "invalid"] {
            XCTAssertNil(LANNetwork(address: "192.168.7.42", mask: mask, interfaceIndex: 4, interfaceName: "fixture"))
        }
        XCTAssertNil(LANNetwork(address: "::1", mask: "255.255.255.0", interfaceIndex: 1, interfaceName: "fixture"))
    }

    func testLargeSubnetsHaveBoundedBlocksWithoutDroppingUsableBoundaryAddresses() throws {
        let network = try XCTUnwrap(LANNetwork(address: "192.168.7.42", mask: "255.255.0.0",
                                               interfaceIndex: 4, interfaceName: "fixture"))
        XCTAssertEqual(network.currentBlock, 7)
        XCTAssertEqual(network.blockCount, 256)
        XCTAssertEqual(network.addresses(block: 0).first, "192.168.0.1")
        XCTAssertEqual(network.addresses(block: 0).last, "192.168.0.255")
        XCTAssertEqual(network.addresses(block: 7).count, 256)
        XCTAssertEqual(network.addresses(block: 7).first, "192.168.7.0")
        XCTAssertEqual(network.addresses(block: 7).last, "192.168.7.255")
        XCTAssertEqual(network.addresses(block: 255).last, "192.168.255.254")
        XCTAssertTrue(network.addresses(block: -1).isEmpty)
        XCTAssertTrue(network.addresses(block: 256).isEmpty)
    }

    func testActualLoopbackICMPEchoReply() async throws {
        let response = await LANPing(address: "127.0.0.1", timeout: 1).run()
        let result = try XCTUnwrap(response)
        XCTAssertEqual(result.state, .replied, result.detail)
        XCTAssertNotNil(result.milliseconds)
    }

    func testPingCancellationBeforeStartingIsPrompt() async {
        let task = Task { await LANPing(address: "127.0.0.1", timeout: 30).run() }
        task.cancel()
        let started = Date()
        let result = await task.value
        XCTAssertNil(result)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testDiscoveryBoundsParallelismAndReportsEachAddress() async {
        let recorder = LANProbeRecorder()
        let discovery = LANDiscovery(probe: { address, _ in
            await recorder.begin()
            try? await Task.sleep(nanoseconds: 5_000_000)
            await recorder.end()
            return LANHostResult(address: address, state: .replied, milliseconds: 1, detail: "fixture")
        })
        await discovery.scan(addresses: (1 ... 60).map { "127.0.0.\($0)" }, concurrency: 100) {
            await recorder.collect($0)
        }
        let maximum = await recorder.maximum
        let results = await recorder.results
        XCTAssertLessThanOrEqual(maximum, 16)
        XCTAssertEqual(Set(results.map(\.address)).count, 60)
    }

    func testDiscoveryCancellationStopsScheduling() async throws {
        let recorder = LANProbeRecorder()
        let discovery = LANDiscovery(probe: { _, _ in
            await recorder.begin()
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            await recorder.end()
            return nil
        })
        let task = Task {
            await discovery.scan(addresses: (1 ... 100).map { "127.0.0.\($0)" }) {
                await recorder.collect($0)
            }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        await task.value
        let started = await recorder.started
        let results = await recorder.results
        XCTAssertLessThanOrEqual(started, 16)
        XCTAssertTrue(results.isEmpty)
    }

    @MainActor
    func testDiscoveryFiltersAndSortsByNumericIPOrReachability() async throws {
        let network = try fixture()
        let model = LANDiscoveryModel(networksProvider: { [network] })
        model.discovery = LANDiscovery(probe: { address, _ in
            LANHostResult(address: address, state: address.hasSuffix(".2") ? .replied : .noReply,
                          milliseconds: nil, detail: "fixture")
        })
        model.start()
        for _ in 0 ..< 100 where model.isRunning {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(model.status, "Discovery complete")
        XCTAssertEqual(model.visibleResults.map(\.address), ["127.0.0.2"])
        model.showAll = true
        XCTAssertEqual(model.visibleResults.map(\.address), ["127.0.0.1", "127.0.0.2"])
        model.sortOrder = .reachability
        XCTAssertEqual(model.visibleResults.map(\.address), ["127.0.0.2", "127.0.0.1"])
        XCTAssertTrue(model.textReport.contains("2/2 checks"))
        XCTAssertTrue(model.textReport.contains("No reply"))
        XCTAssertLessThan(try XCTUnwrap(LANNetwork.number("192.168.1.2")),
                          try XCTUnwrap(LANNetwork.number("192.168.1.10")))
    }

    @MainActor
    func testDiscoveryDoesNotReuseDisconnectedNetworkTargets() throws {
        var connected = try [fixture()]
        let model = LANDiscoveryModel(networksProvider: { connected })
        connected = []
        model.start()
        XCTAssertFalse(model.isRunning)
        XCTAssertNotNil(model.error)
        XCTAssertTrue(model.results.isEmpty)
        XCTAssertEqual(model.total, 0)
    }

    @MainActor
    func testRestartRejectsStaleDiscoveryResults() async throws {
        let network = try fixture()
        let model = LANDiscoveryModel(networksProvider: { [network] })
        model.discovery = LANDiscovery(probe: { address, _ in
            try? await Task.sleep(nanoseconds: 200_000_000)
            return LANHostResult(address: address, state: .noReply, milliseconds: nil, detail: "stale")
        })
        model.start()
        try await Task.sleep(nanoseconds: 20_000_000)
        model.cancel()
        XCTAssertEqual(model.status, "Discovery stopped")
        model.discovery = LANDiscovery(probe: { address, _ in
            LANHostResult(address: address, state: .replied, milliseconds: 1, detail: "current")
        })
        model.start()
        for _ in 0 ..< 100 where model.isRunning {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(model.results.count, 2)
        XCTAssertTrue(model.results.allSatisfy { $0.detail == "current" })
    }

    @MainActor
    func testLANHandoffDoesNotStartAPortScanAndClearsPreviousResults() async throws {
        let model = ScannerModel()
        model.host = "localhost"
        model.preset = .custom
        model.customPorts = "80"
        model.resolver = { host, _ in ScanTarget(hostname: host, address: "127.0.0.1", family: "IPv4") }
        model.scanner = PortScanner(probe: { _, port, transport, _, _ in
            ScanPortResult(port: port, transport: transport, state: .open, milliseconds: 1, detail: "fixture")
        })
        model.start()
        for _ in 0 ..< 100 where model.isRunning {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNotNil(model.report)
        model.useLANHost("127.0.0.2")
        XCTAssertEqual(model.host, "127.0.0.2")
        XCTAssertEqual(model.preset, .common)
        XCTAssertFalse(model.isRunning)
        XCTAssertTrue(model.results.isEmpty)
        XCTAssertNil(model.report)
        XCTAssertEqual(model.total, 0)
    }

    private func fixture() throws -> LANNetwork {
        try XCTUnwrap(LANNetwork(address: "127.0.0.1", mask: "255.255.255.252",
                                 interfaceIndex: 1, interfaceName: "fixture"))
    }
}

private actor LANProbeRecorder {
    var maximum = 0
    var started = 0
    var results: [LANHostResult] = []
    private var active = 0

    func begin() {
        active += 1
        started += 1
        maximum = max(maximum, active)
    }

    func end() {
        active -= 1
    }

    func collect(_ result: LANHostResult) {
        results.append(result)
    }
}
