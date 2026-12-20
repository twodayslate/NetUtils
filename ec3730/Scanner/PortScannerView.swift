import SwiftUI
import UniformTypeIdentifiers

struct PortScannerView: View {
    @Bindable var model: ScannerModel
    @State private var filter = ResultFilter.open
    @State private var showingExporter = false
    @State private var exportFormat = ScanExportFormat.text
    @State private var exportDocument = ScanExportDocument(content: "")
    @State private var exportError: String?
    @FocusState private var inputFocused: Bool
    private let displayLimit = 1000

    private enum ResultFilter: String, CaseIterable, Identifiable {
        case open = "Open"
        case noReply = "No reply"
        case all = "All"
        var id: String {
            rawValue
        }

        func includes(_ result: ScanPortResult) -> Bool {
            switch self {
            case .open: return result.state == .open
            case .noReply: return result.state == .noReply
            case .all: return true
            }
        }
    }

    private var matchingResults: [ScanPortResult] {
        model.results.filter(filter.includes).sorted {
            $0.port == $1.port ? $0.transport.rawValue < $1.transport.rawValue : $0.port < $1.port
        }
    }

    var body: some View {
        Form {
            targetSection
            optionsSection
            actionSection
            if model.report != nil || !model.results.isEmpty { resultsSection }
        }
        .scrollDismissesKeyboard(.interactively)
        .fileExporter(isPresented: $showingExporter, document: exportDocument,
                      contentType: exportFormat.contentType, defaultFilename: "NetUtils-scan.\(exportFormat.extensionName)") { result in
            if case let .failure(error) = result { exportError = error.localizedDescription }
        }
        .alert("Couldn’t export scan", isPresented: Binding(
            get: { exportError != nil }, set: { if !$0 { exportError = nil } }
        )) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private var targetSection: some View {
        Section {
            TextField("IP address or hostname", text: $model.host)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .focused($inputFocused)
                .submitLabel(.go)
                .onSubmit(start)
                .accessibilityIdentifier("scanner-host")
            Picker("Protocol", selection: $model.protocolSelection) {
                ForEach(ScanProtocolSelection.allCases) { selection in Text(selection.rawValue).tag(selection) }
            }
            .accessibilityIdentifier("scanner-protocol")
            Picker("Ports", selection: $model.preset) {
                ForEach(ScanPreset.allCases) { preset in Text(preset.rawValue).tag(preset) }
            }
            .accessibilityIdentifier("scanner-preset")
            if model.preset == .custom {
                TextField("80,443,8000-8010", text: $model.customPorts)
                    .keyboardType(.numbersAndPunctuation)
                    .focused($inputFocused)
                    .accessibilityIdentifier("scanner-ports")
            }
        } header: {
            Text("Device")
        } footer: {
            Text("Check a device on your connected local network. Use Bonjour to find advertised services and their ports.")
        }
        .disabled(model.isRunning)
    }

    private var optionsSection: some View {
        Section {
            DisclosureGroup("Scan options") {
                Picker("IP version", selection: $model.addressFamily) {
                    ForEach(ScanAddressFamily.allCases) { family in Text(family.rawValue).tag(family) }
                }
                Picker("Timing", selection: $model.timing) {
                    ForEach(ScanTiming.allCases) { timing in Text(timing.rawValue).tag(timing) }
                }
                Stepper("Retries: \(model.retries)", value: $model.retries, in: 0 ... 2)
                Toggle("Read service details", isOn: $model.readServiceDetails)
                Text("Read server greetings and request HTTP headers on common web ports. UDP uses DNS and NTP queries on their standard ports, and empty datagrams on other ports.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("\(model.timing.concurrency) connections at a time, with a \(model.timing.timeout.formatted()) second timeout per attempt.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .disabled(model.isRunning)
    }

    private var actionSection: some View {
        Section {
            Button {
                if model.isRunning { model.cancel() } else { start() }
            } label: {
                Label(model.isRunning ? "Stop scan" : "Scan ports", systemImage: model.isRunning ? "stop.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .disabled(!model.isRunning && model.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("scanner-scan")

            if model.isRunning {
                ProgressView(value: Double(model.results.count), total: Double(max(1, model.total))) {
                    Text(model.status)
                } currentValueLabel: {
                    Text("\(model.results.count) of \(model.total)")
                }
                .accessibilityIdentifier("scanner-progress")
            } else if model.total > 0 {
                LabeledContent(model.status, value: "\(model.results.count) of \(model.total)")
                    .accessibilityIdentifier("scanner-status")
            }
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("scanner-error")
            }
            if model.needsPermission { ScannerPermissionButton() }
        }
    }

    private var resultsSection: some View {
        let matches = matchingResults
        return Section {
            if let report = model.report {
                LabeledContent("Address", value: "\(report.target.address) · \(report.target.family)")
                    .textSelection(.enabled)
            }
            Picker("Results", selection: $filter) {
                ForEach(ResultFilter.allCases) { filter in Text(filter.rawValue).tag(filter) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("scanner-result-filter")

            if matches.isEmpty {
                Text(model.isRunning ? "Waiting for matching results…" : "No matching results. Select All to review every check.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(matches.prefix(displayLimit))) { result in ScanResultRow(result: result) }
            if matches.count > displayLimit {
                Text("Showing the first \(displayLimit) results. Exports include every completed check.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !model.isRunning, let report = model.report {
                Menu {
                    ForEach(ScanExportFormat.allCases) { format in
                        Button(format.rawValue) { export(report, format: format) }
                    }
                } label: {
                    Label("Export results", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("scanner-export")
            }
        } header: {
            Text("Results · \(model.openCount) open")
        } footer: {
            Text("Service labels describe the usual use of a port. A banner can identify a service more precisely. No reply is inconclusive; a UDP port may be open or filtered, or may ignore the request.")
        }
    }

    private func start() {
        inputFocused = false
        model.start()
    }

    private func export(_ report: ScanReport, format: ScanExportFormat) {
        do {
            exportDocument = try ScanExportDocument(content: format.render(report))
            exportFormat = format
            showingExporter = true
        } catch { exportError = error.localizedDescription }
    }
}

private struct ScanResultRow: View {
    let result: ScanPortResult

    var body: some View {
        DisclosureGroup {
            Text(result.detail).font(.callout)
            LabeledContent("Time", value: "\(result.milliseconds.formatted(.number.precision(.fractionLength(1)))) ms")
            LabeledContent("Attempts", value: String(result.attempts))
            if let banner = result.banner {
                Text(result.transport == .udp ? "Reply bytes" : "Service response").font(.caption).foregroundStyle(.secondary)
                Text(banner).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(result.port)/\(result.transport.rawValue.lowercased())").monospaced()
                    Spacer()
                    Text(result.state.title).foregroundStyle(result.state == .open ? .green : .secondary)
                }
                Text(result.serviceName).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("scanner-result-\(result.transport.rawValue.lowercased())-\(result.port)")
    }
}

struct ScannerPermissionButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
    }
}

private enum ScanExportFormat: String, CaseIterable, Identifiable {
    case text = "Text"
    case json = "JSON"
    case csv = "CSV"
    case xml = "XML"
    var id: String {
        rawValue
    }

    var extensionName: String {
        self == .text ? "txt" : rawValue.lowercased()
    }

    var contentType: UTType {
        switch self {
        case .text: return .plainText
        case .json: return .json
        case .csv: return .commaSeparatedText
        case .xml: return .xml
        }
    }

    func render(_ report: ScanReport) throws -> String {
        switch self {
        case .text: return report.text()
        case .json: return try report.json()
        case .csv: return report.csv()
        case .xml: return report.xml()
        }
    }
}

private struct ScanExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText, .json, .commaSeparatedText, .xml]
    var content: String
    init(content: String) {
        self.content = content
    }

    init(configuration: ReadConfiguration) throws {
        content = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration _: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(content.utf8))
    }
}
