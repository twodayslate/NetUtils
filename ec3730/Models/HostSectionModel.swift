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

    /// A guide snapshot and its source represent the same failed attempt.
    private struct FailedAttempt {
        let id = UUID()
        let error: Error
    }

    @MainActor @Published private var failedAttempt: FailedAttempt?
    @MainActor var lookupFailure: Error? { failedAttempt?.error }
    @MainActor var failureID: UUID? { failedAttempt?.id }

    @MainActor
    var failureMessage: String? {
        guard let lookupFailure else { return nil }
        let reason = HostLookupFailure(lookupFailure)
        if reason == .other || reason == .insufficientCredits {
            return (lookupFailure as? LocalizedError)?.errorDescription
                ?? (lookupFailure as NSError).userInfo[NSLocalizedDescriptionKey] as? String
                ?? reason.errorDescription
        }
        return reason.errorDescription
    }

    @MainActor
    var hasNoRecords: Bool {
        latestData != nil && content.isEmpty
    }

    /// A completed response can be saved even when it has nothing to show in the guide.
    @MainActor
    var isExampleResult: Bool {
        latestData != nil && !content.isEmpty
            && CachedLookupPolicy.target(for: latestQueriedUrl, configuration: querySettings) != nil
    }

    /// Keep empty and failed attempts in guide snapshots so their status stays visible.
    @MainActor
    var isExampleAttempt: Bool {
        (latestData != nil || lookupFailure != nil) && CachedLookupPolicy.target(for: latestQueriedUrl, configuration: querySettings) != nil
    }

    @MainActor
    func recordFailure(_ error: Error, for url: URL?) {
        reset()
        latestQueriedUrl = url
        latestQueryDate = .now
        failedAttempt = FailedAttempt(error: error)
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
        failedAttempt = source.failedAttempt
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
            + TregHostAPI.allCases.map { TregLookupSectionModel(api: $0) }
    }

    @MainActor
    class func configure(with result: HostData, group: HostDataGroup) -> HostSectionModel? {
        for service in availableModels() {
            if result.service == service.service.name {
                do {
                    if let failure = result.failure {
                        service.failedAttempt = FailedAttempt(error: failure)
                    } else {
                        _ = try service.configure(with: result.data)
                    }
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
        if failedAttempt != nil { failedAttempt = nil }
        dataToCopy = nil
        content.removeAll()
        latestData = nil
    }
}
