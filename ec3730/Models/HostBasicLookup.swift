import Foundation
import Observation

/// Remember the interval, never the host. A manual visit or a swipe dismissal
/// gets the same three subsequent lookups as tapping Not now.
struct HostCheckPrompts {
    private static let remainingKey = "host.moreChecks.lookupsRemaining"
    let defaults: UserDefaults

    static var presentationDelay: Duration {
        #if DEBUG
            // Give UI tests time to interact with the results before the offer is due.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("UI-Testing"), arguments.contains("Host-Delayed-Checks") {
                return .seconds(8)
            }
        #endif
        return .seconds(1)
    }

    func recordEligibleLookup() -> Bool {
        let remaining = defaults.integer(forKey: Self.remainingKey)
        guard remaining > 1 else { return true }
        defaults.set(remaining - 1, forKey: Self.remainingKey)
        return false
    }

    func didPresent() {
        defaults.set(3, forKey: Self.remainingKey)
    }
}

/// A one-off selection is independent of the user's saved and next-query tools.
struct HostExtraCheck: Identifiable {
    let topic: HostOnboardingStep
    let model: HostSectionModel
    let configuration: HostToolConfiguration
    var id: HostOnboardingStep {
        topic
    }

    init(topic: HostOnboardingStep, model: HostSectionModel, tool: HostTool,
         preferences: HostToolPreferences) {
        self.topic = topic
        self.model = model
        var options = preferences
        options.includeAllTools()
        // A saved DNS filter such as A-only cannot answer the email question.
        if tool == .dns, let type = tool.options.first(where: { $0.id == "type" }) {
            options.set("MX,TXT", for: tool, option: type)
        }
        configuration = options.configuration(for: tool)
    }
}

/// Only a completed, visible, non-example basic result can own extra results.
/// Holding the exact URL and settings here keeps checkout separate from the editor.
@MainActor @Observable
final class HostBasicLookup: Identifiable {
    let address: URL
    let host: String
    let checks: [HostExtraCheck]
    private let basicTools: [HostSectionModel]
    private(set) var results: [HostSectionModel] = []
    private(set) var isRunning = false

    /// Public DNS, certificate and network records do not describe a local target.
    static func isLocalTarget(_ address: URL?) -> Bool {
        guard let host = CachedLookupPolicy.supportedHost(for: address) else { return false }
        let name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        if let ip = ScanIPAddress(literal: name) {
            guard ip.isUnicast, !ip.isLoopback else { return true }
            let bytes = ip.bytes
            if bytes.count == 4 || bytes.starts(with: Array(repeating: 0, count: 10) + [255, 255]) {
                let octets = bytes.suffix(4)
                let first = octets[octets.startIndex]
                let second = octets[octets.startIndex + 1]
                return first == 0 || first == 10 || first == 127 || first >= 224
                    || (first == 172 && (16 ... 31).contains(second))
                    || (first == 192 && second == 168) || (first == 169 && second == 254)
            }
            return bytes[0] & 0xFE == 0xFC || (bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80)
        }
        return !name.contains(".") || name.hasSuffix(".localhost") || name.hasSuffix(".local")
            || name == "home.arpa" || name.hasSuffix(".home.arpa")
    }

    init?(url address: URL, tools: [HostSectionModel], visible: [HostViewSection],
          preferences: HostToolPreferences) {
        guard let host = CachedLookupPolicy.supportedHost(for: address),
              !Self.isLocalTarget(address), CachedLookupPolicy.target(for: address) == nil,
              !tools.contains(where: { tool in
                  tool.service.creditServiceID != nil && tool.querySettings?.isEnabled != false
              }) else { return nil }
        self.address = address
        self.host = host
        basicTools = tools.filter { $0.service.creditServiceID == nil && $0.service.hostTool != .urlParse }
        guard !basicTools.isEmpty else { return nil }
        let network = HostExtraCheck(topic: .infrastructure,
                                     model: WhoisXMLLookupSectionModel(api: .ipNetblocks),
                                     tool: .ipNetblocks, preferences: preferences)
        if WhoisXMLHostAPI.isAddress(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) {
            checks = [network]
        } else {
            checks = [
                HostExtraCheck(topic: .certificates, model: WhoisXMLLookupSectionModel(api: .sslCertificates),
                               tool: .sslCertificates, preferences: preferences),
                HostExtraCheck(topic: .email, model: WhoisXmlDnsSectionModel(),
                               tool: .dns, preferences: preferences),
                network,
            ]
        }
        guard hasVisibleResult(in: visible) else { return nil }
    }

    /// Filters and enabled tools can change while the automatic offer waits for StoreKit.
    func hasVisibleResult(in sections: [HostViewSection]) -> Bool {
        basicTools.contains { tool in
            tool.latestQueriedUrl == address && tool.latestData != nil && !tool.content.isEmpty
                && sections.contains { $0.sectionModel === tool }
        }
    }

    var remaining: [HostExtraCheck] {
        checks.filter { check in !results.contains(check.model) }
    }

    func recommendation(for goal: HostOnboardingGoal?) -> HostExtraCheck? {
        if remaining.count == 1 { return remaining.first }
        guard let goal, goal != .learn else { return nil }
        return remaining.first { $0.topic == goal.investigations.first }
    }

    func cost(_ check: HostExtraCheck) -> Int {
        check.model.creditCost(for: address, configuration: check.configuration)
    }

    /// The normal service and wallet still perform reservation, settlement and caching.
    /// A purchase never calls this method. Only a separate, explicitly priced tap does.
    func run(_ check: HostExtraCheck, quotedCost: Int) async throws {
        guard !isRunning, let check = remaining.first(where: { $0.model === check.model }) else {
            throw CreditError.invalidOperation
        }
        isRunning = true
        defer { isRunning = false }
        let store = StoreKitModel.shared
        if quotedCost > 0 { await store.wallet.refresh() }
        try Task.checkCancellation()
        guard cost(check) == quotedCost else { throw CreditError.priceChanged }
        if quotedCost > 0 {
            guard let balance = store.creditBalance else { throw CreditError.unavailable }
            guard balance >= quotedCost else {
                throw CreditError.insufficientBalance(required: quotedCost, available: balance)
            }
        }
        check.model.querySettings = HostToolConfiguration(
            tool: check.configuration.tool, values: check.configuration.values, maximumCharge: quotedCost
        )
        try await check.model.query(url: address)
        results.insert(check.model, at: 0)
    }
}
