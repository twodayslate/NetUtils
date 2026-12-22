import Darwin
import NetUtils
import XCTest
@testable import ec3730

final class NetworkInterfaceTests: XCTestCase {
    func testGroupsAddressesAndKeepsInterfacesWithoutAddresses() throws {
        let ipv4 = Interface.createTestDummy("en0", family: .ipv4, address: "192.0.2.1",
                                             multicastSupported: true, broadcastAddress: "192.0.2.255")
        let ipv6 = Interface.createTestDummy("en0", family: .ipv6, address: "2001:db8::1",
                                             multicastSupported: true, broadcastAddress: nil)
        var counters = if_data64()
        counters.ifi_obytes = 5_000_000_000
        let snapshots = NetworkInterfaceSnapshot.grouped(
            addresses: [ipv4, ipv6, ipv6],
            linkInterfaces: ["en0": UInt32(IFF_UP | IFF_BROADCAST), "en1": 0],
            statistics: ["en0": InterfaceStatistics(data: counters)]
        )
        XCTAssertEqual(snapshots.map(\.name), ["en0", "en1"])
        let wifi = try XCTUnwrap(snapshots.first)
        XCTAssertEqual(wifi.addresses(for: .ipv4), ["192.0.2.1"])
        XCTAssertEqual(wifi.addresses(for: .ipv6), ["2001:db8::1"])
        XCTAssertEqual(wifi.statistics?.bytesSent, 5_000_000_000)
        XCTAssertTrue(wifi.isUp)
        XCTAssertTrue(snapshots[1].addresses.isEmpty)
        XCTAssertFalse(snapshots[1].isUp)
        XCTAssertNil(snapshots[1].statistics)
        XCTAssertTrue(InterfaceDisplayMode.up.includes(wifi))
        XCTAssertFalse(InterfaceDisplayMode.down.includes(wifi))
        XCTAssertTrue(InterfaceDisplayMode.down.includes(snapshots[1]))
    }

    func testAllNineFlagsUseTheCorrespondingDarwinBits() {
        let expected: [UInt32] = [IFF_BROADCAST, IFF_LOOPBACK, IFF_POINTOPOINT, IFF_RUNNING,
                                  IFF_NOARP, IFF_PROMISC, IFF_ALLMULTI, IFF_OACTIVE, IFF_SIMPLEX].map(UInt32.init)
        XCTAssertEqual(InterfaceFlag.allCases.map(\.mask), expected)
        for flag in InterfaceFlag.allCases {
            let snapshot = NetworkInterfaceSnapshot(name: "test", flags: flag.mask)
            for candidate in InterfaceFlag.allCases {
                XCTAssertEqual(snapshot.isEnabled(candidate), candidate == flag)
            }
        }
        XCTAssertNil(NetworkInterfaceSnapshot(name: "unknown").isEnabled(.running))
    }

    func testMulticastCapabilityUsesLinkFlagsWithoutAssignedAddresses() {
        let enabled = NetworkInterfaceSnapshot(name: "en0", flags: UInt32(IFF_UP | IFF_MULTICAST))
        let disabled = NetworkInterfaceSnapshot(name: "en1", flags: UInt32(IFF_UP))
        XCTAssertTrue(enabled.addresses.isEmpty)
        XCTAssertEqual(enabled.supportsMulticast, true)
        XCTAssertEqual(disabled.supportsMulticast, false)

        let address = Interface.createTestDummy("en0", family: .ipv4, address: "192.0.2.1",
                                                multicastSupported: true, broadcastAddress: nil)
        let flagsOverrideAddress = NetworkInterfaceSnapshot(name: "en0", addresses: [address], flags: UInt32(IFF_UP))
        XCTAssertEqual(flagsOverrideAddress.supportsMulticast, false)
    }

    func testMulticastCapabilityFallsBackToAddressesWhenLinkFlagsAreUnavailable() {
        let address = Interface.createTestDummy("en0", family: .ipv4, address: "192.0.2.1",
                                                multicastSupported: true, broadcastAddress: nil)
        let unsupported = Interface.createTestDummy("lo0", family: .ipv4, address: "127.0.0.1",
                                                    multicastSupported: false, broadcastAddress: nil)
        XCTAssertEqual(NetworkInterfaceSnapshot(name: "en0", addresses: [address]).supportsMulticast, true)
        XCTAssertEqual(NetworkInterfaceSnapshot(name: "lo0", addresses: [unsupported]).supportsMulticast, false)
        XCTAssertNil(NetworkInterfaceSnapshot(name: "unknown").supportsMulticast)
    }

    func testDecodes64BitCountersAndSkipsOtherRoutingMessages() throws {
        var header = if_msghdr2()
        header.ifm_msglen = UInt16(MemoryLayout<if_msghdr2>.size)
        header.ifm_version = 5
        header.ifm_type = 0x12
        header.ifm_index = 7
        header.ifm_data.ifi_obytes = 12_345_678_901
        header.ifm_data.ifi_ibytes = 23_456_789_012
        header.ifm_data.ifi_opackets = 34_567_890_123
        header.ifm_data.ifi_ipackets = 45_678_901_234
        header.ifm_data.ifi_oerrors = 56
        header.ifm_data.ifi_ierrors = 78
        header.ifm_data.ifi_baudrate = 10_000_000_000
        var data = Data([4, 0, 5, 0x0C])
        withUnsafeBytes(of: &header) { data.append(contentsOf: $0) }
        let result = try XCTUnwrap(InterfaceStatistics.decode(data)[7])
        XCTAssertEqual(result.bytesSent, 12_345_678_901)
        XCTAssertEqual(result.bytesReceived, 23_456_789_012)
        XCTAssertEqual(result.packetsSent, 34_567_890_123)
        XCTAssertEqual(result.packetsReceived, 45_678_901_234)
        XCTAssertEqual(result.sentErrors, 56)
        XCTAssertEqual(result.receivedErrors, 78)
        XCTAssertEqual(result.linkSpeed, 10_000_000_000)
    }

    func testRejectsTruncatedOrInvalidRoutingMessages() {
        for bytes: [UInt8] in [[], [0, 0, 5, 18], [3, 0, 5, 18], [255, 255, 5, 18], [8, 0, 5, 18]] {
            XCTAssertTrue(InterfaceStatistics.decode(Data(bytes)).isEmpty)
        }
    }

    func testLiveCaptureIncludesLoopbackAndDoesNotDuplicateNames() throws {
        let snapshots = NetworkInterfaceSnapshot.capture(addresses: Interface.allInterfaces())
        let loopback = try XCTUnwrap(snapshots.first { $0.name == "lo0" })
        XCTAssertEqual(loopback.isEnabled(.loopback), true)
        XCTAssertTrue(loopback.addresses(for: .ipv4).contains("127.0.0.1"))
        XCTAssertEqual(snapshots.count, Set(snapshots.map(\.name)).count)
    }
}
