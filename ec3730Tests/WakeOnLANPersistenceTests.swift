import AppIntents
import SwiftData
import XCTest
@testable import ec3730

@MainActor
final class WakeOnLANTestContext {
    let storage: WakeOnLANStorage

    init(test: XCTestCase) throws {
        let identifier = "WakeOnLANTests.\(UUID())"
        let directory = FileManager.default.temporaryDirectory.appending(path: identifier)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: identifier))
        storage = WakeOnLANStorage(fileURL: directory.appending(path: "devices.store"),
                                   legacyDefaults: defaults)
        test.addTeardownBlock {
            // SwiftData closes SQLite handles asynchronously; leave temporary stores for system cleanup.
            defaults.removePersistentDomain(forName: identifier)
        }
    }

    func reopenedStorage(allowsSave: Bool = true) -> WakeOnLANStorage {
        WakeOnLANStorage(fileURL: storage.fileURL, legacyDefaults: storage.legacyDefaults,
                         allowsSave: allowsSave)
    }

    func profiles() throws -> [WakeDevice] {
        try reopenedStorage().load { _ in false }
    }
}

@MainActor
private final class TestWakeCredentials {
    var passwords: [UUID: String] = [:]
    var unavailable = false
    var removalUnavailable = false
    var readCount = 0

    var credentials: WakeOnLANCredentials {
        WakeOnLANCredentials(
            contains: { self.passwords[$0] != nil },
            read: {
                self.readCount += 1
                if self.unavailable { throw WakeOnLANError.unavailablePassword }
                return self.passwords[$0]
            },
            write: { self.passwords[$0] = $1 },
            remove: {
                if self.removalUnavailable { throw WakeOnLANError.unavailablePassword }
                self.passwords.removeValue(forKey: $0)
            }
        )
    }
}

@MainActor
final class WakeOnLANPersistenceTests: XCTestCase {
    private func device(_ name: String = "Office PC", secureOn: Bool = false) -> WakeDevice {
        WakeDevice(name: name, macAddress: "00:11:22:33:44:55", requiresSecureOn: secureOn)
    }

    func testSwiftDataPersistsProfilesLocallyButPasswordsStayInKeychain() async throws {
        let context = try WakeOnLANTestContext(test: self)
        let writer = WakeOnLANStore(storage: context.storage)
        var saved = device()
        saved.secureOnPassword = "010203040506"
        try writer.save(saved)
        defer { writer.delete(saved) }
        let schema = Schema([SavedWakeDevice.self, WakeOnLANMigration.self])
        let model = try XCTUnwrap(schema.entities.first { $0.name == "SavedWakeDevice" })
        XCTAssertFalse(model.properties.contains { $0.name == "secureOnPassword" })
        XCTAssertNil(context.storage.configuration.cloudKitContainerIdentifier)
        let profiles = try context.profiles()
        XCTAssertEqual(profiles.first?.id, saved.id)
        XCTAssertEqual(profiles.first?.requiresSecureOn, true)
        XCTAssertEqual(profiles.first?.secureOnPassword, "")
        XCTAssertEqual(writer.devices, profiles)
        XCTAssertTrue(try WakeOnLANCredentials.keychain.contains(saved.id))
        var packet = Data()
        let reader = WakeOnLANStore(storage: context.storage) { packet = try WakeOnLAN.magicPacket(for: $0) }
        var renamed = try XCTUnwrap(reader.devices.first)
        renamed.name = "Renamed PC"
        try reader.save(renamed)
        _ = try await reader.sendSavedDevice(id: saved.id)
        XCTAssertEqual(packet.count, 108)
        XCTAssertEqual(Array(packet.suffix(6)), [1, 2, 3, 4, 5, 6])
        renamed.requiresSecureOn = false
        try reader.save(renamed)
        XCTAssertFalse(try WakeOnLANCredentials.keychain.contains(saved.id))
        XCTAssertEqual(WakeOnLANStore(storage: context.storage).devices.first?.requiresSecureOn, false)
    }

