import AppIntents
import Darwin
import XCTest
@testable import ec3730

final class WakeOnLANTests: XCTestCase {
    private func device() -> WakeDevice {
        WakeDevice(name: "Office PC", macAddress: "00:11:22:33:44:55")
    }

    func testMagicPacketMatchesWireFormat() throws {
        let packet = try WakeOnLAN.magicPacket(for: device())
        XCTAssertEqual(packet.count, 102)
        XCTAssertEqual(Array(packet.prefix(6)), [255, 255, 255, 255, 255, 255])
        let expected: [UInt8] = [0, 17, 34, 51, 68, 85]
        for offset in stride(from: 6, to: 102, by: 6) {
            XCTAssertEqual(Array(packet[offset ..< offset + 6]), expected)
        }
    }

    func testSupportedMACFormatsNormalizeAndSecureOnIsAppended() throws {
        for address in ["00:11:22:aa:bb:cc", "00-11-22-AA-BB-CC", "001122aabbcc", "0011.22aa.bbcc"] {
            var device = device()
            device.macAddress = address
            device.secureOnPassword = "010203040506"
            let validated = try device.validated()
            XCTAssertEqual(validated.macAddress, "00:11:22:AA:BB:CC")
            XCTAssertEqual(validated.secureOnPassword, "01:02:03:04:05:06")
            let packet = try WakeOnLAN.magicPacket(for: device)
            XCTAssertEqual(packet.count, 108)
            XCTAssertEqual(Array(packet.suffix(6)), [1, 2, 3, 4, 5, 6])
        }
    }

    func testMalformedAndNonDeviceMACsAreRejected() {
        for address in ["", "00:11:22:33:44", "00:11:22:33:44:GG", "0:11:22:33:44:55",
                        "00:11-22:33:44:55", "00:11:22:33:44:55:", "00 11 22 33 44 55",
                        "FF:FF:FF:FF:FF:FF", "00:00:00:00:00:00", "01:11:22:33:44:55"] {
            var device = device()
            device.macAddress = address
            XCTAssertThrowsError(try device.validated(), address)
        }
    }

    func testDestinationPortAndNameValidation() throws {
        for address in ["", "::1", "192.168.1.256", "0.0.0.0", "224.0.0.1"] {
            var device = device()
            device.address = address
            XCTAssertThrowsError(try device.validated(), address)
        }
        for port in ["", "0", "65536", "-1", "9.0", "+9"] {
            var device = device()
            device.port = port
            XCTAssertThrowsError(try device.validated(), port)
        }
        for port in ["1", "7", "9", "65535"] {
            var device = device()
            device.port = port
            device.address = "192.168.1.255"
            XCTAssertNoThrow(try device.validated())
        }
        var device = device()
        device.name = " \n"
        XCTAssertThrowsError(try device.validated())
        device.name = " Office PC "
        device.secureOnPassword = "invalid"
        XCTAssertThrowsError(try device.validated())
        device.secureOnPassword = ""
        XCTAssertEqual(try device.validated().name, "Office PC")
    }

