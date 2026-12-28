import Foundation

/// Stable IDs are independent of the display names used by services and history.
enum HostTool: String, CaseIterable, Identifiable {
    case localDNS, freeWhois, whois, dns, reputation, contacts, geolocation, categorization, webRisk, familyDNS, urlParse
    case domainAvailability, reverseIP, reverseMX, reverseNS, reverseDNS, reverseWhois, subdomains, discovery
    case ipNetblocks, sslCertificates, threatIntelligence, screenshot, domainInfo, vpnProxy, techRecon, typosquatting
    case tregMailSecurity, tregDomainAuthority, tregBacklinks, tregSearchTraffic

    var id: String { rawValue }

    var serviceName: String {
        switch self {
        case .localDNS: "Simple IP Lookup"
        case .freeWhois: "Free WHOIS"
        case .whois: "WHOIS"
        case .dns: "DNS"
        case .reputation: "Reputation"
        case .contacts: "Contacts"
        case .geolocation: "Geolocation"
        case .categorization: "Website Categorization"
        case .webRisk: "Google Web Risk Lookup API"
        case .familyDNS: "NSFW Check"
        case .urlParse: "Parse URL"
        default: TregHostAPI(rawValue: rawValue)?.name ?? WhoisXMLHostAPI(rawValue: rawValue)!.name
        }
    }

    var serviceID: String? {
        switch self {
        case .whois: "1"
        case .dns: "26"
        case .reputation: "20"
        case .contacts: "29"
        case .categorization: "21"
        case .geolocation: "8"
        case .webRisk: "webRisk"
        default: TregHostAPI(rawValue: rawValue)?.serviceID ?? WhoisXMLHostAPI(rawValue: rawValue)?.serviceID
        }
    }

    var isPaid: Bool { serviceID != nil }

    func formattedCreditCost(settings: [String: String] = [:]) -> String {
        HostToolConfiguration(tool: self, values: settings).creditCost.formatted()
    }

    var options: [HostToolOption] {
        let enabled = HostToolOption(id: "enabled", title: "Include in Lookup", defaultValue: "1", kind: .toggle)
        let specific: [HostToolOption]
        switch self {
        case .whois:
            specific = [
                .init(id: "rdap", title: "Protocol", defaultValue: "0", choices: [
                    .init(id: "0", title: "Automatic"), .init(id: "1", title: "RDAP"), .init(id: "2", title: "WHOIS"),
                ]),
                .init(id: "freshness", title: "Record Freshness", defaultValue: "standard", choices: [
                    .init(id: "standard", title: "Standard (\(formattedCreditCost()) credits)"),
                    .init(id: "fresh", title: "Within 48 Hours (\(formattedCreditCost()) credits)"),
                    .init(id: "live", title: "Freshest Available (\(formattedCreditCost(settings: ["freshness": "live"])) credits)"),
                    .init(id: "cached", title: "Database Only (\(formattedCreditCost()) credits)"),
                    .init(id: "any", title: "Any Age (\(formattedCreditCost()) credits)"),
                ]),
                .init(id: "ignoreRawTexts", title: "Omit Raw Text", defaultValue: "0", kind: .toggle),
                .init(id: "exactMatch", title: "Exact IP Range Match", defaultValue: "0", kind: .toggle),
            ]
        case .dns:
            specific = [.init(id: "type", title: "Record Types", defaultValue: "_all", kind: .multiple, choices:
                [.init(id: "_all", title: "All Records")] + Self.dnsTypes.map { .init(id: $0, title: LocalizedStringResource(stringLiteral: $0)) })]
        case .reputation:
            specific = [.init(id: "mode", title: "Analysis", defaultValue: "fast", choices: [
                .init(id: "fast", title: "Fast (\(formattedCreditCost()) credits)"), .init(id: "full", title: "Full (\(formattedCreditCost(settings: ["mode": "full"])) credits)"),
            ])]
        case .contacts:
            specific = [.init(id: "hardRefresh", title: "Refresh Contacts", defaultValue: "0", kind: .toggle)]
        case .geolocation:
            specific = [.init(id: "reverseIp", title: "Include Associated Domains", defaultValue: "0", kind: .toggle)]
        case .categorization:
            specific = [.init(id: "minConfidence", title: "Minimum Confidence", defaultValue: "0.55", kind: .confidence)]
        case .webRisk:
            specific = [.init(id: "threatTypes", title: "Threat Types", defaultValue: "MALWARE,SOCIAL_ENGINEERING,UNWANTED_SOFTWARE", kind: .multiple, choices: [
                .init(id: "MALWARE", title: "Malware"), .init(id: "SOCIAL_ENGINEERING", title: "Social Engineering"),
                .init(id: "UNWANTED_SOFTWARE", title: "Unwanted Software"),
            ])]
        case .localDNS:
            specific = [.init(id: "addressFamily", title: "Address Family", defaultValue: "all", choices: [
                .init(id: "all", title: "IPv4 and IPv6"), .init(id: "ipv4", title: "IPv4"), .init(id: "ipv6", title: "IPv6"),
            ])]
        case .reverseIP, .reverseMX, .reverseNS, .reverseDNS:
            specific = [.init(id: "includeAdditionalChecks", title: "Additional Checks", defaultValue: "0", kind: .toggle)]
        case .sslCertificates:
            specific = [.init(id: "withChain", title: "Include Certificate Chain", defaultValue: "1", kind: .toggle)]
        default:
            specific = []
        }
        return [enabled] + specific
    }

