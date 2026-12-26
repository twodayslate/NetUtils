import Combine
import Foundation
import SwiftUI

class HostSectionModel: ObservableObject, Equatable, Identifiable, Hashable {
    @MainActor
    @Published var content = [CopyCellType]() {
        didSet { collapsedGroups.removeAll() }
    }

    /// Row paths are meaningful only within this result's current content.
    @MainActor var collapsedGroups = Set<HostResultRowID>()

    @MainActor @Published private(set) var lookupFailure: Error?

    @MainActor
    var failureMessage: String? {
        guard let lookupFailure else { return nil }
        if let network = lookupFailure as? URLError {
            switch network.code {
            case .timedOut: return String(localized: "The request timed out. Try again.")
            case .notConnectedToInternet, .networkConnectionLost:
                return String(localized: "Check your internet connection and try again.")
            case .cannotFindHost, .dnsLookupFailed: return String(localized: "The host couldn’t be found.")
            case .cannotConnectToHost: return String(localized: "The server couldn’t be reached.")
            default: break
            }
        }
        if lookupFailure is DecodingError { return String(localized: "The response couldn’t be read.") }
        return (lookupFailure as? LocalizedError)?.errorDescription
            ?? (lookupFailure as NSError).userInfo[NSLocalizedDescriptionKey] as? String
            ?? String(localized: "Try the lookup again later.")
    }

    @MainActor
    var isExampleResult: Bool {
        latestData != nil && CachedLookupPolicy.target(for: latestQueriedUrl, configuration: querySettings) != nil
    }

    /// Failed attempts can be shown alongside the example, but cannot advance the guide.
    @MainActor
    var isExampleAttempt: Bool {
        (latestData != nil || lookupFailure != nil) && CachedLookupPolicy.target(for: latestQueriedUrl, configuration: querySettings) != nil
    }

    @MainActor
    func recordFailure(_ error: Error, for url: URL?) {
        reset()
        latestQueriedUrl = url
        latestQueryDate = .now
        lookupFailure = error
    }

    @MainActor
    func copyResult(from source: HostSectionModel) {
        content = source.content
        collapsedGroups = source.collapsedGroups
        dataToCopy = source.dataToCopy
        latestData = source.latestData
        latestQueriedUrl = source.latestQueriedUrl
        latestQueryDate = source.latestQueryDate
        querySettings = source.querySettings
        lookupFailure = source.lookupFailure
    }

    @MainActor
    @Published var isVisible = false

    var section: HostViewSection?

    let dataFeed: DataFeed
    let service: Service

    var title: String { service.name }
    var sourceName: String { dataFeed.name }

    /// Paid feeds and repeated free tools show their source beside the title.
    @MainActor
    var sourceLabel: String? {
        dataFeed is DataFeedPurchaseProtocol || Self.duplicatedFreeTitles.contains(title) ? sourceName : nil
    }

    @MainActor
    private static let duplicatedFreeTitles = Set(
        Dictionary(grouping: availableModels().filter { !($0.dataFeed is DataFeedPurchaseProtocol) },
                   by: \.title).filter { $0.value.count > 1 }.keys
    )

    @MainActor var querySettings: HostToolConfiguration?

    /// Capture settings in the request so later defaults edits cannot change an in-flight query.
    @MainActor
    func queryParameters(_ parameters: [String: Any?]) -> [String: Any?] {
        var parameters = parameters
        parameters["toolSettings"] = querySettings ?? service.toolSettings(for: nil)
        return parameters
    }

    @MainActor @Published
    var dataToCopy: String?
    @MainActor @Published
    var latestData: Data?
    /// The last URL queried
    @MainActor @Published
    var latestQueriedUrl: URL?
    /// The last time data was queried
    @MainActor @Published
    var latestQueryDate: Date?