    @MainActor
    func testShortcutSendsMagicPacketToConfiguredUDPAddressAndPort() async throws {
        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        defer { close(descriptor) }
        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &destination) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let resolved = withUnsafeMutablePointer(to: &destination) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        XCTAssertEqual(resolved, 0)
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        XCTAssertEqual(setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout,
                                  socklen_t(MemoryLayout.size(ofValue: timeout))), 0)
        var device = device()
        device.address = "127.0.0.1"
        device.port = String(UInt16(bigEndian: destination.sin_port))
        let suite = "WakeOnLANTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WakeOnLANStore(defaults: defaults)
        let intent = WakeOnLANIntent()
        intent.device = WakeDeviceEntity(device: device)
        intent.store = store
        for address in ["127.0.0.1", "localhost"] {
            device.address = address
            try store.save(device)
            _ = try await intent.perform()
            var bytes = [UInt8](repeating: 0, count: 256)
            let received = recv(descriptor, &bytes, bytes.count, 0)
            XCTAssertEqual(received, 102, address)
            XCTAssertEqual(Array(bytes.prefix(6)), [UInt8](repeating: 255, count: 6))
            XCTAssertEqual(Array(bytes[96 ..< 102]), [0, 17, 34, 51, 68, 85])
        }
        XCTAssertFalse(store.showMessage, "Shortcuts must not leave a pending in-app alert")
    }

    @MainActor
    func testShortcutQueriesResolveSearchAndReflectEditsAndDeletion() async throws {
        let suite = "WakeOnLANTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WakeOnLANStore(defaults: defaults)
        var office = device()
        let bedroom = WakeDevice(name: "Bedroom PC", macAddress: "00:AA:BB:CC:DD:EE")
        try store.save(office)
        try store.save(bedroom)
        let query = WakeDeviceQuery()
        query.store = store
        let suggested = try await query.suggestedEntities()
        XCTAssertEqual(suggested.map(\.id), [office.id, bedroom.id])
        let resolved = try await query.entities(for: [bedroom.id, UUID(), office.id])
        XCTAssertEqual(resolved.map(\.id), [bedroom.id, office.id])
        let names = try await query.entities(matching: "OFFICE")
        XCTAssertEqual(names.map(\.id), [office.id])
        let macs = try await query.entities(matching: "aa:bb")
        XCTAssertEqual(macs.map(\.id), [bedroom.id])
        office.name = "Study PC"
        try store.save(office)
        let edited = try await query.entities(for: [office.id])
        XCTAssertEqual(edited.first?.name, "Study PC")
        store.delete(office)
        let deleted = try await query.entities(for: [office.id])
        XCTAssertTrue(deleted.isEmpty)
    }

    @MainActor
    func testShortcutUsesLatestSavedSettingsAndSecureOn() async throws {
        let suite = "WakeOnLANTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let writer = WakeOnLANStore(defaults: defaults)
        var saved = device()
        let staleEntity = WakeDeviceEntity(device: saved)
        saved.name = "Renamed PC"
        saved.address = "192.168.1.255"
        saved.port = "7"
        saved.secureOnPassword = "01:02:03:04:05:06"
        try writer.save(saved)
        defer { writer.delete(saved) }
        var sent: WakeDevice?
        let reloaded = WakeOnLANStore(defaults: defaults) { sent = $0 }
        let intent = WakeOnLANIntent()
        intent.device = staleEntity
        intent.store = reloaded
        _ = try await intent.perform()
        XCTAssertEqual(sent, saved)
        XCTAssertNil(reloaded.sendingID)
        XCTAssertFalse(reloaded.showMessage)
    }

    @MainActor
    func testShortcutPropagatesMissingDeviceNetworkAndLoadErrors() async throws {
        let suite = "WakeOnLANTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WakeOnLANStore(defaults: defaults) { _ in throw WakeOnLANError.network(EACCES) }
        let saved = device()
        let intent = WakeOnLANIntent()
        intent.device = WakeDeviceEntity(device: saved)
        intent.store = store
        do {
            _ = try await intent.perform()
            XCTFail("A deleted or missing device must not be sent")
        } catch WakeOnLANError.deviceNotFound {}
        try store.save(saved)
        do {
            _ = try await intent.perform()
            XCTFail("The action must report network failures")
        } catch let error as WakeOnLANError {
            XCTAssertTrue(String(localized: error.localizedStringResource).contains("Local Network"))
        }
        XCTAssertNil(store.sendingID)
        defaults.set(Data("broken".utf8), forKey: WakeOnLANStore.defaultsKey)
        let query = WakeDeviceQuery()
        query.store = WakeOnLANStore(defaults: defaults)
        do {
            _ = try await query.suggestedEntities()
            XCTFail("Unreadable storage must not look like an empty list")
        } catch WakeOnLANError.storedDevices {}
    }

    @MainActor
    func testSaveEditDeleteAndReload() throws {
        let suite = "WakeOnLANTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WakeOnLANStore(defaults: defaults)
        var device = device()
        try store.save(device)
        device.name = "Renamed PC"
        device.port = "7"
        try store.save(device)
        let reloaded = WakeOnLANStore(defaults: defaults)
        XCTAssertEqual(reloaded.devices, [device])
        reloaded.delete(device)
        XCTAssertTrue(WakeOnLANStore(defaults: defaults).devices.isEmpty)
    }

    @MainActor
    func testSecureOnUsesKeychainInsteadOfProfileJSON() throws {
        let suite = "WakeOnLANTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WakeOnLANStore(defaults: defaults)
        var device = device()
        device.secureOnPassword = "01:02:03:04:05:06"
        try store.save(device)
        defer { store.delete(device) }
        let data = try XCTUnwrap(defaults.data(forKey: WakeOnLANStore.defaultsKey))
        let stored = try JSONDecoder().decode([WakeDevice].self, from: data)
        XCTAssertEqual(stored.first?.secureOnPassword, "")
        XCTAssertEqual(WakeOnLANStore(defaults: defaults).devices.first?.secureOnPassword,
                       "01:02:03:04:05:06")
        device.secureOnPassword = ""
        try store.save(device)
        XCTAssertEqual(WakeOnLANStore(defaults: defaults).devices.first?.secureOnPassword, "")
    }

    @MainActor
    func testSendFeedbackAndFailureClearBusyState() async throws {
        let suite = "WakeOnLANTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var sent: WakeDevice?
        let success = WakeOnLANStore(defaults: defaults) { sent = $0 }
        await success.wake(device())
        XCTAssertEqual(sent?.macAddress, "00:11:22:33:44:55")
        XCTAssertNil(success.sendingID)
        XCTAssertTrue(success.showMessage)
        XCTAssertTrue(success.message.contains("does not confirm receipt"))
        let failure = WakeOnLANStore(defaults: defaults) { _ in throw WakeOnLANError.network(EACCES) }
        await failure.wake(device())
        XCTAssertNil(failure.sendingID)
        XCTAssertTrue(failure.showMessage)
        XCTAssertTrue(failure.message.contains("Local Network"))
    }

    @MainActor
    func testConcurrentWakeIsIgnoredUntilTheSendFinishes() async throws {
        let suite = "WakeOnLANTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let started = expectation(description: "Sender started")
        var completion: CheckedContinuation<Void, Never>?
        var sendCount = 0
        let store = WakeOnLANStore(defaults: defaults) { _ in
            sendCount += 1
            await withCheckedContinuation { continuation in
                completion = continuation
                started.fulfill()
            }
        }
        let device = device()
        try store.save(device)
        let first = Task { await store.wake(device) }
        await fulfillment(of: [started], timeout: 3)
        XCTAssertEqual(store.sendingID, device.id)
        await store.wake(device)
        let intent = WakeOnLANIntent()
        intent.device = WakeDeviceEntity(device: device)
        intent.store = store
        do {
            _ = try await intent.perform()
            XCTFail("A shortcut must report an in-progress send")
        } catch WakeOnLANError.sendInProgress {}
        XCTAssertEqual(sendCount, 1)
        completion?.resume()
        await first.value
        XCTAssertNil(store.sendingID)
    }

    @MainActor
    func testCorruptPersistenceIsReportedAndRetained() throws {
        let suite = "WakeOnLANTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let corrupt = Data("broken".utf8)
        defaults.set(corrupt, forKey: WakeOnLANStore.defaultsKey)
        let store = WakeOnLANStore(defaults: defaults)
        XCTAssertTrue(store.devices.isEmpty)
        XCTAssertTrue(store.showMessage)
        XCTAssertEqual(defaults.data(forKey: WakeOnLANStore.defaultsKey), corrupt)
    }

    func testExistingPageLayoutIncludesNewFeatureWithoutChangingTabs() {
        let layout = PageLayout(rawValue: """
        host,connectivity,ping,device,-viewSource,pages,-settings|host,connectivity,ping,device,viewSource
        """)
        XCTAssertEqual(layout.tabs, [.host, .connectivity, .ping, .device, .pages])
        XCTAssertEqual(layout.tiles.last, .wakeOnLAN)
        XCTAssertTrue(layout.hiddenPages.contains(.wakeOnLAN))
        XCTAssertTrue(layout.order.contains(.wakeOnLAN))
        var pinned = layout
        pinned.setVisible(true, for: .wakeOnLAN)
        XCTAssertTrue(PageLayout(rawValue: pinned.rawValue).isVisible(.wakeOnLAN))
    }
}

