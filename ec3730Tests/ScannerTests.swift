import Darwin
import Foundation
import Network
import XCTest
@testable import ec3730

final class ScannerTests: XCTestCase {
    func testPortListsNormalizeAndRejectInvalidInput() throws {
        XCTAssertEqual(try ScanConfiguration.parsePorts("443, 80,80, 8000 - 8002"), [80, 443, 8000, 8001, 8002])
        XCTAssertEqual(try ScanConfiguration.parsePorts("1-65535").count, 65535)
        for invalid in ["", "0", "65536", "-1", "80,", ",80", "80,,443", "90-80", "1-2-3", "1.0", "+80"] {
            XCTAssertThrowsError(try ScanConfiguration.parsePorts(invalid), invalid)
        }
    }

    func testHostNormalizationPreservesIPv6AndRejectsURLsAndRanges() throws {
        XCTAssertEqual(try ScanConfiguration.normalizedHost(" [fe80::1%en0] "), "fe80::1%en0")
        XCTAssertEqual(try ScanConfiguration.normalizedHost("device.local."), "device.local.")
        for invalid in ["", "https://device.local", "192.168.1.0/24", "host\r\nInjected: header", "one,two", "user@host"] {
            XCTAssertThrowsError(try ScanConfiguration.normalizedHost(invalid))
        }
    }

    func testSubnetValidationRejectsBroadcastMulticastAndOtherNetworks() throws {
        let local = try XCTUnwrap(ScanIPAddress(literal: "192.168.10.5"))
        let mask = try XCTUnwrap(ScanIPAddress(literal: "255.255.255.0"))
        XCTAssertTrue(try XCTUnwrap(ScanIPAddress(literal: "192.168.10.20")).isOnSubnet(address: local, mask: mask))
        for outside in ["192.168.11.20", "192.168.10.0", "192.168.10.255", "224.0.0.251", "255.255.255.255", "0.0.0.0"] {
            XCTAssertFalse(try XCTUnwrap(ScanIPAddress(literal: outside)).isOnSubnet(address: local, mask: mask))
        }
        let local6 = try XCTUnwrap(ScanIPAddress(literal: "fd12:3456::5"))
        let mask6 = try XCTUnwrap(ScanIPAddress(literal: "ffff:ffff:ffff:ffff::"))
        XCTAssertTrue(try XCTUnwrap(ScanIPAddress(literal: "fd12:3456::20")).isOnSubnet(address: local6, mask: mask6))
        XCTAssertFalse(try XCTUnwrap(ScanIPAddress(literal: "fd12:3457::20")).isOnSubnet(address: local6, mask: mask6))
    }

    func testResolverPinsLoopbackAndRejectsNonLocalLiteral() async throws {
        let target = try await ScanTarget.resolve(host: "127.0.0.1", family: .ipv4)
        XCTAssertEqual(target.address, "127.0.0.1")
        let target6 = try await ScanTarget.resolve(host: "::1", family: .ipv6)
        XCTAssertEqual(target6.address, "::1")
        do {
            _ = try await ScanTarget.resolve(host: "203.0.113.1", family: .ipv4)
            XCTFail("A nonlocal address must be rejected before a connection is attempted")
        } catch ScanInputError.noLocalAddress {} catch { XCTFail("Unexpected error: \(error)") }
    }

    func testResolverAndEndpointsPreserveTheRequiredInterface() async throws {
        let index = if_nametoindex("lo0")
        XCTAssertNotEqual(index, 0)
        for address in ["127.0.0.1", "::1", "localhost."] {
            let target = try await ScanTarget.resolve(host: address, family: .automatic, interfaceIndex: index)
            XCTAssertEqual(target.interfaceIndex, index)
            XCTAssertEqual(try target.connectionHost().interface?.index, Int(index))
        }
        do {
            _ = try await ScanTarget.resolve(host: "127.0.0.1", family: .ipv4, interfaceIndex: UInt32.max)
            XCTFail("A selected interface must not fall back to another connected interface")
        } catch ScanInputError.noLocalAddress {} catch { XCTFail("Unexpected error: \(error)") }
    }

    func testMissingInterfaceDoesNotFallBackToUnboundConnections() async throws {
        let server = try ScannerTestServer(transport: .tcp)
        let port = try await server.start()
        defer { server.cancel() }
        let target = ScanTarget(hostname: "localhost", address: "127.0.0.1", family: "IPv4", interfaceIndex: UInt32.max)
        for transport in ScanTransport.allCases {
            let result = await ScanConnection(target: target, port: port, transport: transport,
                                              timeout: 2, readDetails: false).run()
            XCTAssertEqual(result?.state, .unreachable)
        }
    }

