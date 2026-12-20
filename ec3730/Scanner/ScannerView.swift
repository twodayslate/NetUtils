import SwiftUI

struct ScannerView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case lan = "LAN"
        case ports = "Ports"
        case bonjour = "Bonjour"
        var id: String {
            rawValue
        }
    }

    @State private var mode = Mode.ports
    @State private var scanner = ScannerModel()
    @State private var bonjour = BonjourScanner()
    @State private var lan = makeLANModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            Picker("Scanner", selection: $mode) {
                ForEach(Mode.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }
            .pickerStyle(.segmented)
            .padding()
            .accessibilityIdentifier("scanner-mode")

            switch mode {
            case .lan:
                LANBrowserView(model: lan) { host, interfaceIndex in
                    scanner.useLANHost(host, interfaceIndex: interfaceIndex)
                    mode = .ports
                }
            case .ports:
                PortScannerView(model: scanner)
            case .bonjour:
                BonjourBrowserView(scanner: bonjour) { service, transport in
                    scanner.useBonjourService(service, transport: transport)
                    mode = .ports
                }
            }
        }
        .background(Color(UIColor.systemGroupedBackground))
        .navigationTitle("Scanner")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: mode) { _, mode in
            if mode != .ports { scanner.cancel() }
            if mode != .bonjour { bonjour.stop() }
            if mode != .lan { lan.cancel() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { stop() }
        }
        .onDisappear(perform: stop)
    }

    private func stop() {
        scanner.cancel()
        bonjour.stop()
        lan.cancel()
    }

    private static func makeLANModel() -> LANDiscoveryModel {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("UI-Testing") {
                return LANDiscoveryModel(networksProvider: {
                    [LANNetwork(address: "127.0.0.1", mask: "255.255.255.252", interfaceIndex: 1,
                                interfaceName: "Local test fixture")].compactMap { $0 }
                })
            }
        #endif
        return LANDiscoveryModel()
    }
}

#if DEBUG
    #Preview {
        NavigationStack { ScannerView() }
    }
#endif