final class WakeOnLANDestinationTests: XCTestCase {
    func testHostnameAndDDNSDestinationValidation() throws {
        for host in ["localhost", "office-mac.local", "hoge.ddns.org", "WAKE.Example.com."] {
            var device = WakeDevice(name: "Office PC", macAddress: "00:11:22:33:44:55")
            device.address = " \(host) "
            XCTAssertEqual(try device.validated().address, host)
            XCTAssertEqual(try WakeOnLAN.magicPacket(for: device).count, 102)
        }
        for host in ["https://wake.example.com", "wake.example.com:9", "wake..example.com", ".local",
                     "-wake.example", "wake-.example", "wake pc.local", "wake/pc", "1234", ".",
                     String(repeating: "a", count: 64) + ".example",
                     Array(repeating: String(repeating: "a", count: 63), count: 4).joined(separator: ".")] {
            var device = WakeDevice(name: "Office PC", macAddress: "00:11:22:33:44:55")
            device.address = host
            XCTAssertThrowsError(try device.validated(), host)
        }
    }

    func testDestinationResolutionPreservesIPv4BroadcastAndResolvesLocalhost() throws {
        for literal in ["255.255.255.255", "192.168.1.255", "127.0.0.1"] {
            XCTAssertEqual(try WakeOnLAN.resolveDestination(literal).s_addr, inet_addr(literal))
        }
        XCTAssertEqual(try WakeOnLAN.resolveDestination("localhost").s_addr, inet_addr("127.0.0.1"))
        XCTAssertThrowsError(try WakeOnLAN.resolveDestination("0.0.0.0"))
        XCTAssertThrowsError(try WakeOnLAN.resolveDestination("224.0.0.1"))
    }
}
