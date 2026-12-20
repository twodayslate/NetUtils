import SwiftUI

struct ScannerView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case ports = "Ports"
        case bonjour = "Bonjour"
        var id: String {
            rawValue
        }
    }

    @State private var mode = Mode.ports
    @State private var scanner = ScannerModel()
    @State private var bonjour = BonjourScanner()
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
            if mode == .ports { bonjour.stop() } else { scanner.cancel() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { stop() }
        }
        .onDisappear(perform: stop)
    }

    private func stop() {
        scanner.cancel()
        bonjour.stop()
    }
}

#if DEBUG
    #Preview {
        NavigationStack { ScannerView() }
    }
#endif