    func testUnavailablePasswordDoesNotHideOverwriteOrBlockOtherDevicesAndRetries() async throws {
        let context = try WakeOnLANTestContext(test: self)
        let credentials = TestWakeCredentials()
        let protected = device("Protected PC", secureOn: true)
        let plain = device("Plain PC")
        try context.storage.save([protected, plain])
        credentials.passwords[protected.id] = "01:02:03:04:05:06"
        credentials.unavailable = true
        var sent: [UUID] = []
        let store = WakeOnLANStore(storage: context.storage, credentials: credentials.credentials) {
            sent.append($0.id)
        }
        XCTAssertEqual(try store.shortcutDevices(), [protected, plain])
        XCTAssertEqual(credentials.readCount, 0)
        _ = try await store.sendSavedDevice(id: plain.id)
        XCTAssertEqual(credentials.readCount, 0)
        do {
            _ = try await store.sendSavedDevice(id: protected.id)
            XCTFail("An unavailable credential must stop this send")
        } catch WakeOnLANError.unavailablePassword {}
        XCTAssertNil(store.sendingID)
        let added = device("New PC")
        try store.save(added)
        XCTAssertEqual(store.devices.map(\.id), [protected.id, plain.id, added.id])
        let persisted = try context.profiles()
        XCTAssertEqual(persisted, store.devices)
        store.delete(added)
        XCTAssertEqual(store.devices.map(\.id), [protected.id, plain.id])
        XCTAssertEqual(credentials.readCount, 1, "Deleting a plain device must not read Keychain passwords")
        credentials.unavailable = false
        _ = try await store.sendSavedDevice(id: protected.id)
        XCTAssertEqual(sent, [plain.id, protected.id])
        XCTAssertTrue(store.devices.allSatisfy(\.secureOnPassword.isEmpty))
    }

    func testMissingRequiredPasswordStopsShortcutAndPageUntilReentered() async throws {
        let context = try WakeOnLANTestContext(test: self)
        let credentials = TestWakeCredentials()
        let saved = device(secureOn: true)
        try context.storage.save([saved])
        var packet = Data()
        let store = WakeOnLANStore(storage: context.storage, credentials: credentials.credentials) {
            packet = try WakeOnLAN.magicPacket(for: $0)
        }
        let intent = WakeOnLANIntent()
        intent.device = WakeDeviceEntity(device: saved)
        intent.store = store
        do {
            _ = try await intent.perform()
            XCTFail("A restored SecureOn profile must not send without its password")
        } catch WakeOnLANError.missingPassword {}
        await store.wake(saved)
        XCTAssertTrue(packet.isEmpty)
        XCTAssertEqual(String(localized: store.messageTitle), "Could Not Send")
        XCTAssertTrue(store.message.contains("re-enter"))
        var edited = saved
        edited.name = "Renamed PC"
        try store.save(edited)
        XCTAssertTrue(try XCTUnwrap(store.devices.first).requiresSecureOn)
        edited.secureOnPassword = "010203040506"
        try store.save(edited)
        _ = try await intent.perform()
        XCTAssertEqual(packet.count, 108)
        var disabled = try XCTUnwrap(store.devices.first)
        disabled.requiresSecureOn = false
        try store.save(disabled)
        _ = try await intent.perform()
        XCTAssertEqual(packet.count, 102)
        XCTAssertNil(credentials.passwords[saved.id])
    }

    func testLegacyMigrationPreservesIDsAndFindsSecureOnWithoutReadingPasswords() throws {
        let context = try WakeOnLANTestContext(test: self)
        let credentials = TestWakeCredentials()
        let protected = device("Protected PC")
        let plain = device("Plain PC")
        let legacy = try legacyData([protected, plain])
        context.storage.legacyDefaults.set(legacy, forKey: WakeOnLANStorage.legacyDefaultsKey)
        credentials.passwords[protected.id] = "01:02:03:04:05:06"
        credentials.unavailable = true
        let store = WakeOnLANStore(storage: context.storage, credentials: credentials.credentials)
        XCTAssertEqual(store.devices.map(\.id), [protected.id, plain.id])
        XCTAssertEqual(store.devices.map(\.requiresSecureOn), [true, false])
        XCTAssertEqual(credentials.readCount, 0)
        XCTAssertNil(context.storage.legacyDefaults.data(forKey: WakeOnLANStorage.legacyDefaultsKey))
        // Model a crash after the SwiftData commit but before the preferences cleanup.
        context.storage.legacyDefaults.set(legacy, forKey: WakeOnLANStorage.legacyDefaultsKey)
        XCTAssertEqual(WakeOnLANStore(storage: context.storage).devices, store.devices)
        XCTAssertNil(context.storage.legacyDefaults.data(forKey: WakeOnLANStorage.legacyDefaultsKey))
    }

