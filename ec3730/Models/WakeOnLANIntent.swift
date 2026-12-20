import AppIntents
import Foundation

struct WakeDeviceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Wake-on-LAN Device"
    static let defaultQuery = WakeDeviceQuery()

    let id: UUID
    @Property(title: "Name") var name: String
    @Property(title: "MAC Address") var macAddress: String

    init(device: WakeDevice) {
        id = device.id
        name = device.name
        macAddress = device.macAddress
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(macAddress)")
    }
}

struct WakeDeviceQuery: EntityStringQuery {
    @Dependency(default: { await WakeOnLANStore.shared }) var store: WakeOnLANStore

    func entities(for identifiers: [UUID]) async throws -> [WakeDeviceEntity] {
        let devices = try await store.shortcutDevices()
        let matches = Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.compactMap { matches[$0].map(WakeDeviceEntity.init) }
    }

    func suggestedEntities() async throws -> [WakeDeviceEntity] {
        try await store.shortcutDevices().prefix(20).map(WakeDeviceEntity.init)
    }

    func entities(matching string: String) async throws -> [WakeDeviceEntity] {
        let search = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await store.shortcutDevices().filter { device in
            search.isEmpty || device.name.localizedStandardContains(search) ||
                device.macAddress.localizedStandardContains(search) ||
                device.address.localizedStandardContains(search)
        }.map(WakeDeviceEntity.init)
    }
}

struct WakeOnLANIntent: AppIntent {
    static let title: LocalizedStringResource = "Wake on LAN"
    static let description = IntentDescription("""
    Send a wake-on-LAN magic packet to a device saved in NetUtils. Add devices in Pages → Wake-on-LAN \
    and allow Local Network access before using this action. A sent packet does not confirm the device \
    woke up.
    """)
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Device") var device: WakeDeviceEntity
    @Dependency(default: { await WakeOnLANStore.shared }) var store: WakeOnLANStore

    static var parameterSummary: some ParameterSummary {
        Summary("Wake \(\.$device) on LAN")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let saved = try await store.sendSavedDevice(id: device.id)
        return .result(dialog: """
        Sent a magic packet to \(saved.name). The device does not confirm receipt or whether it woke up.
        """)
    }
}

struct NetUtilsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WakeOnLANIntent(),
            phrases: [
                "Wake \(\.$device) with \(.applicationName)",
                "Wake a device with \(.applicationName)",
            ],
            shortTitle: "Wake on LAN",
            systemImageName: "power"
        )
    }
}