    func testTCPConnectAndRefusedConnection() async throws {
        let server = try ScannerTestServer(transport: .tcp)
        let port = try await server.start()
        let target = ScanTarget(hostname: "localhost", address: "127.0.0.1", family: "IPv4", interfaceIndex: if_nametoindex("lo0"))
        let result = await ScanConnection(target: target, port: port, transport: .tcp, timeout: 2, readDetails: false).run()
        XCTAssertEqual(result?.state, .open)
        await server.stop()
        let refused = await ScanConnection(target: target, port: port, transport: .tcp, timeout: 2, readDetails: false).run()
        XCTAssertEqual(refused?.state, .closed)
    }

    func testUDPRequiresAnActualReply() async throws {
        let server = try ScannerTestServer(transport: .udp)
        let port = try await server.start()
        defer { server.cancel() }
        let target = ScanTarget(hostname: "localhost", address: "127.0.0.1", family: "IPv4", interfaceIndex: if_nametoindex("lo0"))
        let result = await ScanConnection(target: target, port: port, transport: .udp, timeout: 2, readDetails: true).run()
        XCTAssertEqual(result?.state, .open)
        XCTAssertEqual(result?.banner, "4F 4B")
        let silent = try ScannerTestServer(transport: .udp, replies: false)
        let silentPort = try await silent.start()
        defer { silent.cancel() }
        let noReply = await ScanConnection(target: target, port: silentPort, transport: .udp, timeout: 0.15, readDetails: false).run()
        XCTAssertEqual(noReply?.state, .noReply)
    }

    func testPassiveServiceGreetingsOnCustomTCPPorts() async throws {
        let server = try ScannerTestServer(transport: .tcp, greeting: Data("SSH-2.0-local-fixture\r\n".utf8))
        let port = try await server.start()
        defer { server.cancel() }
        let target = ScanTarget(hostname: "localhost", address: "127.0.0.1", family: "IPv4")
        let result = await ScanConnection(target: target, port: port, transport: .tcp,
                                          timeout: 2, readDetails: true).run()
        XCTAssertEqual(result?.state, .open)
        XCTAssertEqual(result?.banner, "SSH-2.0-local-fixture")
    }