    func testMigrationWriteFailureRetainsDefaultsBlocksWritesAndRetries() throws {
        let context = try WakeOnLANTestContext(test: self)
        let original = device()
        let legacy = try legacyData([original])
        context.storage.legacyDefaults.set(legacy, forKey: WakeOnLANStorage.legacyDefaultsKey)
        // A valid empty database lets us exercise a real SwiftData save failure on import.
        let container = try ModelContainer(for: SavedWakeDevice.self, WakeOnLANMigration.self,
                                           configurations: context.storage.configuration)
        let store = WakeOnLANStore(storage: context.reopenedStorage(allowsSave: false))
        XCTAssertTrue(store.showMessage)
        let added = device("New PC")
        XCTAssertThrowsError(try store.save(added))
        let retained = context.storage.legacyDefaults.data(forKey: WakeOnLANStorage.legacyDefaultsKey)
        XCTAssertEqual(retained, legacy)
        XCTAssertTrue(try ModelContext(container).fetch(FetchDescriptor<SavedWakeDevice>()).isEmpty)
        let recovered = WakeOnLANStore(storage: context.storage)
        XCTAssertEqual(recovered.devices, [original])
        XCTAssertEqual(try store.shortcutDevices(), [original])
        try recovered.save(added)
        XCTAssertEqual(recovered.devices.map(\.id), [original.id, added.id])
        XCTAssertNil(context.storage.legacyDefaults.data(forKey: WakeOnLANStorage.legacyDefaultsKey))
    }

