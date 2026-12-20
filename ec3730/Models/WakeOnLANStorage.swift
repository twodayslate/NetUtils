import Foundation
import SwiftData

/// Persistent metadata only. SecureOn passwords never enter the SwiftData schema.
@Model
final class SavedWakeDevice {
    @Attribute(.unique) var id: UUID
    var name: String
    var macAddress: String
    var address: String
    var port: String
    var requiresSecureOn: Bool
    var position: Int

    init(device: WakeDevice, position: Int) {
        id = device.id
        name = device.name
        macAddress = device.macAddress
        address = device.address
        port = device.port
        requiresSecureOn = device.requiresSecureOn
        self.position = position
    }

    var device: WakeDevice {
        WakeDevice(id: id, name: name, macAddress: macAddress, address: address, port: port,
                   requiresSecureOn: requiresSecureOn)
    }

    func update(from device: WakeDevice, position: Int) {
        name = device.name
        macAddress = device.macAddress
        address = device.address
        port = device.port
        requiresSecureOn = device.requiresSecureOn
        self.position = position
    }
}

/// Committed with imported profiles so interrupted cleanup cannot resurrect deleted devices.
@Model
final class WakeOnLANMigration {
    var version: Int

    init() {
        version = 1
    }
}

@MainActor
final class WakeOnLANStorage {
    static let legacyDefaultsKey = "wakeOnLANDevices"
    static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "WakeOnLAN")
    }

    static var defaultURL: URL {
        directory.appending(path: "devices.store")
    }

    let fileURL: URL
    let legacyJSONURL: URL
    let legacyDefaults: UserDefaults
    let configuration: ModelConfiguration
    private var container: ModelContainer?

    init(fileURL: URL? = nil,
         legacyDefaults: UserDefaults = .standard, allowsSave: Bool = true) {
        let fileURL = fileURL ?? Self.defaultURL
        self.fileURL = fileURL
        legacyJSONURL = fileURL.deletingLastPathComponent().appending(path: "devices.json")
        self.legacyDefaults = legacyDefaults
        // NetUtils has CloudKit entitlements for other features; never infer sync from them.
        configuration = ModelConfiguration("WakeOnLAN", url: fileURL, allowsSave: allowsSave,
                                           cloudKitDatabase: .none)
    }

    func load(credentialExists: (UUID) throws -> Bool) throws -> [WakeDevice] {
        let context = try makeContext()
        if try context.fetchCount(FetchDescriptor<WakeOnLANMigration>()) == 0 {
            let devices = try legacyDevices(credentialExists: credentialExists)
            do {
                try update(devices, in: context)
                context.insert(WakeOnLANMigration())
                try context.save()
            } catch {
                context.rollback()
                throw error
            }
        }
        let profiles = try context.fetch(FetchDescriptor<SavedWakeDevice>(
            sortBy: [SortDescriptor(\SavedWakeDevice.position)]
        ))
        // The migration marker makes cleanup safe to retry, even after all profiles are deleted.
        try? FileManager.default.removeItem(at: legacyJSONURL)
        legacyDefaults.removeObject(forKey: Self.legacyDefaultsKey)
        return profiles.map(\.device)
    }

    func save(_ devices: [WakeDevice]) throws {
        let context = try makeContext()
        do {
            try update(devices, in: context)
            if try context.fetchCount(FetchDescriptor<WakeOnLANMigration>()) == 0 {
                context.insert(WakeOnLANMigration())
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private func makeContext() throws -> ModelContext {
        let container: ModelContainer
        if let existing = self.container {
            container = existing
        } else {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            container = try ModelContainer(for: SavedWakeDevice.self, WakeOnLANMigration.self,
                                           configurations: configuration)
            self.container = container
        }
        let context = ModelContext(container)
        // Persist explicitly so failed edits can never be autosaved later.
        context.autosaveEnabled = false
        return context
    }

    private func update(_ devices: [WakeDevice], in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<SavedWakeDevice>())
        let identifiers = Set(devices.map(\.id))
        for profile in existing where !identifiers.contains(profile.id) {
            context.delete(profile)
        }
        for (position, device) in devices.enumerated() {
            if let profile = existing.first(where: { $0.id == device.id }) {
                profile.update(from: device, position: position)
            } else {
                context.insert(SavedWakeDevice(device: device, position: position))
            }
        }
    }

    private func legacyDevices(credentialExists: (UUID) throws -> Bool) throws -> [WakeDevice] {
        do {
            return try JSONDecoder().decode([WakeDevice].self, from: Data(contentsOf: legacyJSONURL))
        } catch CocoaError.fileReadNoSuchFile {
            guard let data = legacyDefaults.data(forKey: Self.legacyDefaultsKey) else { return [] }
            var devices = try JSONDecoder().decode([WakeDevice].self, from: data)
            for index in devices.indices {
                // Inspect existence without reading a protected password during migration.
                devices[index].requiresSecureOn = try credentialExists(devices[index].id)
            }
            return devices
        }
    }
}
