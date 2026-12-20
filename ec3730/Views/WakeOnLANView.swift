import SwiftUI

struct WakeOnLANView: View {
    @State private var store = WakeOnLANStore.shared
    @State private var editingDevice: WakeDevice?
    @State private var deletingDevice: WakeDevice?

    var body: some View {
        @Bindable var store = store
        List {
            if store.devices.isEmpty {
                WakeOnLANEmptyState { editingDevice = WakeDevice() }
            } else {
                Section("Saved Devices") {
                    ForEach(store.devices) { device in
                        WakeDeviceRow(device: device, sending: store.sendingID == device.id) {
                            Task { await store.wake(device) }
                        } edit: {
                            editingDevice = device
                        }
                        .disabled(store.sendingID != nil)
                        .swipeActions {
                            Button("Delete", role: .destructive) { deletingDevice = device }
                        }
                        .contextMenu {
                            Button("Edit", systemImage: "pencil") { editingDevice = device }
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                deletingDevice = device
                            }
                        }
                    }
                }
            }

            WakeOnLANHelpSection()
        }
        .navigationTitle("Wake-on-LAN")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add Device", systemImage: "plus") { editingDevice = WakeDevice() }
                    .accessibilityIdentifier("wol-add-device")
            }
        }
        .sheet(item: $editingDevice) { device in
            NavigationStack {
                let isNew = !store.devices.contains(where: { $0.id == device.id })
                WakeDeviceEditor(device: device, isNew: isNew) {
                    try store.save($0)
                }
            }
        }
        .alert(Text(store.messageTitle), isPresented: $store.showMessage) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.message)
        }
        .confirmationDialog("Delete Device?", isPresented: Binding(
            get: { deletingDevice != nil },
            set: { if !$0 { deletingDevice = nil } }
        ), titleVisibility: .visible, presenting: deletingDevice) { device in
            Button("Delete", role: .destructive) { store.delete(device) }
        } message: { device in
            Text("Delete \(device.name) from saved devices?")
        }
    }
}

private struct WakeOnLANEmptyState: View {
    let addDevice: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "power")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Wake a Device").font(.title2.bold())
            Text("Save a computer’s MAC address to send a wake-on-LAN magic packet.")
                .foregroundStyle(.secondary)
            Button(action: addDevice) {
                HStack {
                    Image(systemName: "plus")
                    Text("Add Device")
                }
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("wol-add-first-device")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .listRowBackground(Color.clear)
    }
}

private struct WakeDeviceRow: View {
    let device: WakeDevice
    let sending: Bool
    let wake: () -> Void
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: edit) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(device.name).font(.headline).foregroundStyle(.primary)
                        Text(device.macAddress).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                        Text("\(device.address):\(device.port)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "pencil").foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit \(device.name)")
            .accessibilityIdentifier("wol-edit-\(device.id)")

            Button(action: wake) {
                HStack {
                    if sending { ProgressView() } else { Image(systemName: "power") }
                    Text(sending ? LocalizedStringResource("Sending…") : "Wake")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("Wake \(device.name)")
            .accessibilityIdentifier("wol-wake-\(device.id)")
        }
        .padding(.vertical, 6)
    }
}

private struct WakeDeviceEditor: View {
    private enum Field: Hashable {
        case name, macAddress, address, port, password
    }

    @State private var device: WakeDevice
    let isNew: Bool
    let save: (WakeDevice) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var validationError: String?
    @FocusState private var focusedField: Field?

    init(device: WakeDevice, isNew: Bool, save: @escaping (WakeDevice) throws -> Void) {
        _device = State(initialValue: device)
        self.isNew = isNew
        self.save = save
    }

    var body: some View {
        Form {
            if let validationError {
                Section {
                    Text(validationError).foregroundStyle(.red)
                        .accessibilityIdentifier("wol-validation-error")
                }
            }
            Section("Device") {
                LabeledContent("Name") {
                    TextField("Office PC", text: $device.name)
                        .focused($focusedField, equals: .name)
                        .accessibilityIdentifier("wol-name")
                }
                LabeledContent("MAC Address") {
                    TextField("00:11:22:33:44:55", text: $device.macAddress)
                        .focused($focusedField, equals: .macAddress)
                        .accessibilityIdentifier("wol-mac")
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
            }
            Section {
                LabeledContent("Destination") {
                    TextField("255.255.255.255", text: $device.address)
                        .focused($focusedField, equals: .address)
                        .accessibilityIdentifier("wol-address")
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                LabeledContent("UDP Port") {
                    TextField("9", text: $device.port)
                        .focused($focusedField, equals: .port)
                        .accessibilityIdentifier("wol-port")
                        .keyboardType(.numberPad)
                }
            } header: {
                Text("Network")
            } footer: {
                Text("""
                Use 255.255.255.255 for your local network, or enter a subnet broadcast address such as \
                192.168.1.255. You can also enter a hostname or DDNS name that resolves to IPv4. \
                Ports 9 and 7 are common. Unicast destinations require a device or router that can \
                deliver packets to the sleeping computer.
                """)
            }
            Section {
                Toggle("Use SecureOn", isOn: $device.requiresSecureOn)
                    .accessibilityIdentifier("wol-use-secureon")
                    .onChange(of: device.requiresSecureOn) { _, enabled in
                        if !enabled { device.secureOnPassword = "" }
                    }
                if device.requiresSecureOn {
                    SecureField("SecureOn Password", text: $device.secureOnPassword)
                        .focused($focusedField, equals: .password)
                        .accessibilityIdentifier("wol-password")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } footer: {
                Text("""
                Only for devices configured with a six-byte SecureOn password. Enter 12 hexadecimal digits. \
                When editing, leave the password blank to keep it, or turn off Use SecureOn to remove it. \
                Re-enter the password after restoring to another device. SecureOn is sent in the packet \
                and is not encrypted.
                """)
            }
        }
        .navigationTitle(isNew ? LocalizedStringKey("Add Device") : "Edit Device")
        .navigationBarTitleDisplayMode(.inline)
        .submitLabel(.done)
        .onSubmit { focusedField = nil }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = nil }
                    .accessibilityIdentifier("wol-keyboard-done")
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    focusedField = nil
                    do {
                        try save(device)
                        dismiss()
                    } catch {
                        validationError = error.localizedDescription
                    }
                }
                .accessibilityIdentifier("wol-save")
            }
        }
    }
}

private struct WakeOnLANHelpSection: View {
    var body: some View {
        Section {
            Label("Before You Wake", systemImage: "info.circle").font(.headline)
            Text("""
            Enable Wake-on-LAN in the computer’s firmware and network adapter settings. Keep it connected \
            to power and your network; wired Ethernet is usually required.
            """)
            Text("""
            On a Mac, enable “Wake for network access” in System Settings and keep it powered on and \
            plugged in. A shut-down Mac cannot be woken by this packet.
            """)
            Text("""
            Connect this device to the same network using Wi-Fi or Ethernet and allow Local Network access. \
            Routers usually do not forward broadcast packets, so waking over the internet or a VPN requires \
            additional network configuration.
            """)
            Text("A sent packet confirms transmission only. The computer does not report whether it woke up.")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}