    func testJSONMigrationPreservesRequirementsAndOrderAndNeverReimportsDeletedDevices() throws {
        let context = try WakeOnLANTestContext(test: self)
        let credentials = TestWakeCredentials()
        credentials.unavailable = true
        let protected = device("Protected PC", secureOn: true)
        let plain = device("Plain PC")
        let json = try JSONEncoder().encode([protected, plain])
        let staleDefaults = try legacyData([device("Stale PC")])
        try json.write(to: context.storage.legacyJSONURL)
        context.storage.legacyDefaults.set(staleDefaults, forKey: WakeOnLANStorage.legacyDefaultsKey)
        let store = WakeOnLANStore(storage: context.storage, credentials: credentials.credentials)
        XCTAssertEqual(store.devices, [protected, plain])
        XCTAssertEqual(credentials.readCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: context.storage.legacyJSONURL.path))
        XCTAssertNil(context.storage.legacyDefaults.data(forKey: WakeOnLANStorage.legacyDefaultsKey))
        credentials.unavailable = false
        store.delete(protected)
        store.delete(plain)
        // Reproduce interrupted legacy cleanup after the last imported device was deleted.
        try json.write(to: context.storage.legacyJSONURL)
        context.storage.legacyDefaults.set(staleDefaults, forKey: WakeOnLANStorage.legacyDefaultsKey)
        XCTAssertTrue(try context.profiles().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: context.storage.legacyJSONURL.path))
        XCTAssertNil(context.storage.legacyDefaults.data(forKey: WakeOnLANStorage.legacyDefaultsKey))
    }

    func testCorruptSwiftDataStoreKeepsOriginalAndLegacyDataUntilRepaired() throws {
        let context = try WakeOnLANTestContext(test: self)
        let corrupt = Data("invalid sqlite database".utf8)
        let original = device()
        let json = try JSONEncoder().encode([original])
        try corrupt.write(to: context.storage.fileURL)
        try json.write(to: context.storage.legacyJSONURL)
        let store = WakeOnLANStore(storage: context.storage)
        XCTAssertTrue(store.showMessage)
        XCTAssertThrowsError(try store.save(device("New PC")))
        store.delete(original)
        XCTAssertEqual(try Data(contentsOf: context.storage.fileURL), corrupt)
        XCTAssertEqual(try Data(contentsOf: context.storage.legacyJSONURL), json)
        // Simulate restoring a valid store's inputs after the storage problem is repaired.
        let directory = context.storage.fileURL.deletingLastPathComponent()
        try FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try json.write(to: context.storage.legacyJSONURL)
        XCTAssertEqual(try store.shortcutDevices(), [original])
    }

    func testCorruptLegacyJSONBlocksSaveAndDeleteAndRecoversWithoutReplacingOriginalData() throws {
        let context = try WakeOnLANTestContext(test: self)
        let corrupt = Data("broken".utf8)
        try corrupt.write(to: context.storage.legacyJSONURL)
        let store = WakeOnLANStore(storage: context.storage)
        let added = device("New PC")
        XCTAssertThrowsError(try store.save(added))
        store.delete(added)
        XCTAssertEqual(try Data(contentsOf: context.storage.legacyJSONURL), corrupt)
        let original = device()
        try JSONEncoder().encode([original]).write(to: context.storage.legacyJSONURL)
        XCTAssertEqual(try store.shortcutDevices(), [original])
        try store.save(added)
        XCTAssertEqual(store.devices.map(\.id), [original.id, added.id])
    }

    func testSwiftDataSaveFailureKeepsCurrentAndPersistedProfilesIntact() throws {
        let context = try WakeOnLANTestContext(test: self)
        let original = device()
        try context.storage.save([original])
        let store = WakeOnLANStore(storage: context.reopenedStorage(allowsSave: false))
        XCTAssertThrowsError(try store.save(device("New PC")))
        var edited = original
        edited.name = "Unsaved Name"
        XCTAssertThrowsError(try store.save(edited))
        store.delete(original)
        XCTAssertEqual(store.devices, [original])
        XCTAssertEqual(try context.profiles(), [original])
    }

    func testEverySendReadsCurrentPasswordInsteadOfCachingIt() async throws {
        let context = try WakeOnLANTestContext(test: self)
        let credentials = TestWakeCredentials()
        let saved = device(secureOn: true)
        try context.storage.save([saved])
        var packets: [Data] = []
        let store = WakeOnLANStore(storage: context.storage, credentials: credentials.credentials) {
            try packets.append(WakeOnLAN.magicPacket(for: $0))
        }
        credentials.passwords[saved.id] = "01:02:03:04:05:06"
        _ = try await store.sendSavedDevice(id: saved.id)
        credentials.passwords[saved.id] = "06:05:04:03:02:01"
        _ = try await store.sendSavedDevice(id: saved.id)
        XCTAssertEqual(Array(packets[0].suffix(6)), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(Array(packets[1].suffix(6)), [6, 5, 4, 3, 2, 1])
        XCTAssertEqual(credentials.readCount, 2)
    }

    func testFailedSwiftDataCommitRollsBackPasswordEditsAndRemovesUncommittedCredentials() throws {
        let context = try WakeOnLANTestContext(test: self)
        let credentials = TestWakeCredentials()
        let writer = WakeOnLANStore(storage: context.storage, credentials: credentials.credentials)
        var original = device()
        original.secureOnPassword = "010203040506"
        try writer.save(original)
        let before = writer.devices
        let store = WakeOnLANStore(storage: context.reopenedStorage(allowsSave: false),
                                   credentials: credentials.credentials)
        var edited = original
        edited.secureOnPassword = "060504030201"
        XCTAssertThrowsError(try store.save(edited))
        XCTAssertEqual(credentials.passwords[original.id], "01:02:03:04:05:06")
        var added = device("New PC")
        added.secureOnPassword = "010203040506"
        XCTAssertThrowsError(try store.save(added))
        XCTAssertNil(credentials.passwords[added.id])
        XCTAssertEqual(try context.profiles(), before)
        XCTAssertEqual(store.devices.map(\.id), [original.id])
    }

    private func legacyData(_ devices: [WakeDevice]) throws -> Data {
        // Match the original UserDefaults format, which had no requirement flag.
        let array = devices.map { device -> [String: String] in
            ["id": device.id.uuidString, "name": device.name, "macAddress": device.macAddress,
             "address": device.address, "port": device.port, "secureOnPassword": ""]
        }
        return try JSONSerialization.data(withJSONObject: array)
    }
}

