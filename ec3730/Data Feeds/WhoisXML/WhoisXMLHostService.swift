import Darwin
import Foundation
import UIKit

/// Single-target APIs that can run as sections of a Host lookup.
enum WhoisXMLHostAPI: String, CaseIterable {
    case domainAvailability, reverseIP, reverseMX, reverseNS
    case reverseDNS, reverseWhois, subdomains, discovery, ipNetblocks, sslCertificates
    case threatIntelligence, screenshot, domainInfo, vpnProxy, techRecon, typosquatting

    var name: String {
        switch self {
        case .domainAvailability: return "Domain Availability"
        case .reverseIP: return "Reverse IP"
        case .reverseMX: return "Reverse MX"
        case .reverseNS: return "Reverse NS"
        case .reverseDNS: return "Reverse DNS"
        case .reverseWhois: return "Reverse WHOIS"
        case .subdomains: return "Subdomains"
        case .discovery: return "Domains & Subdomains Discovery"
        case .ipNetblocks: return "IP Netblocks"
        case .sslCertificates: return "SSL Certificates"
        case .threatIntelligence: return "Threat Intelligence"
        case .screenshot: return "Website Screenshot"
        case .domainInfo: return "Domain Info"
        case .vpnProxy: return "VPN & Proxy Detection"
        case .techRecon: return "Website Technologies"
        case .typosquatting: return "Typosquatting"
        }
    }

    var description: String {
        switch self {
        case .domainAvailability: return "Check whether a domain is available to register."
        case .reverseIP: return "Find domains sharing the host's first IPv4 address. Each lookup uses 5 DRS credits."
        case .reverseMX: return "Find domains using the entered mail server. Enter a mail server hostname. Each lookup uses 5 DRS credits."
        case .reverseNS: return "Find domains using the entered name server. Enter a name server hostname. Each lookup uses 5 DRS credits."
        case .reverseDNS: return "Find SOA records matching the entered domain. Each lookup uses 5 DRS credits."
        case .reverseWhois: return "Find current WHOIS records containing the entered hostname."
        case .subdomains: return "List known subdomains of the entered domain. Each lookup uses 10 DRS credits."
        case .discovery: return "Find domains and subdomains under the entered registered domain. Each lookup uses 11 DRS credits."
        case .ipNetblocks: return "Identify the network allocation containing the host's first IP address."
        case .sslCertificates: return "Retrieve the domain's SSL certificate and certificate chain."
        case .threatIntelligence: return "Check the hostname or IP address against threat intelligence data."
        case .screenshot: return "Capture the entered web page, including its path and query."
        case .domainInfo: return "Retrieve a summary of the domain's registration and infrastructure. Each lookup uses 5 DRS credits."
        case .vpnProxy: return "Check the host's first IPv4 address for VPN, proxy, and Tor use."
        case .techRecon: return "Identify the technologies and hosting information of a website."
        case .typosquatting: return "Check whether the domain belongs to a known bulk registration or typosquatting group."
        }
    }

    var host: String {
        let subdomain: String
        switch self {
        case .domainAvailability: subdomain = "domain-availability"
        case .reverseIP: subdomain = "reverse-ip"
        case .reverseMX: subdomain = "reverse-mx"
        case .reverseNS: subdomain = "reverse-ns"
        case .reverseDNS: subdomain = "reverse-dns"
        case .reverseWhois: subdomain = "reverse-whois"
        case .subdomains: subdomain = "subdomains"
        case .discovery: subdomain = "domains-subdomains-discovery"
        case .ipNetblocks: subdomain = "ip-netblocks"
        case .sslCertificates: subdomain = "ssl-certificates"
        case .threatIntelligence: subdomain = "threat-intelligence"
        case .screenshot: subdomain = "website-screenshot"
        case .domainInfo: subdomain = "domain-info"
        case .vpnProxy: subdomain = "vpn-proxy-detection"
        case .techRecon: subdomain = "techrecon"
        case .typosquatting: subdomain = "bulk-registration-risk"
        }
        return subdomain + ".whoisxmlapi.com"
    }

    var serviceID: String { "whoisxml-" + host.replacingOccurrences(of: ".whoisxmlapi.com", with: "") }

    var path: String {
        switch self {
        case .reverseWhois, .discovery, .ipNetblocks: return "/api/v2"
        case .typosquatting: return "/api/v1/checkDomain"
        default: return "/api/v1"
        }
    }

    var usesPOST: Bool {
        [.reverseDNS, .reverseWhois, .discovery].contains(self)
    }

    var requiresAddress: Bool { [.reverseIP, .ipNetblocks, .vpnProxy].contains(self) }
    var requiresIPv4: Bool { [.reverseIP, .vpnProxy].contains(self) }

    var creditsPerLookup: Int {
        switch self {
        case .discovery: return 11
        case .subdomains: return 10
        case .reverseIP, .reverseMX, .reverseNS, .reverseDNS, .domainInfo: return 5
        default: return 1
        }
    }

    var balanceProducts: [String] {
        switch self {
        case .domainAvailability: return ["WHOIS API"] // Explicitly billed to WHOIS credits below.
        case .ipNetblocks: return ["IP Netblocks API"]
        case .sslCertificates: return ["SSL Certificates API"]
        case .threatIntelligence: return ["Threat Intelligence API"]
        case .vpnProxy: return ["VPN & Proxy Detection API", "VPN and Proxy Detection API"]
        case .techRecon: return ["TechRecon API", "TechRecon"]
        default: return ["Domain Research Suite", "DRS"]
        }
    }

