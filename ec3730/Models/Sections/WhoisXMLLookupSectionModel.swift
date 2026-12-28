import Darwin
import Foundation
import SwiftUI

/// Preserves complete vendor payloads so new fields also survive copy, share, and history.
class WhoisXMLLookupSectionModel: HostSectionModel {
    let api: WhoisXMLHostAPI
    @MainActor private var latestRequestID: UUID?

    init(api: WhoisXMLHostAPI, service: Service? = nil) {
        self.api = api
        super.init(WhoisXml.current, service: service ?? WhoisXMLHostService(api))
    }

    required convenience init() { self.init(api: .domainAvailability) }

    override var demoUrl: URL {
        URL(string: api == .domainAvailability ? "https://google.com" : "https://example.com")!
    }

    @MainActor
    override var demoModel: HostSectionModel {
        let model = WhoisXMLLookupSectionModel(api: api)
        _ = try? model.initDemoData()
        return model
    }

    @MainActor
    override func initDemoData() throws -> Data? {
        try configure(with: Data(api.demoJSON.utf8))
    }

    @MainActor
    override func configure(with data: Data) throws -> Data? {
        reset()
        let object = try JSONSerialization.jsonObject(with: data)
        guard JSONSerialization.isValidJSONObject(object) else { throw DataFeedError.parse }
        if api == .screenshot {
            guard let payload = object as? [String: Any], let base64 = payload["imageBase64"] as? String,
                  let imageData = Data(base64Encoded: base64), let image = UIImage(data: imageData) else {
                throw DataFeedError.parse
            }
            content = [.custom(shareable: image, content: AnyView(
                Image(uiImage: image).resizable().scaledToFit()
                    .accessibilityLabel("Website screenshot")
            ))]
        } else if hasRecords(object) {
            content = HostJSONResult.rows(object)
        }
        let saved = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        latestData = saved
        dataToCopy = String(data: saved, encoding: .utf8)
        return saved
    }

    @MainActor
    @discardableResult
    override func query(url: URL? = nil) async throws -> Data {
        try Task.checkCancellation()
        let requestID = UUID()
        latestRequestID = requestID
        reset()
        guard let url, let rawHost = CachedLookupPolicy.supportedHost(for: url) else {
            throw URLError(.badURL)
        }
        latestQueriedUrl = url
        latestQueryDate = .now
        guard canQuery(url: url) else { throw MoreStoreKitError.NotPurchased }

        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        var input: [String: Any?] = ["domain": host, "url": url, "minimumBalance": api.creditsPerLookup - 1]
        if api.requiresAddress, !usesFreeCache(for: url) {
            input["ipAddress"] = try await Self.resolve(host, ipv4Only: api.requiresIPv4)
        }
        try Task.checkCancellation()
        guard latestRequestID == requestID else { throw CancellationError() }
        let response: JSONAny = try await service.query(queryParameters(input))
        try Task.checkCancellation()
        guard latestRequestID == requestID else { throw CancellationError() }
        let data = try JSONEncoder().encode(response)
        return try configure(with: data) ?? data
    }

    /// DNS resolution runs off the main actor and never sends a domain to an IP-only API.
    private static func resolve(_ host: String, ipv4Only: Bool) async throws -> String {
        if WhoisXMLHostAPI.isAddress(host, ipv4Only: ipv4Only) { return host }
        return try await Task.detached(priority: .utility) {
            var hints = addrinfo()
            hints.ai_family = ipv4Only ? AF_INET : AF_UNSPEC
            hints.ai_socktype = SOCK_STREAM
            var result: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else {
                throw URLError(.cannotFindHost)
            }
            defer { freeaddrinfo(first) }
            var value = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(first.pointee.ai_addr, first.pointee.ai_addrlen, &value, socklen_t(value.count), nil, 0, NI_NUMERICHOST) == 0 else {
                throw URLError(.cannotFindHost)
            }
            return String(cString: value)
        }.value
    }

    /// Counts and query metadata do not turn an empty record collection into a result.
    private func hasRecords(_ object: Any) -> Bool {
        guard let payload = object as? [String: Any] else { return Self.hasValues(object) }
        let result = payload["result"] as? [String: Any]
        let records: Any? = switch api {
        case .discovery, .reverseWhois: payload["domainsList"]
        case .subdomains: result?["records"]
        case .reverseIP, .reverseMX, .reverseNS, .reverseDNS: payload["result"]
        case .sslCertificates: payload["certificates"]
        case .ipNetblocks: result?["inetnums"] ?? result?["records"]
        default: nil
        }
        return Self.hasValues(records ?? object)
    }