extension WakeOnLANPersistenceTests {
    func testDisablingSecureOnAfterRemovalFailureRetainsProfileAndRetriesAfterRelaunch() throws {
        let context = try WakeOnLANTestContext(test: self)
        let credentials = TestWakeCredentials()
        let store = WakeOnLANStore(storage: context.storage, credentials: credentials.credentials)
        var original = device()
        original.secureOnPassword = "010203040506"
        try store.save(original)
        let before = store.devices
        var edited = try XCTUnwrap(before.first)
        edited.requiresSecureOn = false
        edited.name = "Renamed PC"
        credentials.removalUnavailable = true
        XCTAssertThrowsError(try store.save(edited))
        XCTAssertEqual(store.devices, before)
        XCTAssertEqual(try context.profiles(), before)
        XCTAssertEqual(credentials.passwords[original.id], "01:02:03:04:05:06")
        credentials.removalUnavailable = false
        let reloaded = WakeOnLANStore(storage: context.reopenedStorage(),
                                      credentials: credentials.credentials)
        try reloaded.save(edited)
        XCTAssertEqual(reloaded.devices, [edited])
        XCTAssertEqual(try context.profiles(), [edited])
        XCTAssertNil(credentials.passwords[original.id])
    }

    func testDeletingAfterRemovalFailureRetainsProfileAndRetries() throws {
        let context = try WakeOnLANTestContext(test: self)
        let credentials = TestWakeCredentials()
        let store = WakeOnLANStore(storage: context.storage, credentials: credentials.credentials)
        var original = device()
        original.secureOnPassword = "010203040506"
        try store.save(original)
        let before = store.devices
        credentials.removalUnavailable = true
        store.delete(original)
        XCTAssertTrue(store.showMessage)
        XCTAssertEqual(String(localized: store.messageTitle), "Could Not Delete Device")
        XCTAssertEqual(store.devices, before)
        XCTAssertEqual(try context.profiles(), before)
        XCTAssertEqual(credentials.passwords[original.id], "01:02:03:04:05:06")
        credentials.removalUnavailable = false
        store.showMessage = false
        store.delete(original)
        XCTAssertFalse(store.showMessage)
        XCTAssertTrue(store.devices.isEmpty)
        XCTAssertTrue(try context.profiles().isEmpty)
        XCTAssertNil(credentials.passwords[original.id])
    }

    func testFailedSwiftDataCommitRestoresPasswordAfterDisablingOrDeleting() throws {
        let context = try WakeOnLANTestContext(test: self)
        let credentials = TestWakeCredentials()
        let writer = WakeOnLANStore(storage: context.storage, credentials: credentials.credentials)
        var original = device()
        original.secureOnPassword = "010203040506"
        try writer.save(original)
        let before = writer.devices
        let store = WakeOnLANStore(storage: context.reopenedStorage(allowsSave: false),
                                   credentials: credentials.credentials)
        var edited = try XCTUnwrap(before.first)
        edited.requiresSecureOn = false
        XCTAssertThrowsError(try store.save(edited))
        XCTAssertEqual(credentials.passwords[original.id], "01:02:03:04:05:06")
        XCTAssertEqual(store.devices, before)
        XCTAssertEqual(try context.profiles(), before)
        store.delete(original)
        XCTAssertTrue(store.showMessage)
        XCTAssertEqual(credentials.passwords[original.id], "01:02:03:04:05:06")
        XCTAssertEqual(store.devices, before)
        XCTAssertEqual(try context.profiles(), before)
    }
}