    func parameters(host: String, url: URL?, address: String?) -> [String: Any] {
        var parameters: [String: Any] = ["outputFormat": "JSON"]
        switch self {
        case .domainAvailability:
            parameters.merge(["domainName": host, "mode": "DNS_AND_WHOIS", "credits": "WHOIS"]) { _, new in new }
        case .reverseIP: parameters["ip"] = address ?? host
        case .reverseMX: parameters["mx"] = host
        case .reverseNS: parameters["ns"] = host
        case .reverseDNS:
            parameters["recordType"] = "soa"
            parameters["terms"] = [["field": "domain", "term": host]]
        case .reverseWhois:
            parameters = ["basicSearchTerms": ["include": [host]], "searchType": "current", "mode": "purchase", "responseFormat": "json"]
        case .discovery:
            parameters["domains"] = ["include": [host]]
            // The filters apply to separate hostname zones and are combined with AND.
            parameters["subdomains"] = ["include": ["*"]]
        case .ipNetblocks: parameters["ip"] = address ?? host
        case .sslCertificates:
            parameters["domainName"] = host
            parameters["withChain"] = 1
        case .threatIntelligence:
            parameters["ioc"] = host
            parameters["size"] = 100
        case .screenshot:
            var components = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            components?.user = nil
            components?.password = nil
            components?.fragment = nil
            parameters = ["url": components?.string ?? "https://" + host, "credits": "DRS", "imageOutputFormat": "base64", "errorsOutputFormat": "JSON", "type": "png"]
        case .subdomains, .domainInfo, .typosquatting: parameters["domainName"] = host
        case .vpnProxy: parameters["ipAddress"] = address ?? host
        case .techRecon: parameters = [:] // Domain is a path parameter.
        }
        if [.reverseIP, .reverseMX, .reverseNS, .reverseDNS].contains(self) {
            parameters["includeAdditionalChecks"] = 0 // Five DRS credits; extra checks would cost seven.
        }
        return parameters
    }

    static func isAddress(_ host: String, ipv4Only: Bool = false) -> Bool {
        var v4 = in_addr()
        var v6 = in6_addr()
        return inet_pton(AF_INET, host, &v4) == 1 || (!ipv4Only && inet_pton(AF_INET6, host, &v6) == 1)
    }
}

final class WhoisXMLHostService: WhoisXMLService {
    let api: WhoisXMLHostAPI

    init(_ api: WhoisXMLHostAPI) {
        self.api = api
        super.init(name: api.name, description: api.description, id: api.serviceID)
    }

    override func endpoint(_ userData: [String: Any?]?) -> DataFeedEndpoint? {
        guard let input = input(userData) else { return nil }
        var parameters = api.parameters(host: input.host, url: input.url, address: input.address)
        for item in toolSettings(for: userData)?.queryItems ?? [] {
            parameters[item.name] = item.value.flatMap(Int.init)
        }
        var items = [URLQueryItem]()
        if !api.usesPOST {
            items = parameters
                .sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: String(describing: $0.value)) }
        }
        let path = api == .techRecon ? "/api/v1/domain/" + input.host : api.path
        let endpoint = WhoisXml.Endpoint(host: api.host, path: path, queryItems: items,
                                         serviceName: name, serviceId: id, token: WhoisXml.current.userKey, authenticationKey: "apiKey")
        if api.usesPOST {
            guard let body = try? JSONSerialization.data(withJSONObject: parameters, options: .sortedKeys) else { return nil }
            endpoint.jsonBody = body
        }
        return endpoint
    }

    override func responseData(_ data: Data) throws -> Data {
        guard api == .screenshot else { return data }
        let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base64 = value.hasPrefix("data:image/") ? String(value.split(separator: ",", maxSplits: 1).last ?? "") : value
        guard let image = Data(base64Encoded: base64), image.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
              UIImage(data: image) != nil else {
            throw DataFeedError.parse
        }
        return try JSONEncoder().encode(["imageBase64": base64])
    }

    override func balance(for key: String?) async throws -> Int {
        let endpoint = WhoisXml.Endpoint.balanceEndpoint(for: nil, with: key)
        let (data, response) = try await endpoint.response(using: WhoisXml.session)
        try Self.validate(data, response: response)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["data"] as? [[String: Any]] else { throw DataFeedError.parse }
        let names = api.balanceProducts.map { $0.lowercased() }
        guard let entry = entries.first(where: {
            guard let product = $0["product"] as? [String: Any], let name = product["name"] as? String else { return false }
            return names.contains(name.lowercased())
        }) else { return 0 }
        if entry["credits"] is NSNull { return Int.max }
        guard let credits = entry["credits"] as? Int else { throw DataFeedError.parse }
        return credits
    }

    private func input(_ userData: [String: Any?]?) -> (host: String, url: URL?, address: String?)? {
        let url = userData?["url"] as? URL
        guard let rawHost = (userData?["domain"] as? String) ?? url?.host,
              !rawHost.isEmpty else { return nil }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        guard !host.isEmpty, !host.contains(where: \.isWhitespace), !host.contains("/"), !host.contains("\\"),
              !host.contains("?"), !host.contains("#"), !host.contains("@"),
              !host.contains(":") || WhoisXMLHostAPI.isAddress(host) else { return nil }
        let address = userData?["ipAddress"] as? String
        if api.requiresAddress, !WhoisXMLHostAPI.isAddress(address ?? host, ipv4Only: api.requiresIPv4) { return nil }
        return (host, url, address)
    }
}

extension WhoisXml {
    static let additionalServices = WhoisXMLHostAPI.allCases.map(WhoisXMLHostService.init)
}
