import Foundation

/// NetUtils credits are independent of the units sold by each API provider.
enum CreditCatalog {
    struct Pack: Equatable, Identifiable {
        let id: String
        let credits: Int
    }

    static let packs: [Pack] = [
        Pack(id: "credits.tier1", credits: 500),
        Pack(id: "credits.tier2", credits: 10000),
        Pack(id: "credits.tier3", credits: 60000),
        Pack(id: "credits.tier4", credits: 130_000),
    ]

    /// DRS costs $30 per 1,000 provider credits; each NetUtils credit budgets $0.0005.
    private static let creditsPerDRSCredit = 60

    /// Stable gateway service IDs also identify the charge shown in the app.
    /// Paid charges round up to multiples of 10, with a minimum of 10 credits.
    static let serviceCharges: [String: Int] = [
        "1": 60, // WHOIS
        "26": 20, // DNS
        "20": 780, // Reputation, fast mode: $39 / 100 queries
        "29": 80, // Contacts: $79 / 2,000 queries
        "21": 50, // Website Categorization: $25 / 1,000 queries
        "8": 10, // Geolocation
        "webRisk": 10,
        "treg-crawl4ai.domains.mail.security": 10, // $0.00045 per call
        "treg-moz.web.url.metrics": 20, // $0.006667 for one target, no distributions/history
        "treg-dataforseo.web.backlinks.summary": 50, // $0.024 + $0.000036 for one summary
        "treg-spyfu.google.domain.overview": 10, // $0.0005 for one month
        "whoisxml-domain-availability": 60,
        "whoisxml-reverse-ip": 5 * creditsPerDRSCredit,
        "whoisxml-reverse-mx": 5 * creditsPerDRSCredit,
        "whoisxml-reverse-ns": 5 * creditsPerDRSCredit,
        "whoisxml-reverse-dns": 5 * creditsPerDRSCredit,
        "whoisxml-reverse-whois": creditsPerDRSCredit,
        "whoisxml-subdomains": 10 * creditsPerDRSCredit,
        "whoisxml-domains-subdomains-discovery": 11 * creditsPerDRSCredit,
        "whoisxml-ip-netblocks": 20,
        "whoisxml-ssl-certificates": 40,
        "whoisxml-threat-intelligence": 60,
        "whoisxml-website-screenshot": creditsPerDRSCredit,
        "whoisxml-domain-info": 5 * creditsPerDRSCredit,
        "whoisxml-vpn-proxy-detection": 10,
        "whoisxml-techrecon": 20,
        "whoisxml-bulk-registration-risk": creditsPerDRSCredit,
    ]

    /// The same validated settings price both the estimate and the wallet reservation.
    static func charge(for serviceID: String, configuration: HostToolConfiguration? = nil) -> Int? {
        guard let base = serviceCharges[serviceID] else { return nil }
        guard let configuration, configuration.tool.serviceID == serviceID else { return base }
        let values = configuration.values
        let charge: Int
        switch configuration.tool {
        case .whois where values["freshness"] == "live": charge = base * 5
        case .reputation where values["mode"] == "full": charge = base * 3
        case .reverseIP, .reverseMX, .reverseNS, .reverseDNS:
            charge = values["includeAdditionalChecks"] == "1" ? 7 * creditsPerDRSCredit : base
        default: charge = base
        }
        return max(10, ((charge + 9) / 10) * 10)
    }

    static func pack(for productID: String) -> Pack? {
        packs.first { $0.id == productID }
    }

    static func packCovering(cost: Int, balance: Int) -> Pack? {
        guard cost > 0, balance < cost else { return nil }
        return packs.first { balance >= cost - $0.credits }
    }

    enum Schedule { case weekly, monthly, annual }

    struct Subscription {
        let id: String
        let creditsPerGrant: Int
        let schedule: Schedule
    }

    static let subscriptions: [Subscription] = [
        Subscription(id: "credits.weekly", creditsPerGrant: 800, schedule: .weekly),
        Subscription(id: "credits.monthly", creditsPerGrant: 11000, schedule: .monthly),
        Subscription(id: "credits.yearly", creditsPerGrant: 12000, schedule: .annual),
    ]

    /// Retain existing prices and paid periods. These products are restored and reconciled,
    /// but the purchase screens only offer the shared credit subscriptions above.
    static let legacySubscriptions: [Subscription] = [
        Subscription(id: "whois.monthly.auto", creditsPerGrant: 1100, schedule: .monthly),
        Subscription(id: "whois.yearly.auto", creditsPerGrant: 1100, schedule: .annual),
        Subscription(id: "monapi.monthly.auto", creditsPerGrant: 1700, schedule: .monthly),
        Subscription(id: "monapi.yearly.auto", creditsPerGrant: 1700, schedule: .annual),
    ]

    static let lifetimeGrants = [
        "whois.onetime": 300_000,
        "monapi.onetime": 375_000,
        "googlewebrisk.onetime": 10000,
    ]

    /// Explicit cutover: earlier completed subscription periods receive no backfill.
    /// A period spanning this date receives its current installment before access changes.
    static let migrationCutover: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 23))!
    }()

    static var activeProductIDs: [String] { packs.map(\.id) + subscriptions.map(\.id) }

    static func subscription(for productID: String) -> Subscription? {
        (subscriptions + legacySubscriptions).first { $0.id == productID }
    }
}

enum CreditError: LocalizedError, Equatable {
    case insufficientBalance(required: Int, available: Int)
    case unavailable
    case accountChanged
    case priceChanged
    case invalidOperation
    case operationClosed
    case unknownService

    var errorDescription: String? {
        switch self {
        case let .insufficientBalance(required, available):
            return String(localized: "This lookup needs \(required.formatted()) credits. Your available balance is \(max(0, available).formatted()) credits.")
        case .unavailable:
            return String(localized: "Your credit balance is unavailable. Try again when your account has finished syncing.")
        case .accountChanged:
            return String(localized: "Your account changed. Refresh your credit balance before continuing.")
        case .priceChanged:
            return String(localized: "No credits were used. Review the new price and try again.")
        case .invalidOperation, .operationClosed:
            return String(localized: "This credit operation could not be completed. Refresh your balance and try the lookup again.")
        case .unknownService:
            return String(localized: "Credit pricing is unavailable for this tool. Please update NetUtils.")
        }
    }
}