    private static let dnsTypes = ["A", "AAAA", "NS", "SOA", "MX", "TXT", "CNAME", "PTR", "SRV", "CAA", "MD", "MF", "MB", "MG", "MR", "NULL", "WKS", "HINFO", "MINFO", "RP", "AFSDB", "X25", "ISDN", "RT", "NSAP", "NSAP_PTR", "SIG", "KEY", "PX", "GPOS", "LOC", "NXT", "EID", "NIMLOC", "ATMA", "NAPTR", "KX", "CERT", "A6", "DNAME", "APL", "DS", "SSHFP", "IPSECKEY", "RRSIG", "NSEC", "DNSKEY", "DHCID", "NSEC3", "NSEC3PARAM", "TLSA", "ANY", "DLV"]
}

struct HostToolChoice: Identifiable {
    let id: String
    let title: LocalizedStringResource
}

struct HostToolOption: Identifiable {
    enum Kind { case toggle, choice, multiple, confidence }
    let id: String
    let title: LocalizedStringResource
    let defaultValue: String
    var kind: Kind = .choice
    var choices: [HostToolChoice] = []

    func validated(_ value: String) -> String? {
        switch kind {
        case .toggle: return ["0", "1"].contains(value) ? value : nil
        case .choice: return choices.contains { $0.id == value } ? value : nil
        case .multiple:
            let values = Set(value.split(separator: ",").map(String.init))
            guard !values.isEmpty, values.isSubset(of: Set(choices.map(\.id))) else { return nil }
            if values.contains("_all") { return "_all" }
            return values.sorted().joined(separator: ",")
        case .confidence:
            guard let number = Double(value), number.isFinite, (0 ... 1).contains(number) else { return nil }
            return String(number)
        }
    }
}

/// Sparse values let a query override one option while continuing to inherit the rest.
struct HostToolPreferences: RawRepresentable, Equatable {
    static let defaultsKey = "host.tools.defaults.v1"
    private var tools: [String: [String: String]] = [:]

    init() {}

    /// Explicit values keep a replay independent of custom saved defaults, including exclusions.
    static let demoReplay: Self = {
        var preferences = Self()
        for tool in HostTool.allCases {
            for option in tool.options {
                preferences.set(option.defaultValue, for: tool, option: option)
            }
        }
        return preferences
    }()

    init(rawValue: String) {
        tools = (try? JSONDecoder().decode([String: [String: String]].self, from: Data(rawValue.utf8))) ?? [:]
    }

    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? String(decoding: encoder.encode(tools), as: UTF8.self)) ?? "{}"
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: defaultsKey) ?? "{}")
    }

    func configuration(for tool: HostTool, inheriting defaults: Self = .init()) -> HostToolConfiguration {
        var values = [String: String]()
        for option in tool.options {
            values[option.id] = option.validated(tools[tool.rawValue]?[option.id] ?? "")
                ?? option.validated(defaults.tools[tool.rawValue]?[option.id] ?? "")
                ?? option.defaultValue
        }
        return HostToolConfiguration(tool: tool, values: values)
    }

    mutating func set(_ value: String, for tool: HostTool, option: HostToolOption) {
        guard let validated = option.validated(value) else { return }
        tools[tool.rawValue, default: [:]][option.id] = validated
    }

    func hasOverrides(for tool: HostTool) -> Bool { !(tools[tool.rawValue] ?? [:]).isEmpty }
    mutating func reset(_ tool: HostTool) { tools[tool.rawValue] = nil }

    /// Presets change inclusion without discarding a tool's request options.
    mutating func includeAllTools() {
        for tool in HostTool.allCases {
            tools[tool.rawValue]?.removeValue(forKey: "enabled")
            if tools[tool.rawValue]?.isEmpty == true { tools[tool.rawValue] = nil }
        }
    }

    /// Free cached examples require standard request options, but keep tool inclusion.
    mutating func useDefaultRequestSettings(inheriting defaults: Self) {
        for tool in HostTool.allCases {
            let inherited = defaults.configuration(for: tool)
            for option in tool.options where option.id != "enabled" {
                tools[tool.rawValue]?.removeValue(forKey: option.id)
                if inherited.values[option.id] != option.defaultValue {
                    set(option.defaultValue, for: tool, option: option)
                }
            }
            if tools[tool.rawValue]?.isEmpty == true { tools[tool.rawValue] = nil }
        }
    }
}

