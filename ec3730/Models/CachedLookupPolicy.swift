import Foundation

/// App-owned free lookup policy; the gateway only implements generic request caching.
enum CachedLookupPolicy {
    static let lifetime: TimeInterval = 7 * 24 * 60 * 60
    static let targets: Set<String> = [
        "https://zac.gorak.us/", "https://zac.gorak.us/ios",
        "https://google.com/", "https://apple.com/", "https://amazon.com/",
    ]

    static func inputURL(_ text: String, defaultText: String = "google.com") -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = defaultText }
        guard let components = URLComponents(string: value) else { return nil }
        if components.scheme == nil, !value.contains("://") { value = "https://" + value }
        guard let url = URL(string: value)?.standardized, url.host != nil else { return nil }
        return url
    }

    static func target(for url: URL?, configuration: HostToolConfiguration? = nil) -> URL? {
        guard configuration?.usesDefaultRequestSettings != false,
              let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, parts.port == nil || parts.port == 443 else { return nil }
        parts.scheme = "https"
        parts.host = parts.host?.lowercased()
        parts.port = nil
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        guard let canonical = parts.url, targets.contains(canonical.absoluteString) else { return nil }
        return canonical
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
