import AppIntents
import Foundation
import KeychainAccess
import Observation

@MainActor
@Observable
final class WakeOnLANStore {
    static let shared = WakeOnLANStore()
    static let defaultsKey = "wakeOnLANDevices"

    private(set) var devices: [WakeDevice] = []
    private(set) var sendingID: UUID?
    var message = ""
    var messageTitle: LocalizedStringResource = "Wake-on-LAN"
    var showMessage = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let keychain = Keychain(
        service: (Bundle.main.bundleIdentifier ?? "NetUtils") + ".wakeOnLAN"
    ).accessibility(.whenUnlockedThisDeviceOnly)
    @ObservationIgnored private let sender: (WakeDevice) async throws -> Void
    @ObservationIgnored private var loadingError: Error?

    init(defaults: UserDefaults = .standard,
         sender: @escaping (WakeDevice) async throws -> Void = WakeOnLAN.send) {
        self.defaults = defaults
        self.sender = sender
        if let data = defaults.data(forKey: Self.defaultsKey) {
            do {
                devices = try JSONDecoder().decode([WakeDevice].self, from: data).map { device in
                    var device = device
                    device.secureOnPassword = try keychain.get(device.id.uuidString) ?? ""
                    return device
                }
            } catch {
                loadingError = error
                message = String(localized: """
                Saved wake-on-LAN devices could not be loaded. The stored data has been kept. \
                \(error.localizedDescription)
                """)
                showMessage = true
            }
        }
    }

    func save(_ device: WakeDevice) throws {
        let device = try device.validated()
        var updated = devices
        if let index = updated.firstIndex(where: { $0.id == device.id }) {
            updated[index] = device
        } else {
            updated.append(device)
        }
        if device.secureOnPassword.isEmpty {
            try keychain.remove(device.id.uuidString)
        } else {
            try keychain.set(device.secureOnPassword, key: device.id.uuidString)
        }
        try persist(updated)
    }

    func delete(_ device: WakeDevice) {
        do {
            try persist(devices.filter { $0.id != device.id })
            try keychain.remove(device.id.uuidString)
        } catch {
            messageTitle = "Could Not Delete Device"
            message = error.localizedDescription
            showMessage = true
        }
    }

    func wake(_ device: WakeDevice) async {
        guard sendingID == nil else { return }
        do {
            try await send(device)
            messageTitle = "Magic Packet Sent"
            message = String(localized: """
            Sent to \(device.name) at \(device.address):\(device.port). The device does not confirm receipt. \
            It may take a moment to wake up.
            """)
        } catch {
            messageTitle = "Could Not Send"
            message = error.localizedDescription
        }
        showMessage = true
    }

    func shortcutDevices() throws -> [WakeDevice] {
        if let loadingError {
            throw WakeOnLANError.storedDevices(loadingError.localizedDescription)
        }
        return devices
    }

    func sendSavedDevice(id: UUID) async throws -> WakeDevice {
        guard let device = try shortcutDevices().first(where: { $0.id == id }) else {
            throw WakeOnLANError.deviceNotFound
        }
        try await send(device)
        return device
    }

    private func send(_ device: WakeDevice) async throws {
        guard sendingID == nil else { throw WakeOnLANError.sendInProgress }
        sendingID = device.id
        defer { sendingID = nil }
        try await sender(device.validated())
    }

    private func persist(_ updated: [WakeDevice]) throws {
        // SecureOn credentials stay in the device-only Keychain, outside the profile JSON.
        let profiles = updated.map { device in
            var profile = device
            profile.secureOnPassword = ""
            return profile
        }
        let data = try JSONEncoder().encode(profiles)
        defaults.set(data, forKey: Self.defaultsKey)
        devices = updated
        loadingError = nil
        NetUtilsShortcuts.updateAppShortcutParameters()
    }
}
