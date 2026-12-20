import Foundation
import Network
import Observation

struct BonjourService: Identifiable, Hashable, Sendable {
    let name: String
    let type: String
    let domain: String
    let interfaceIndex: UInt32
    var records: [String: String] = [:]

    var id: String {
        "\(name)|\(type)|\(domain)|\(interfaceIndex)"
    }

    var transport: ScanTransport {
        type.contains("._udp") ? .udp : .tcp
    }

    static let supportedTypes = [
        "_http._tcp", "_https._tcp", "_ssh._tcp", "_sftp-ssh._tcp", "_smb._tcp",
        "_afpovertcp._tcp", "_rfb._tcp", "_ipp._tcp", "_ipps._tcp", "_printer._tcp",
        "_airplay._tcp", "_raop._tcp", "_googlecast._tcp", "_workstation._tcp", "_device-info._tcp",
    ]

    static func txtRecords(_ record: NWTXTRecord) -> [String: String] {
        Dictionary(record.map { key, entry in
            let value: String
            switch entry {
            case .none, .empty: value = ""
            case let .string(text): value = text
            case let .data(data): value = String(data: data, encoding: .utf8) ?? data.base64EncodedString()
            @unknown default: value = ""
            }
            return (key, value)
        }, uniquingKeysWith: { first, _ in first })
    }
}

@MainActor
@Observable
final class BonjourScanner {
    private(set) var services: [BonjourService] = []
    private(set) var isBrowsing = false
    private(set) var error: String?
    private(set) var needsPermission = false
    @ObservationIgnored private var browsers: [NWBrowser] = []
    @ObservationIgnored private var resultsByType: [String: [BonjourService]] = [:]
    @ObservationIgnored private var generation = UUID()
    private static let queue = DispatchQueue(label: "NetUtils.scanner.bonjour", qos: .userInitiated)

    func start() {
        stop()
        services = []
        resultsByType = [:]
        error = nil
        needsPermission = false
        isBrowsing = true
        let token = generation
        for type in BonjourService.supportedTypes {
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: "local."), using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                let services = results.compactMap { result -> BonjourService? in
                    guard case let .service(name, type, domain, interface) = result.endpoint else { return nil }
                    var service = BonjourService(name: name, type: type, domain: domain,
                                                 interfaceIndex: UInt32(interface?.index ?? result.interfaces.first?.index ?? 0))
                    if case let .bonjour(record) = result.metadata {
                        service.records = BonjourService.txtRecords(record)
                    }
                    return service
                }
                Task { @MainActor [weak self] in
                    guard let self, generation == token, isBrowsing else { return }
                    resultsByType[type] = services
                    self.services = resultsByType.values.flatMap { $0 }.sorted {
                        $0.name.localizedStandardCompare($1.name) == .orderedAscending
                            || ($0.name == $1.name && $0.id < $1.id)
                    }
                }
            }
            browser.stateUpdateHandler = { [weak self] state in
                let failure: NWError
                switch state {
                case let .failed(error), let .waiting(error): failure = error
                default: return
                }
                Task { @MainActor [weak self] in
                    guard let self, generation == token, isBrowsing else { return }
                    if case .dns(-65570) = failure {
                        stop()
                        needsPermission = true
                        error = "Allow Local Network access in Settings to discover Bonjour services."
                    } else {
                        error = "Bonjour discovery: \(failure.localizedDescription)"
                        if case .failed = state { stop() }
                    }
                }
            }
            browsers.append(browser)
            browser.start(queue: Self.queue)
        }
    }

    func stop() {
        generation = UUID()
        for browser in browsers {
            browser.browseResultsChangedHandler = nil
            browser.stateUpdateHandler = nil
            browser.cancel()
        }
        browsers = []
        isBrowsing = false
    }
}
