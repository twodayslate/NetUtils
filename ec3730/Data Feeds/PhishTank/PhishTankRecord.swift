import Foundation

struct PhishTankRecord: Codable {
    let results: LookupResult

    struct LookupResult: Codable {
        let checkedURL: String
        let inDatabase: Bool
        let phishID: String?
        let phishDetailPage: String?
        let verified: Bool?
        let verifiedAt: String?
        let valid: Bool?
        let submittedAt: String?

        // swiftlint:disable:next nesting
        enum CodingKeys: String, CodingKey {
            case checkedURL = "url"
            case inDatabase = "in_database"
            case phishID = "phish_id"
            case phishDetailPage = "phish_detail_page"
            case verified
            case verifiedAt = "verified_at"
            case valid
            case submittedAt = "submitted_at"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            checkedURL = try container.decode(String.self, forKey: .checkedURL)
            guard let inDatabase = try Self.flag(.inDatabase, in: container) else {
                throw DecodingError.keyNotFound(
                    CodingKeys.inDatabase,
                    .init(codingPath: decoder.codingPath,
                          debugDescription: "Missing PhishTank database status")
                )
            }
            self.inDatabase = inDatabase
            if let identifier = try? container.decode(Int.self, forKey: .phishID) {
                phishID = String(identifier)
            } else {
                phishID = try container.decodeIfPresent(String.self, forKey: .phishID)
            }
            phishDetailPage = try container.decodeIfPresent(String.self, forKey: .phishDetailPage)
            verified = try Self.flag(.verified, in: container)
            valid = try Self.flag(.valid, in: container)
            verifiedAt = try container.decodeIfPresent(String.self, forKey: .verifiedAt)
            submittedAt = try container.decodeIfPresent(String.self, forKey: .submittedAt)
        }

        /// The API documents both JSON booleans and "y"/"n" flags.
        private static func flag(_ codingKey: CodingKeys,
                                 in container: KeyedDecodingContainer<CodingKeys>) throws -> Bool? {
            guard container.contains(codingKey),
                  try !container.decodeNil(forKey: codingKey) else { return nil }
            if let value = try? container.decode(Bool.self, forKey: codingKey) { return value }
            let value = try container.decode(String.self, forKey: codingKey)
            switch value.lowercased() {
            case "y", "true": return true
            case "n", "false": return false
            default:
                throw DecodingError.dataCorruptedError(
                    forKey: codingKey,
                    in: container,
                    debugDescription: "Invalid PhishTank flag"
                )
            }
        }

        var status: Status {
            guard inDatabase else { return .notListed }
            guard verified == true, let valid else { return .pending }
            return valid ? .phishing : .notPhishing
        }
    }

    enum Status: Equatable {
        case notListed
        case pending
        case phishing
        case notPhishing
    }
}
