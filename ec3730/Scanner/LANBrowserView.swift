import SwiftUI

struct LANBrowserView: View {
    @Bindable var model: LANDiscoveryModel
    let useHost: (String, UInt32) -> Void

    var body: some View {
        Form {
            Section {
                if model.networks.isEmpty {
                    ContentUnavailableView("No local IPv4 network", systemImage: "wifi.slash",
                                           description: Text("Connect to Wi-Fi or Ethernet to discover nearby devices. Bonjour can also discover advertised IPv6 services."))
                } else {
                    Picker("Network", selection: $model.selectedNetworkID) {
                        ForEach(model.networks) { network in Text(network.title).tag(network.id) }
                    }
                    .accessibilityIdentifier("lan-network")
                    if let network = model.selectedNetwork {
                        LabeledContent("Subnet", value: network.subnet)
                        if network.blockCount > 1 {
                            Stepper("Address block \(model.block + 1) of \(network.blockCount)", value: $model.block,
                                    in: 0 ... network.blockCount - 1)
                        }
                        Text(model.rangeLabel).font(.caption).monospaced()
                    }
                }
                Button("Refresh networks", systemImage: "arrow.clockwise", action: model.refreshNetworks)
            } header: {
                Text("Local network")
            } footer: {
                Text("Send one ping to each address in the displayed range, up to 256 addresses per discovery. Larger networks are split into selectable address blocks.")
            }
            .disabled(model.isRunning)

            Section {
                Button {
                    if model.isRunning { model.cancel() } else { model.start() }
                } label: {
                    Label(model.isRunning ? "Stop discovery" : "Discover devices", systemImage: model.isRunning ? "stop.fill" : "network")
                        .frame(maxWidth: .infinity)
                }
                .disabled(!model.isRunning && model.addresses.isEmpty)
                .accessibilityIdentifier("lan-discover")
                if model.isRunning {
                    ProgressView(value: Double(model.results.count), total: Double(max(1, model.total))) {
                        Text(model.status)
                    } currentValueLabel: {
                        Text("\(model.results.count) of \(model.total)")
                    }
                    .accessibilityIdentifier("lan-progress")
                } else if model.total > 0 {
                    LabeledContent(model.status, value: "\(model.results.count) of \(model.total)")
                }
                if let error = model.error { Text(error).foregroundStyle(.red) }
            }

            if model.total > 0 {
                Section {
                    Text(model.scannedRange).font(.caption).monospaced()
                    Picker("Sort", selection: $model.sortOrder) {
                        ForEach(LANDiscoveryModel.SortOrder.allCases) { order in Text(order.rawValue).tag(order) }
                    }
                    .accessibilityIdentifier("lan-sort")
                    Toggle("Show no-reply addresses", isOn: $model.showAll)
                        .accessibilityIdentifier("lan-show-all")
                    ForEach(model.visibleResults) { result in
                        Button {
                            model.cancel()
                            useHost(result.address, result.interfaceIndex)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(result.address).monospaced()
                                    Spacer()
                                    Text(result.state.rawValue).foregroundStyle(result.state == .replied ? .green : .secondary)
                                }
                                if let time = result.milliseconds {
                                    Text("\(time.formatted(.number.precision(.fractionLength(1)))) ms").font(.caption).foregroundStyle(.secondary)
                                }
                                if result.state == .failed { Text(result.detail).font(.caption).foregroundStyle(.secondary) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("lan-host-\(result.address)")
                    }
                    if model.visibleResults.isEmpty {
                        Text(model.isRunning ? "Waiting for devices to reply…" : "No matching results. Try Bonjour to find advertised services.")
                            .foregroundStyle(.secondary)
                    }
                    if !model.isRunning, !model.results.isEmpty {
                        ShareLink("Share discovery results", item: model.textReport)
                    }
                } header: {
                    Text("Devices · \(model.replyCount) replied")
                } footer: {
                    Text("A missing ping reply doesn’t establish that a device is offline. Select a result to fill Port Scanner without starting a scan. Bonjour provides advertised service and device names.")
                }
            }
        }
    }
}