    @MainActor
    var canQuery: Bool {
        guard let feed = dataFeed as? DataFeedPurchaseProtocol else { return true }
        if feed.userKey != nil { return true }
        guard let id = service.creditServiceID else { return false }
        return StoreKitModel.shared.canUseHostedService(id: id, group: feed.purchaseGroup)
    }

    @MainActor
    func canQuery(url: URL?) -> Bool {
        usesFreeCache(for: url) || canQuery
    }

    @MainActor
    func usesFreeCache(for url: URL?, configuration: HostToolConfiguration? = nil) -> Bool {
        guard service.creditServiceID != nil else { return false }
        return CachedLookupPolicy.target(for: url, configuration: configuration ?? querySettings ?? service.toolSettings(for: nil)) != nil
    }

    @MainActor
    func creditCost(for url: URL?, configuration: HostToolConfiguration? = nil) -> Int {
        guard !usesFreeCache(for: url, configuration: configuration) else { return 0 }
        return creditCost(configuration: configuration ?? querySettings ?? service.toolSettings(for: nil))
    }

    @MainActor
    var creditCost: Int { creditCost(configuration: querySettings ?? service.toolSettings(for: nil)) }

    @MainActor
    func creditCost(configuration: HostToolConfiguration?) -> Int {
        guard configuration?.isEnabled != false,
              let feed = dataFeed as? DataFeedPurchaseProtocol, feed.userKey == nil,
              !StoreKitModel.shared.hasLegacyAccessAwaitingConversion(feed.purchaseGroup),
              let id = service.creditServiceID else { return 0 }
        return CreditCatalog.charge(for: id, configuration: configuration) ?? 0
    }

    init(_ feed: DataFeed, service: Service) {
        dataFeed = feed
        self.service = service
    }

    required init() {
        fatalError("Configure your model's init function")
    }

    @MainActor
    var demoModel: HostSectionModel {
        let model = type(of: self).init()
        _ = try? model.initDemoData()
        return model
    }

    var demoDate: Date = .init(timeIntervalSince1970: 1_653_861_813)
    var demoUrl: URL {
        URL(staticString: "https://google.com")
    }

    @MainActor
    func initDemoData() throws -> Data? {
        reset()
        guard let data = loadJson(filename: String(describing: type(of: self))) else {
            return nil
        }
        return try configure(with: data)
    }

    @MainActor
    static func availableModels() -> [HostSectionModel] {
        [
            LocalDnsModel(),
            FreeWhoisSectionModel(),
            WhoisXmlWhoisSectionModel(),
            WhoisXmlDnsSectionModel(),
            WhoisXmlReputationSectionModel(),
            WhoIsXmlContactsSectionModel(),
            WhoIsXmlGeoLocationSectionModel(),
            WhoIsXmlCategorizationSectionModel(),
            GoogleWebRiskSectionModel(),
            CloudflareFamilyDNSSectionModel(),
            UrlParsedModel(),
        ] + WhoisXMLHostAPI.allCases.map { WhoisXMLLookupSectionModel(api: $0) }
    }

    @MainActor
    class func configure(with result: HostData, group: HostDataGroup) -> HostSectionModel? {
        for service in availableModels() {
            if result.service == service.service.name {
                do {
                    _ = try service.configure(with: result.data)
                    service.latestQueriedUrl = group.url
                    service.latestQueryDate = group.date
                    return service
                } catch {}
            }
        }

        return nil
    }

    @MainActor
    func configure(with _: Data) throws -> Data? {
        fatalError("Configure your section configure data function")
    }

    @MainActor
    @discardableResult
    func query(url _: URL? = nil) async throws -> Data {
        fatalError("Configure your section query")
    }

    static func == (lhs: HostSectionModel, rhs: HostSectionModel) -> Bool {
        lhs.service.name == rhs.service.name
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(service.name)
    }

    /// this must be called in the main queue
    @MainActor
    func reset() {
        if lookupFailure != nil { lookupFailure = nil }
        dataToCopy = nil
        content.removeAll()
        latestData = nil
    }
}