    func testCancellingAProbeDoesNotWaitForItsDeadline() async throws {
        let server = try ScannerTestServer(transport: .udp, replies: false)
        let port = try await server.start()
        defer { server.cancel() }
        let target = ScanTarget(hostname: "localhost", address: "127.0.0.1", family: "IPv4")
        let task = Task { await ScanConnection(target: target, port: port, transport: .udp, timeout: 30, readDetails: false).run() }
        try await Task.sleep(nanoseconds: 50_000_000)
        let started = Date()
        task.cancel()
        let result = await task.value
        XCTAssertNil(result)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testBoundedConcurrencyAndRetriesOnlyForNoReply() async {
        let recorder = ScannerProbeRecorder()
        let scanner = PortScanner(probe: { _, port, transport, _, _ in
            let attempt = await recorder.begin(port: port, transport: transport)
            try? await Task.sleep(nanoseconds: 5_000_000)
            await recorder.end()
            return ScanPortResult(port: port, transport: transport, state: attempt == 1 ? .noReply : .open,
                                  milliseconds: 1, detail: "fixture")
        })
        let configuration = ScanConfiguration(host: "localhost", ports: [.tcp: Array(8000 ... 8010), .udp: [53]],
                                              timing: .gentle, retries: 1)
        let results = ScannerCollectedResults()
        await scanner.scan(target: ScanTarget(hostname: "localhost", address: "127.0.0.1", family: "IPv4"),
                           configuration: configuration) { await results.append($0) }
        let collected = await results.values
        let maximum = await recorder.maximum
        XCTAssertEqual(collected.count, 12)
        XCTAssertTrue(collected.allSatisfy { $0.state == .open && $0.attempts == 2 })
        XCTAssertLessThanOrEqual(maximum, 4)
    }

    func testEngineCancellationStopsSchedulingPorts() async throws {
        let recorder = ScannerProbeRecorder()
        let scanner = PortScanner(probe: { _, port, transport, _, _ in
            _ = await recorder.begin(port: port, transport: transport)
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            await recorder.end()
            return nil
        })
        let results = ScannerCollectedResults()
        let task = Task {
            await scanner.scan(target: ScanTarget(hostname: "localhost", address: "127.0.0.1", family: "IPv4"),
                               configuration: ScanConfiguration(host: "localhost", ports: [.tcp: Array(1 ... 100)], timing: .gentle)) {
                await results.append($0)
            }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        await task.value
        let started = await recorder.started
        let collected = await results.values
        XCTAssertLessThanOrEqual(started, 4)
        XCTAssertTrue(collected.isEmpty)
    }

    func testEngineCancellationFlushesCompletedChecksAndRejectsLateProbes() async {
        let waiting = expectation(description: "All remaining slots are waiting after the first fifteen completed checks")
        waiting.expectedFulfillmentCount = ScanTiming.normal.concurrency
        let scanner = PortScanner(probe: { _, port, transport, _, _ in
            if port > 15 {
                waiting.fulfill()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
            return ScanPortResult(port: port, transport: transport, state: .open, milliseconds: 1, detail: "fixture")
        })
        let results = ScannerCollectedResults()
        let task = Task {
            await scanner.scan(target: ScanTarget(hostname: "localhost", address: "127.0.0.1", family: "IPv4"),
                               configuration: ScanConfiguration(host: "localhost", ports: [.tcp: Array(1 ... 40)])) {
                await results.append($0)
            }
        }
        await fulfillment(of: [waiting], timeout: 2)
        task.cancel()
        await task.value
        let collected = await results.values
        XCTAssertEqual(collected.map(\.port).sorted(), Array(1 ... 15))
    }

    @MainActor
    func testStoppingSnapshotsCompletedChecksBeforePendingUIBatchesArrive() async throws {
        let waiting = expectation(description: "Remaining probes are waiting")
        waiting.expectedFulfillmentCount = ScanTiming.normal.concurrency
        let model = ScannerModel()
        model.host = "localhost"
        model.preset = .custom
        model.customPorts = "1-40"
        model.resolver = { host, _, _ in ScanTarget(hostname: host, address: "127.0.0.1", family: "IPv4") }
        model.scanner = PortScanner(probe: { _, port, transport, _, _ in
            if port > 15 {
                waiting.fulfill()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
            return ScanPortResult(port: port, transport: transport, state: .open, milliseconds: 1, detail: "fixture")
        })
        model.start()
        await fulfillment(of: [waiting], timeout: 2)
        model.cancel()
        // These must be available synchronously, before the cancelled engine delivers its last batch.
        XCTAssertEqual(model.results.map(\.port).sorted(), Array(1 ... 15))
        XCTAssertEqual(model.report?.results.map(\.port).sorted(), Array(1 ... 15))
        XCTAssertFalse(model.isRunning)
        XCTAssertEqual(model.report?.completed, false)
        XCTAssertNotNil(model.report?.finished)
        let json = try XCTUnwrap(model.report).json()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let exported = try decoder.decode(ScanReport.self, from: Data(json.utf8))
        XCTAssertEqual(exported.results.count, 15)
        XCTAssertFalse(exported.completed)
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(model.results.count, 15)
    }

    func testExportsPreservePartialResultsAndEscapeRemoteText() throws {
        var report = ScanReport(target: ScanTarget(hostname: "device.local", address: "127.0.0.1", family: "IPv4"),
                                started: Date(timeIntervalSince1970: 0), timing: .normal, requestedCount: 3)
        report.results = [ScanPortResult(port: 443, transport: .tcp, state: .noReply, milliseconds: 1500, detail: "No reply"),
                          ScanPortResult(port: 22, transport: .tcp, state: .open, milliseconds: 2,
                                         detail: "Greeting <&\"", banner: "=untrusted,\"banner\"")]
        let data = try XCTUnwrap(try report.json().data(using: .utf8))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(ScanReport.self, from: data)
        XCTAssertFalse(restored.completed)
        XCTAssertEqual(restored.results.map(\.port), [22, 443])
        XCTAssertTrue(report.csv().contains("\"'=untrusted,\"\"banner\"\"\""))
        XCTAssertTrue(report.xml().contains("Greeting &lt;&amp;&quot;"))
        let parser = XMLParser(data: Data(report.xml().utf8))
        XCTAssertTrue(parser.parse(), parser.parserError?.localizedDescription ?? "")
        XCTAssertTrue(report.text().contains("Partial scan: 2/3"))
    }

    func testBonjourTypesMatchPrivacyDeclarationAndTXTRecordsKeepBinaryData() throws {
        let declared = Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String]
        XCTAssertEqual(try Set(XCTUnwrap(declared)), Set(BonjourService.supportedTypes))
        var record = NWTXTRecord(["path": "/", "note": "local fixture"])
        record.setEntry(.data(Data([0xFF, 0x00])), for: "binary")
        let values = BonjourService.txtRecords(record)
        XCTAssertEqual(values["path"], "/")
        XCTAssertEqual(values["binary"], "/wA=")
    }

    @MainActor
    func testBonjourDiscoveryAndResolution() async throws {
        let name = "NetUtils-Scanner-\(UUID().uuidString.prefix(8))"
        let server = try ScannerTestServer(transport: .tcp, serviceName: name)
        let port = try await server.start()
        defer { server.cancel() }
        let browser = BonjourScanner()
        browser.start()
        defer { browser.stop() }
        for _ in 0 ..< 100 where !browser.services.contains(where: { $0.name == name }) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let service = try XCTUnwrap(browser.services.first { $0.name == name }, browser.error ?? "Service not discovered")
        let resolved = try await BonjourResolver(service: service).resolve()
        XCTAssertEqual(resolved.port, port)
        XCTAssertFalse(resolved.hostname.isEmpty)
        XCTAssertEqual(resolved.interfaceIndex, service.interfaceIndex)
        let target = try await ScanTarget.resolve(host: resolved.hostname, family: .automatic, interfaceIndex: resolved.interfaceIndex)
        XCTAssertEqual(target.hostname, resolved.hostname)
        XCTAssertEqual(target.interfaceIndex, resolved.interfaceIndex)
        XCTAssertEqual(try target.connectionHost().interface?.index, Int(resolved.interfaceIndex))
    }

    func testBonjourResolutionCancellationIsPrompt() async throws {
        let service = BonjourService(name: "NetUtils-missing-\(UUID())", type: "_http._tcp", domain: "local.", interfaceIndex: 0)
        let task = Task { try await BonjourResolver(service: service).resolve() }
        try await Task.sleep(nanoseconds: 50_000_000)
        let started = Date()
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    @MainActor
    func testRestartDoesNotAcceptStaleResults() async throws {
        let model = ScannerModel()
        model.host = "localhost"
        model.preset = .custom
        model.customPorts = "80"
        model.resolver = { host, _, _ in ScanTarget(hostname: host, address: "127.0.0.1", family: "IPv4") }
        model.scanner = PortScanner(probe: { _, port, transport, _, _ in
            try? await Task.sleep(nanoseconds: port == 80 ? 200_000_000 : 10_000_000)
            return ScanPortResult(port: port, transport: transport, state: .open, milliseconds: 1, detail: "fixture")
        })
        model.start()
        try await Task.sleep(nanoseconds: 20_000_000)
        model.cancel()
        model.customPorts = "81"
        model.start()
        for _ in 0 ..< 100 where model.isRunning {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(model.isRunning)
        XCTAssertEqual(model.results.map(\.port), [81])
        XCTAssertEqual(model.report?.results.map(\.port), [81])
        XCTAssertEqual(model.report?.completed, true)
    }
}

private actor ScannerProbeRecorder {
    var maximum = 0
    var started = 0
    private var active = 0
    private var attempts: [String: Int] = [:]
    func begin(port: UInt16, transport: ScanTransport) -> Int {
        active += 1
        started += 1
        maximum = max(maximum, active)
        let key = "\(transport)/\(port)"
        attempts[key, default: 0] += 1
        return attempts[key] ?? 1
    }

    func end() {
        active -= 1
    }
}

private actor ScannerCollectedResults {
    var values: [ScanPortResult] = []
    func append(_ values: [ScanPortResult]) {
        self.values.append(contentsOf: values)
    }
}

private final class ScannerTestServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "NetUtils.scanner.tests.listener")
    private let transport: ScanTransport
    private let replies: Bool
    private let greeting: Data?
    private var connections: [NWConnection] = []

    init(transport: ScanTransport, replies: Bool = true, serviceName: String? = nil, greeting: Data? = nil) throws {
        self.transport = transport
        self.replies = replies
        self.greeting = greeting
        listener = try NWListener(using: transport == .tcp ? .tcp : .udp, on: .any)
        if let serviceName { listener.service = NWListener.Service(name: serviceName, type: "_http._tcp") }
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [self] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port!.rawValue)
                case let .failed(error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { return }
                connections.append(connection)
                connection.start(queue: queue)
                if let greeting { connection.send(content: greeting, completion: .contentProcessed { _ in }) }
                if transport == .udp {
                    let replies = replies
                    connection.receiveMessage { [replies] _, _, _, error in
                        if replies, error == nil {
                            connection.send(content: Data("OK".utf8), completion: .contentProcessed { _ in })
                        }
                    }
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.listener.stateUpdateHandler = { state in
                    if case .cancelled = state {
                        self.listener.stateUpdateHandler = nil
                        continuation.resume()
                    }
                }
                self.connections.forEach { $0.cancel() }
                self.connections = []
                self.listener.cancel()
            }
        }
    }

    func cancel() {
        queue.async {
            self.connections.forEach { $0.cancel() }
            self.connections = []
            self.listener.cancel()
        }
    }
}