/// A validated, immutable snapshot shared by the request, cost calculation, and cache policy.
struct HostToolConfiguration: Equatable {
    let tool: HostTool
    let values: [String: String]
    /// Applies only to this request. Never part of saved options or provider parameters.
    let maximumCharge: Int?

    init(tool: HostTool, values: [String: String], maximumCharge: Int? = nil) {
        self.tool = tool
        self.values = values
        self.maximumCharge = maximumCharge
    }

    var isEnabled: Bool { values["enabled"] != "0" }

    /// Shared cache entries cover the built-in request options, not user-saved defaults.
    var usesDefaultRequestSettings: Bool {
        tool.options.filter { $0.id != "enabled" }.allSatisfy { option in
            option.validated(values[option.id] ?? option.defaultValue) == option.validated(option.defaultValue)
        }
    }

    var creditCost: Int {
        guard let id = tool.serviceID else { return 0 }
        return CreditCatalog.charge(for: id, configuration: self) ?? 0
    }

    /// Provider quota units remain separate from the shared NetUtils credit charge.
    var providerCreditCost: Int {
        if tool == .whois, values["freshness"] == "live" { return 5 }
        if tool == .reputation, values["mode"] == "full" { return 3 }
        if [HostTool.reverseIP, .reverseMX, .reverseNS, .reverseDNS].contains(tool), values["includeAdditionalChecks"] == "1" { return 7 }
        return WhoisXMLHostAPI(rawValue: tool.rawValue)?.creditsPerLookup ?? 1
    }

    var extraProviderCredits: Int {
        providerCreditCost - (WhoisXMLHostAPI(rawValue: tool.rawValue)?.creditsPerLookup ?? 1)
    }

    var bypassesCache: Bool {
        (tool == .whois && values["freshness"] == "live") || (tool == .contacts && values["hardRefresh"] == "1")
    }

    func hasSufficientBalance(_ balance: Int, keeping reserve: Int) -> Bool {
        balance >= providerCreditCost && balance - providerCreditCost >= max(0, reserve)
    }

    var queryItems: [URLQueryItem] {
        var parameters: [String: String]
        switch tool {
        case .whois:
            parameters = ["rdap": values["rdap"]!, "ignoreRawTexts": values["ignoreRawTexts"]!, "exactMatch": values["exactMatch"]!]
            switch values["freshness"] {
            case "fresh": parameters["maxCacheAgeHours"] = "48"
            case "live": parameters["_hardRefresh"] = "1"
            case "cached": parameters["_dbOnly"] = "1"
            case "any": parameters["maxCacheAgeHours"] = "-1"
            default: parameters["maxCacheAgeHours"] = "168"
            }
        case .dns: parameters = ["type": values["type"]!]
        case .reputation: parameters = ["mode": values["mode"]!]
        case .contacts: parameters = ["hardRefresh": values["hardRefresh"]!]
        case .geolocation: parameters = ["reverseIp": values["reverseIp"]!]
        case .categorization: parameters = ["minConfidence": values["minConfidence"]!]
        case .reverseIP, .reverseMX, .reverseNS, .reverseDNS: parameters = ["includeAdditionalChecks": values["includeAdditionalChecks"]!]
        case .sslCertificates: parameters = ["withChain": values["withChain"]!]
        default: parameters = [:]
        }
        return parameters.keys.sorted().map { URLQueryItem(name: $0, value: parameters[$0]) }
    }
}

extension Service {
    var hostTool: HostTool? { HostTool.allCases.first { $0.serviceName == name } }

    func configuredQueryItems(_ items: [URLQueryItem], for userData: [String: Any?]?) -> [URLQueryItem] {
        let overrides = toolSettings(for: userData)?.queryItems ?? []
        let names = Set(overrides.map(\.name))
        return items.filter { !names.contains($0.name) } + overrides
    }

    func toolSettings(for userData: [String: Any?]?) -> HostToolConfiguration? {
        guard let tool = hostTool else { return nil }
        if let settings = userData?["toolSettings"] as? HostToolConfiguration, settings.tool == tool { return settings }
        return HostToolPreferences.load().configuration(for: tool)
    }
}
