import Foundation

class CloudflareFamilyDNSSectionModel: HostSectionModel {
    @MainActor
    private var latestRequestID: UUID?

    required convenience init() {
        self.init(CloudflareFamilyDNS.current, service: CloudflareFamilyDNS.lookupService)
    }

    override var demoUrl: URL {
        URL(string: "https://nudity.testcategory.com")!
    }

    @MainActor
    override func configure(with data: Data) throws -> Data? {
        reset()
        let record = try JSONDecoder().decode(CloudflareFamilyDNSRecord.self, from: data)
        return try configure(with: record)
    }

    @MainActor
    func configure(with record: CloudflareFamilyDNSRecord) throws -> Data {
        reset()
        let data = try JSONEncoder().encode(record)
        latestData = data
        dataToCopy = String(data: data, encoding: .utf8)

        let status: String
        switch record.filterStatus {
        case .blocked:
            status = String(localized: "Blocked (adult content or malware)")
        case .notBlocked:
            status = String(localized: "Not blocked")
        case .unknown:
            status = String(localized: "Unknown (DNS lookup inconclusive)")
        }

        content = [
            .row(title: String(localized: "Status"), content: status),
            .row(title: String(localized: "Provider"), content: dataFeed.name),
            .content(String(localized: "Cloudflare filters adult content and malware. Results apply to the host, not individual pages."), style: .gray),
        ]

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

        let record: CloudflareFamilyDNSRecord = try await service.query(["host": host])
        try Task.checkCancellation()
        guard latestRequestID == requestID else {
            throw CancellationError()
        }
        return try configure(with: record)
    }
}