    /// Empty containers and null values have no records to display.
    private static func hasValues(_ value: Any) -> Bool {
        if let object = value as? [String: Any] { return object.values.contains(where: hasValues) }
        if let array = value as? [Any] { return array.contains(where: hasValues) }
        return !(value is NSNull)
    }
}

/// Shared lossless rows for provider JSON, with bounded nesting in the Host list.
enum HostJSONResult {
    private static let acronyms: Set<String> = ["SPF", "DMARC", "DKIM", "MX", "DNS", "IP", "URL", "ASN", "TTL", "SSL", "HTTP"]
    @MainActor
    static func rows(_ value: Any, depth: Int = 0) -> [CopyCellType] {
        if let object = value as? [String: Any] {
            return object.keys.sorted().map { key in row(title: title(key), value: object[key]!, depth: depth) }
        }
        if let array = value as? [Any] {
            // Numbered record titles keep otherwise identical entries distinct in the existing cell view.
            return array.enumerated().map { row(title: String(localized: "Record \($0.offset + 1)"), value: $0.element, depth: depth) }
        }
        return [.content(display(value), style: .expandable)]
    }

    @MainActor
    private static func row(title: String, value: Any, depth: Int) -> CopyCellType {
        let isContainer = value is [String: Any] || value is [Any]
        if isContainer, depth < 6 {
            let children = rows(value, depth: depth + 1)
            return children.isEmpty ? .row(title: title, content: String(localized: "No records found"))
                : .multiple(title: title, contents: children)
        }
        return .row(title: title, content: display(value), style: .expandable)
    }

    private static func display(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let text = value as? String { return text }
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "true" : "false") : number.stringValue
        }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted]),
           let text = String(data: data, encoding: .utf8) { return text }
        return String(describing: value)
    }

    private static func title(_ key: String) -> String {
        let known = ["ip": "IP", "ipAddress": "IP Address", "domainName": "Domain Name", "asn": "ASN", "ttl": "TTL", "dns": "DNS", "ssl": "SSL", "URL": "URL"]
        if let title = known[key] { return title }
        let title = key.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ").capitalized
        return title.split(separator: " ").map {
            acronyms.contains($0.uppercased()) ? $0.uppercased() : String($0)
        }.joined(separator: " ")
    }
}

extension WhoisXMLHostAPI {
    var demoJSON: String {
        switch self {
        case .domainAvailability: return #"{"DomainInfo":{"domainName":"google.com","domainAvailability":"UNAVAILABLE"}}"#
        case .reverseIP, .reverseMX, .reverseNS: return #"{"query":"example.com","result":[{"name":"example.net","firstSeen":"2025-01-01","lastVisit":"2026-01-01"}],"size":1}"#
        case .reverseDNS: return #"{"result":[{"domain":"example.com","value":"ns1.example.com hostmaster.example.com 1 3600 600 86400 300"}]}"#
        case .reverseWhois: return #"{"domainsCount":2,"domainsList":["example.com","example.net"]}"#
        case .subdomains: return #"{"result":{"count":2,"records":[{"domain":"www.example.com"},{"domain":"mail.example.com"}]}}"#
        case .discovery: return #"{"domainsList":["example.com","www.example.com"],"domainsCount":2}"#
        case .ipNetblocks: return #"{"result":{"count":1,"records":[{"inetnum":"192.0.2.0 - 192.0.2.255","netname":"TEST-NET-1","country":"US"}]}}"#
        case .sslCertificates: return #"{"certificates":[{"subject":{"commonName":"example.com"},"issuer":{"organization":"Example Certificate Authority"},"validFrom":"2026-01-01","validTo":"2027-01-01"}]}"#
        case .threatIntelligence: return #"{"results":[],"total":0}"#
        case .screenshot: return #"{"imageBase64":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGP4DwQACfsD/fteaysAAAAASUVORK5CYII="}"#
        case .domainInfo: return #"{"domainName":"example.com","registrarName":"Example Registrar","createdDate":"1995-08-14"}"#
        case .vpnProxy: return #"{"ip":"192.0.2.1","classification":"unknown","is_vpn":false,"is_proxy":false,"is_tor":false}"#
        case .techRecon: return #"{"domain":"example.com","hosting_provider":"Example Hosting","tech_count":1,"technologies":[{"technology":"Nginx","category":"web-server"}]}"#
        case .typosquatting: return #"{"domainName":"example.com","groups":[]}"#
        }
    }
}
