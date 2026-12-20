import AppIntents
import Foundation
import KeychainAccess
import Observation

struct WakeOnLANCredentials {
    var contains: (UUID) throws -> Bool
    var read: (UUID) throws -> String?
    var write: (UUID, String) throws -> Void
    var remove: (UUID) throws -> Void

    func replace(_ id: UUID, with password: String, committing save: () throws -> Void) throws {
        let previous = try read(id)
        try write(id, password)
        do {
            try save()
        } catch {
            let saveError = error
            do {
                if let previous { try write(id, previous) } else { try remove(id) }
            } catch {
                throw WakeOnLANError.passwordSaveFailed
            }
            throw saveError
        }
    }

    static var keychain: WakeOnLANCredentials {
        let keychain = Keychain(
            service: (Bundle.main.bundleIdentifier ?? "NetUtils") + ".wakeOnLAN"
        ).accessibility(.whenUnlockedThisDeviceOnly)
        return WakeOnLANCredentials(
            contains: { try keychain.contains($0.uuidString, withoutAuthenticationUI: true) },
            read: { try keychain.get($0.uuidString) },
            write: { try keychain.set($1, key: $0.uuidString) },
            remove: { try keychain.remove($0.uuidString) }
        )
    }
}

struct WakeOnLANStorage {
    static let legacyDefaultsKey = "wakeOnLANDevices"
    static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "WakeOnLAN/devices.json")
    }

    var fileURL = Self.defaultURL
    var legacyDefaults = UserDefaults.standard

    func load(credentialExists: (UUID) throws -> Bool) throws -> [WakeDevice] {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            guard let legacy = legacyDefaults.data(forKey: Self.legacyDefaultsKey) else { return [] }
            var devices = try JSONDecoder().decode([WakeDevice].self, from: legacy)
            for index in devices.indices {
                // Inspect existence without reading the protected password during migration.
                devices[index].requiresSecureOn = try credentialExists(devices[index].id)
            }
            try save(devices)
            legacyDefaults.removeObject(forKey: Self.legacyDefaultsKey)
            return devices
        }
        let devices = try JSONDecoder().decode([WakeDevice].self, from: data)
        // Finish cleanup if a previous migration stopped after committing the JSON file.
        legacyDefaults.removeObject(forKey: Self.legacyDefaultsKey)
        return devices
    }

    func save(_ devices: [WakeDevice]) throws {
        let data = try JSONEncoder().encode(devices)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }
}

@MainActor
@Observable
final class WakeOnLANStore {
    static let shared = WakeOnLANStore()

    private(set) var devices: [WakeDevice] = []
    private(set) var sendingID: UUID?
    var message = ""
    var messageTitle: LocalizedStringResource = "Wake-on-LAN"
    var showMessage = false
    @ObservationIgnored private let storage: WakeOnLANStorage
    @ObservationIgnored private let credentials: WakeOnLANCredentials
    @ObservationIgnored private let sender: (WakeDevice) async throws -> Void
    @ObservationIgnored private var loadingError: Error?

    init(storage: WakeOnLANStorage = WakeOnLANStorage(),
         credentials: WakeOnLANCredentials = .keychain,
         sender: @escaping (WakeDevice) async throws -> Void = WakeOnLAN.send) {
        self.storage = storage
        self.credentials = credentials
        self.sender = sender
        do {
            try load()
        } catch {
            message = error.localizedDescription
            showMessage = true
        }
    }

    func save(_ device: WakeDevice) throws {
        try ensureLoaded()
        var device = try device.validated()
        let previous = devices.first { $0.id == device.id }
        if device.requiresSecureOn, device.secureOnPassword.isEmpty, previous?.requiresSecureOn != true {
            throw WakeOnLANError.missingPassword
        }
        let password = device.secureOnPassword
        device.secureOnPassword = ""
        var updated = devices
        if let index = updated.firstIndex(where: { $0.id == device.id }) {
            updated[index] = device
        } else {
            updated.append(device)
        }
        if password.isEmpty {
            try persist(updated)
        } else {
            try credentials.replace(device.id, with: password) { try persist(updated) }
        }
        if !device.requiresSecureOn, previous?.requiresSecureOn == true {
            try credentials.remove(device.id)
        }
    }

    func delete(_ device: WakeDevice) {
        do {
            try ensureLoaded()
            guard let saved = devices.first(where: { $0.id == device.id }) else { return }
            try persist(devices.filter { $0.id != device.id })
            if saved.requiresSecureOn { try credentials.remove(saved.id) }
        } catch {
            messageTitle = "Could Not Delete Device"
            message = error.localizedDescription
            showMessage = true
        }
    }

    func wake(_ device: WakeDevice) async {
        guard sendingID == nil else { return }
        do {
            let saved = try await sendSavedDevice(id: device.id)
            messageTitle = "Magic Packet Sent"
            message = String(localized: """
            Sent to \(saved.name) at \(saved.address):\(saved.port). The device does not confirm receipt. \
            It may take a moment to wake up.
            """)
        } catch {
            messageTitle = "Could Not Send"
            message = error.localizedDescription
        }
        showMessage = true
    }

    func shortcutDevices() throws -> [WakeDevice] {
        try ensureLoaded()
        return devices
    }

    func sendSavedDevice(id: UUID) async throws -> WakeDevice {
        guard var device = try shortcutDevices().first(where: { $0.id == id }) else {
            throw WakeOnLANError.deviceNotFound
        }
        guard sendingID == nil else { throw WakeOnLANError.sendInProgress }
        sendingID = device.id
        defer { sendingID = nil }
        if device.requiresSecureOn {
            let password: String?
            do {
                password = try credentials.read(device.id)
            } catch {
                throw WakeOnLANError.unavailablePassword
            }
            guard let password, !password.isEmpty else { throw WakeOnLANError.missingPassword }
            device.secureOnPassword = password
        }
        try await sender(device.validated())
        device.secureOnPassword = ""
        return device
    }

    private func load() throws {
        do {
            devices = try storage.load(credentialExists: credentials.contains)
            loadingError = nil
        } catch {
            loadingError = error
            throw WakeOnLANError.storedDevices(error.localizedDescription)
        }
    }

    private func ensureLoaded() throws {
        // Retry transient file/migration errors; never overwrite data from a failed load.
        if loadingError != nil { try load() }
    }

    private func persist(_ updated: [WakeDevice]) throws {
        try storage.save(updated)
        devices = updated
        NetUtilsShortcuts.updateAppShortcutParameters()
    }
}
