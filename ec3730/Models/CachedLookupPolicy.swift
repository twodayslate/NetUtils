import Foundation

/// App-owned free lookup policy; the gateway only implements generic request caching.
enum CachedLookupPolicy {
    static let lifetime: TimeInterval = 90 * 24 * 60 * 60
    static let exampleInput = "example.com"
    static let targets: Set<String> = ["https://example.com/"]

    /// Derive the examples from the cache allowlist so every offered URL is free.
    static let exampleInputs: [String] = targets.sorted().compactMap { value in
        guard let url = URL(string: value), let host = url.host else { return nil }
        return host + (url.path == "/" ? "" : url.path)
    }

    static func inputURL(_ text: String, defaultText: String = CachedLookupPolicy.exampleInput) -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = defaultText }
        guard let components = URLComponents(string: value) else { return nil }
        if components.scheme == nil, !value.contains("://") { value = "https://" + value }
        guard let target = URL(string: value),
              supportedHost(for: target) != nil else { return nil }
        return target.standardized
    }

    /// Check the scheme, decoded host and port before a domain-only tool can spend credits.
    static func supportedHost(for address: URL?) -> String? {
        guard let address, let parts = URLComponents(url: address, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = address.host, !host.isEmpty, hasValidPort(parts) else { return nil }
        if parts.encodedHost?.first == "[" {
            // Darwin's inet_pton ignores the scope after %. Check the decoded interface name
            // or numeric index here, then pass only the address to the IP parser.
            let literal = #/\[(?<address>[0-9A-Fa-f:.]+)(?:%[A-Za-z0-9._~-]+)?\]/#
            guard let match = parts.host?.wholeMatch(of: literal), match.address.contains(":"),
                  WhoisXMLHostAPI.isAddress(String(match.address)) else { return nil }
        } else {
            // A missing colon in https//example.com becomes https://https//example.com.
            // Check the stored form too, before a schedule can bill for the host "https".
            if ["http", "https"].contains(host.lowercased()) {
                let normalized = address.standardized.path(percentEncoded: true)
                if parts.percentEncodedPath.hasPrefix("//") || normalized.hasPrefix("//") { return nil }
            }
            // URL.host decodes escapes such as %20 and %2F. Allow DNS service labels and a final root dot.
            let name = host.hasSuffix(".") ? host.dropLast() : host[...]
            guard !name.isEmpty, name.utf8.count <= 253,
                  name.unicodeScalars.allSatisfy(hostCharacters.contains) else { return nil }
            let labels = name.split(separator: ".", omittingEmptySubsequences: false)
            guard labels.allSatisfy({
                !$0.isEmpty && $0.utf8.count <= 63 && $0.first != "-" && $0.last != "-"
            }) else { return nil }
            // Dotted numeric input must be four unambiguous decimal octets.
            if labels.count > 1, labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) {
                guard labels.count == 4, labels.allSatisfy({
                    UInt8($0) != nil && ($0.count == 1 || $0.first != "0")
                }) else { return nil }
            }
        }
        return host
    }

    private static let hostCharacters = CharacterSet.alphanumerics.union(.nonBaseCharacters)
        .union(CharacterSet(charactersIn: "-_."))

    private static func hasValidPort(_ parts: URLComponents) -> Bool {
        // Foundation also returns nil for an empty port or one that overflows Int.
        guard let string = parts.string, let host = parts.rangeOfHost else { return false }
        guard string[host.upperBound...].first == ":" else { return true }
        guard let port = parts.port else { return false }
        return (1 ... 65535).contains(port)
    }

    static func target(for url: URL?, configuration: HostToolConfiguration? = nil) -> URL? {
        guard configuration?.usesDefaultRequestSettings != false,
              let canonical = canonicalURL(url), targets.contains(canonical.absoluteString) else { return nil }
        return canonical
    }

    /// Migration only. These URLs no longer qualify for a free hosted lookup.
    static func wasRemovedFromFreeCache(_ url: URL) -> Bool {
        guard let canonical = canonicalURL(url) else { return false }
        return ["https://zac.gorak.us/", "https://zac.gorak.us/ios", "https://google.com/",
                "https://apple.com/", "https://amazon.com/"].contains(canonical.absoluteString)
    }

    private static func canonicalURL(_ url: URL?) -> URL? {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, hasValidPort(parts),
              parts.port == nil || parts.port == 443 else { return nil }
        parts.scheme = "https"
        parts.host = parts.host?.lowercased()
        parts.port = nil
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        return parts.url
    }

    /// IP tools use the same cached DNS snapshot on every device. Resolving with
    /// device DNS would vary their provider requests and create extra cache entries.
    static func address(for target: URL, ipv4Only: Bool) async throws -> String {
        let result: DnsCoordinate = try await WhoisXml.dnsService.query([
            "domain": target.host, "url": target,
            "toolSettings": HostToolPreferences().configuration(for: .dns),
        ])
        let addresses = Set((result.dnsData.dnsRecords ?? []).compactMap(\.address))
        let ipv4 = addresses.filter { WhoisXMLHostAPI.isAddress($0, ipv4Only: true) }.sorted()
        if let address = ipv4.first { return address }
        if !ipv4Only, let address = addresses.filter({ WhoisXMLHostAPI.isAddress($0) }).sorted().first { return address }
        throw unavailable
    }

    static var unavailable: DataFeedError {
        .custom(description: String(localized: "The free cached lookup is unavailable."), reason: nil,
                suggestion: String(localized: "Please try again later. No credits were used."), help: nil)
    }
}
