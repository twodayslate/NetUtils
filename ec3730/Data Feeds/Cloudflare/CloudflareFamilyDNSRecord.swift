import Foundation

struct CloudflareFamilyDNSRecord: Codable {
    struct Answer: Codable {
        let type: Int
        let data: String
    }

    enum FilterStatus {
        case blocked
        case notBlocked
        case unknown
    }

    let status: Int
    let truncated: Bool?
    let answers: [Answer]?

    enum CodingKeys: String, CodingKey {
        case status = "Status"
        case truncated = "TC"
        case answers = "Answer"
    }

    var filterStatus: FilterStatus {
        // DNS failures, truncated replies and missing A records cannot establish a result.
        guard status == 0, truncated != true else {
            return .unknown
        }
        let addresses = (answers ?? []).filter { $0.type == 1 }
        guard !addresses.isEmpty else {
            return .unknown
        }
        // Families uses this address for both adult-content and malware blocks.
        return addresses.contains(where: { $0.data == "0.0.0.0" }) ? .blocked : .notBlocked
    }
}
