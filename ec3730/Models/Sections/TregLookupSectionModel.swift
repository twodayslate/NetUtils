import Foundation

final class TregLookupSectionModel: HostSectionModel {
    let api: TregHostAPI
    @MainActor private var latestRequestID: UUID?

    init(api: TregHostAPI, service: Service? = nil) {
        self.api = api
        super.init(Treg.current, service: service ?? Treg.current.services.first { $0.creditServiceID == api.serviceID }!)
    }

    required convenience init() { self.init(api: .tregMailSecurity) }

    override var sourceName: String { api.provider + " via Treg" }
    override var demoUrl: URL { URL(string: "https://example.com")! }

    @MainActor
    override var demoModel: HostSectionModel {
        let model = TregLookupSectionModel(api: api)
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
        let records = try api.records(in: data)
        let object = try JSONSerialization.jsonObject(with: data)
        let saved = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        content = records.count == 1 ? HostJSONResult.rows(records[0]) : (records.isEmpty ? [] : HostJSONResult.rows(records))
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
        guard let url, CachedLookupPolicy.supportedHost(for: url) != nil else { throw URLError(.badURL) }
        latestQueriedUrl = url
        latestQueryDate = .now
        let input = queryParameters(["url": url])
        guard service.endpoint(input) != nil else { throw DataFeedError.invalidUrl }
        guard canQuery(url: url) else { throw MoreStoreKitError.NotPurchased }
        let response: JSONAny = try await service.query(input)
        try Task.checkCancellation()
        guard latestRequestID == requestID else { throw CancellationError() }
        let data = try JSONEncoder().encode(response)
        return try configure(with: data) ?? data
    }
}
