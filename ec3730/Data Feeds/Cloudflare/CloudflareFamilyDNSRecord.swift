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
    let comments: [String]?

    enum CodingKeys: String, CodingKey {
        case status = "Status"
        case truncated = "TC"
        case answers = "Answer"
        case comments = "Comment"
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
        guard addresses.contains(where: { $0.data == "0.0.0.0" }) else {
            return .notBlocked
        }
        // An authoritative record can also point to 0.0.0.0. Require an explicit
        // policy error: Blocked (15), Censored (16), or Filtered (17).
        let hasFilteringEvidence = comments?.contains { comment in
            ["EDE(15):", "EDE(16):", "EDE(17):"].contains(where: { comment.hasPrefix($0) })
        } == true
        return hasFilteringEvidence ? .blocked : .unknown
    }
}
