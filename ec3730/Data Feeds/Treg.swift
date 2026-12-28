import Foundation

/// Fixed, single-domain calls keep the displayed credit price independent of result size.
enum TregHostAPI: String, CaseIterable {
    case tregMailSecurity, tregDomainAuthority, tregBacklinks, tregSearchTraffic

    var endpointID: String {
        switch self {
        case .tregMailSecurity: "crawl4ai.domains.mail.security"
        case .tregDomainAuthority: "moz.web.url.metrics"
        case .tregBacklinks: "dataforseo.web.backlinks.summary"
        case .tregSearchTraffic: "spyfu.google.domain.overview"
        }
    }

    var serviceID: String { "treg-" + endpointID }

    /// These names are also persisted history identifiers, as with the other Host services.
    var name: String {
        switch self {
        case .tregMailSecurity: "Mail Security"
        case .tregDomainAuthority: "Domain Authority"
        case .tregBacklinks: "Backlink Summary"
        case .tregSearchTraffic: "Search Traffic"
        }
    }

    var provider: String {
        switch self {
        case .tregMailSecurity: "Crawl4AI"
        case .tregDomainAuthority: "Moz"
        case .tregBacklinks: "DataForSEO"
        case .tregSearchTraffic: "SpyFu"
        }
    }

    var description: String {
        switch self {
        case .tregMailSecurity:
            String(localized: "Check a domain’s mail servers, SPF, DMARC, and common DKIM selectors. Unlisted DKIM selectors may still exist. No email is sent.")
        case .tregDomainAuthority:
            String(localized: "Retrieve Moz Domain Authority, Page Authority, Spam Score, and link counts for the entered hostname’s home page.")
        case .tregBacklinks:
            String(localized: "Retrieve backlink counts, referring domains, rank, and spam scores for the entered hostname. Fetches one summary without additional pages.")
        case .tregSearchTraffic:
            String(localized: "Retrieve SpyFu’s latest month of estimated Google traffic, keywords, and advertising activity in the United States.")
        }
    }

    func body(host: String) -> Any? {
        switch self {
        case .tregMailSecurity: ["domain": host]
        case .tregDomainAuthority: ["targets": [host], "distributions": false] as [String: Any]
        case .tregBacklinks: [["target": host, "internal_list_limit": 10] as [String: Any]]
        case .tregSearchTraffic: nil
        }
    }

    /// Validate provider-level errors before the wallet commits, even for HTTP 200.
    func records(in data: Data) throws -> [Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DataFeedError.parse
        }
        for key in ["error", "errors", "ErrorMessage"] {
            if let error = object[key], !(error is NSNull), (error as? Bool) != false,
               (error as? [Any])?.isEmpty != true, (error as? String)?.isEmpty != true {
                throw failure
            }
        }
        guard (object["success"] as? Bool) != false else { throw failure }
        let records: [Any]?
        switch self {
        case .tregMailSecurity: records = object["rows"] as? [Any]
        case .tregDomainAuthority, .tregSearchTraffic: records = object["results"] as? [Any]
        case .tregBacklinks:
            guard object["status_code"] as? Int == 20000,
                  let tasks = object["tasks"] as? [[String: Any]], tasks.count == 1,
                  let task = tasks.first, task["status_code"] as? Int == 20000 else { throw failure }
            records = task["result"] is NSNull ? [] : task["result"] as? [Any]
        }
        guard let records, records.allSatisfy({ $0 is [String: Any] }) else { throw DataFeedError.parse }
        return records
    }

    private var failure: DataFeedError {
        .custom(description: String(localized: "The provider could not complete this lookup."),
                reason: nil, suggestion: String(localized: "Try again later. No credits were used."), help: nil)
    }

    var demoJSON: String {
        switch self {
        case .tregMailSecurity:
            #"{"rows":[{"domain":"example.com","accepts_mail":false,"spf_status":"valid","spf_records":["v=spf1 -all"],"dmarc_policy":"reject","dkim":[],"problems":[]}] }"#
        case .tregDomainAuthority:
            #"{"results":[{"root_domain":"example.com","domain_authority":93,"page_authority":86,"spam_score":47}]}"#
        case .tregBacklinks:
            #"{"status_code":20000,"tasks":[{"status_code":20000,"result":[{"target":"example.com","backlinks":1000,"referring_domains":100,"rank":700}]}]}"#
        case .tregSearchTraffic:
            #"{"results":[{"searchMonth":11,"searchYear":2026,"monthlyOrganicClicks":1500,"totalOrganicResults":900}]}"#
        }
    }
}

final class Treg: DataFeedSingleton, DataFeedPurchaseProtocol {
    let name = "Treg"
    let webpage = URL(string: "https://treg.to")!
    let purchaseGroup = PurchaseGroup.credits
    var userKey: String? { didSet { storedAPIKey = userKey } }

    static let current: Treg = {
        let feed = Treg()
        feed.userKey = feed.storedAPIKey
        return feed
    }()

    static var session = URLSession.shared
    let services: [Service] = TregHostAPI.allCases.map { TregHostService(api: $0) }
}

final class TregEndpoint: GatewayDataFeedEndpoint {
    let body: Data?

    init(api: TregHostAPI, host: String, token: String?) throws {
        body = try api.body(host: host).map { try JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) }
        let query = api == .tregSearchTraffic ? [
            URLQueryItem(name: "domain", value: host), URLQueryItem(name: "countryCode", value: "US"),
            URLQueryItem(name: "pastNMonths", value: "1"),
        ] : []
        super.init(host: "treg.to", path: "/call/" + api.endpointID, queryItems: query,
                   serviceName: api.name, serviceId: api.serviceID, token: token,
                   authenticationKey: "X-Treg-Token", authenticationType: .header)
    }

    override var cacheKey: String { super.cacheKey + "|body=" + (body?.base64EncodedString() ?? "") }

    override var request: URLRequest? {
        guard var request = super.request else { return nil }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }
}

final class TregHostService: Service {
    let api: TregHostAPI
    var name: String { api.name }
    var description: String { api.description }
    private let cache = TimedCache(expiresIn: 600)

    init(api: TregHostAPI) { self.api = api }

    func endpoint(_ userData: [String: Any?]?) -> DataFeedEndpoint? {
        guard let url = userData?["url"] as? URL,
              let rawHost = CachedLookupPolicy.supportedHost(for: url) else { return nil }
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard host.contains("."), !host.contains(":"), !WhoisXMLHostAPI.isAddress(host) else { return nil }
        return try? TregEndpoint(api: api, host: host, token: Treg.current.userKey)
    }

    func query<T: Codable>(_ userData: [String: Any?]?) async throws -> T {
        try Task.checkCancellation()
        let configuration = toolSettings(for: userData)
        guard let endpoint = endpoint(userData) as? TregEndpoint else { throw DataFeedError.invalidUrl }
        let target = CachedLookupPolicy.target(for: userData?["url"] as? URL, configuration: configuration)
        endpoint.serverCacheTarget = target
        let data = try await PaidLookupCoordinator.shared.perform(
            key: endpoint.cacheKey, serviceID: api.serviceID, personalKey: endpoint.token != nil,
            group: .credits, serverCached: target != nil, cache: target == nil ? cache : nil,
            configuration: configuration
        ) {
            let (data, response) = try await endpoint.response(using: Treg.session)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            _ = try self.api.records(in: data)
            _ = try JSONDecoder().decode(T.self, from: data)
            return data
        }
        let result = try JSONDecoder().decode(T.self, from: data)
        recordUsage()
        return result
    }
}
