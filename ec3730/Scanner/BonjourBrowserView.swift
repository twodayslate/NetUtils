import SwiftUI

struct BonjourBrowserView: View {
    @Bindable var scanner: BonjourScanner
    let useService: (ResolvedBonjourService, ScanTransport) -> Void

    var body: some View {
        List {
            Section {
                Button {
                    if scanner.isBrowsing { scanner.stop() } else { scanner.start() }
                } label: {
                    Label(scanner.isBrowsing ? "Stop discovery" : "Discover services",
                          systemImage: scanner.isBrowsing ? "stop.fill" : "bonjour")
                        .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("bonjour-discover")
                if scanner.isBrowsing {
                    HStack { ProgressView(); Text("Browsing local services…") }
                        .accessibilityIdentifier("bonjour-progress")
                }
                if let error = scanner.error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                }
                if scanner.needsPermission { ScannerPermissionButton() }
            } footer: {
                Text("Find advertised web, SSH, file sharing, printing, screen sharing, media, and device services. Devices that don’t advertise these Bonjour services won’t appear.")
            }

            Section("Services · \(scanner.services.count)") {
                if scanner.services.isEmpty {
                    ContentUnavailableView(scanner.isBrowsing ? "Listening for services" : "Bonjour discovery",
                                           systemImage: "bonjour", description: Text("Discover services on your local network, then select one to see its host, port, and TXT records."))
                }
                ForEach(scanner.services) { service in
                    NavigationLink {
                        BonjourServiceView(service: service, useService: useService)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(service.name).font(.headline)
                            Text("\(service.type) · \(service.domain)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("bonjour-service-\(service.name)")
                }
            }
        }
    }
}

private struct BonjourServiceView: View {
    let service: BonjourService
    let useService: (ResolvedBonjourService, ScanTransport) -> Void
    @State private var resolved: ResolvedBonjourService?
    @State private var isResolving = true
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    private var records: [String: String] {
        resolved?.records ?? service.records
    }

    var body: some View {
        List {
            Section("Service") {
                LabeledContent("Name", value: service.name)
                LabeledContent("Type", value: service.type)
                LabeledContent("Domain", value: service.domain)
                if let resolved {
                    LabeledContent("Host", value: resolved.hostname).textSelection(.enabled)
                    LabeledContent("Port", value: "\(resolved.port)/\(service.transport.rawValue.lowercased())")
                }
                if isResolving { ProgressView("Resolving service…") }
                if let error { Text(error).foregroundStyle(.red) }
            }
            if let resolved, resolved.port > 0 {
                Section {
                    Button {
                        dismiss()
                        useService(resolved, service.transport)
                    } label: {
                        Label("Use in Port Scanner", systemImage: "network")
                    }
                    .accessibilityIdentifier("bonjour-use-service")
                } footer: {
                    Text("Fills in this host and its advertised port. Start the scan when you’re ready.")
                }
            }
            Section("TXT records") {
                if records.isEmpty { Text("No TXT records advertised.").foregroundStyle(.secondary) }
                ForEach(records.keys.sorted(), id: \.self) { key in
                    LabeledContent(key, value: records[key] ?? "").textSelection(.enabled)
                }
            }
        }
        .navigationTitle(service.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: service.id) {
            do { resolved = try await BonjourResolver(service: service).resolve() } catch is CancellationError { return } catch { self.error = error.localizedDescription }
            isResolving = false
        }
    }
}
