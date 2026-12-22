import Foundation

class PhishTankSectionModel: HostSectionModel {
    @MainActor private var latestRequestID: UUID?

    required convenience init() {
        self.init(PhishTank.current, service: PhishTank.lookupService)
    }

    override var demoUrl: URL { URL(string: "https://example.org/")! }

    @MainActor
    override func configure(with data: Data) throws -> Data? {
        reset()
        return try configure(with: JSONDecoder().decode(PhishTankRecord.self, from: data))
    }

    @MainActor
    func configure(with record: PhishTankRecord) throws -> Data {
        reset()
        let data = try JSONEncoder().encode(record)
        latestData = data
        dataToCopy = String(data: data, encoding: .utf8)

        let status: String
        switch record.results.status {
        case .notListed: status = String(localized: "Not listed in PhishTank")
        case .pending: status = String(localized: "Reported — verification pending")
        case .phishing: status = String(localized: "Verified phishing")
        case .notPhishing: status = String(localized: "Verified as not phishing")
        }
        content = [
            .row(title: String(localized: "Status"), content: status),
            .row(title: String(localized: "URL"), content: record.results.checkedURL),
        ]
        if record.results.inDatabase {
            if let identifier = record.results.phishID {
                content.append(.row(title: String(localized: "Phish ID"), content: identifier))
            }
            if let page = record.results.phishDetailPage {
                let reportURL = URL(string: page, relativeTo: dataFeed.webpage)?.absoluteURL
                    .absoluteString ?? page
                content.append(.row(title: String(localized: "Report"), content: reportURL))
            }
            if let date = record.results.verifiedAt {
                content.append(.row(title: String(localized: "Verified at"), content: date))
            }
            if let date = record.results.submittedAt {
                content.append(.row(title: String(localized: "Submitted at"), content: date))
            }
        }
        content.append(.content(
            String(
                localized: "PhishTank checks individual URLs. An unlisted URL is not guaranteed to be safe."
            ),
            style: .gray
        ))
        return data
    }

    @MainActor
    @discardableResult
    override func query(url targetURL: URL? = nil) async throws -> Data {
        try Task.checkCancellation()
        let requestID = UUID()
        latestRequestID = requestID
        reset()
        guard let targetURL else { throw URLError(.badURL) }
        latestQueriedUrl = targetURL
        latestQueryDate = .now
        let record: PhishTankRecord = try await service.query(["uri": targetURL.absoluteString])
        try Task.checkCancellation()
        guard latestRequestID == requestID else { throw CancellationError() }
        return try configure(with: record)
    }
}
