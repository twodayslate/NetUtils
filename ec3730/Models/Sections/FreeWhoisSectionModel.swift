import Foundation

class FreeWhoisSectionModel: HostSectionModel {
    override var title: String { "WHOIS" }
    override var sourceName: String { String(localized: "Direct") }

    @MainActor
    private var latestRequestID: UUID?

    required convenience init() {
        self.init(FreeWhois.current, service: FreeWhois.lookupService)
    }

    @MainActor
    override func configure(with data: Data) throws -> Data? {
        reset()
        return try configure(with: JSONDecoder().decode(FreeWhoisRecord.self, from: data))
    }

    @MainActor
    func configure(with record: FreeWhoisRecord) throws -> Data {
        reset()
        let data = try JSONEncoder().encode(record)
        latestData = data
        dataToCopy = String(data: data, encoding: .utf8)

        let fields: [(String, String?)] = [
            (String(localized: "Domain"), record.domainName),
            (String(localized: "Registrar"), record.registrar),
            (String(localized: "WHOIS Server"), record.registrarWhoisServer),
            (String(localized: "Registrant"), record.registrant),
            (String(localized: "Contact Email"), record.registrantContactEmail),
            (String(localized: "Created"), record.creationDate),
            (String(localized: "Expires"), record.expirationDate),
            (String(localized: "Updated"), record.updateDate),
        ]
        for (title, value) in fields {
            if let value, !value.isEmpty {
                content.append(.row(title: title, content: value, style: .expandable))
            }
        }
        if let servers = record.nameServers, !servers.isEmpty {
            content.append(.multiple(title: String(localized: "Name Servers"), contents: servers.map {
                .content($0, style: .expandable)
            }))
        }
        if let statuses = record.domainStatus, !statuses.isEmpty {
            content.append(.multiple(title: String(localized: "Domain Status"), contents: statuses.map {
                .content($0, style: .expandable)
            }))
        }
        if let rawData = record.rawData, !rawData.isEmpty {
            content.append(.multiple(title: String(localized: "Raw WHOIS"), contents: [
                .content(rawData, style: .expandable),
            ]))
        }
        return data
    }

    @MainActor
    @discardableResult
    override func query(url: URL? = nil) async throws -> Data {
        try Task.checkCancellation()
        let requestID = UUID()
        latestRequestID = requestID
        reset()
        guard let host = url?.host, !host.isEmpty else {
            throw URLError(.badURL)
        }
        latestQueriedUrl = url
        latestQueryDate = .now

        let record: FreeWhoisRecord = try await service.query(["host": host])
        try Task.checkCancellation()
        guard latestRequestID == requestID else {
            throw CancellationError()
        }
        return try configure(with: record)
    }
}
