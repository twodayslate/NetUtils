import Foundation
import SwiftWhois

/// Queries public WHOIS servers without an API key or subscription.
final class FreeWhois: DataFeedSingleton, DataFeedService {
    let name = "SwiftWhois"
    let webpage = URL(string: "https://github.com/isaced/SwiftWhois")!
    var userKey: String?

    static let current = FreeWhois()
    static let session = URLSession.shared
    static let lookupService = LookupService()

    var services: [Service] { [Self.lookupService] }

    final class LookupService: Service {
        // Service names also identify saved results and section preferences.
        let name = "Free WHOIS"
        let description = "Look up domain registration information directly from public WHOIS servers"

        private let lookup: (String) async throws -> FreeWhoisRecord?

        init(lookup: @escaping (String) async throws -> FreeWhoisRecord? = { host in
            try await SwiftWhois.lookup(domain: host).map(FreeWhoisRecord.init)
        }) {
            self.lookup = lookup
        }

        func endpoint(_: [String: Any?]?) -> DataFeedEndpoint? {
            nil
        }

        func query<T: Codable>(_ userData: [String: Any?]?) async throws -> T {
            try Task.checkCancellation()
            guard let host = userData?["host"] as? String, !host.isEmpty,
                  !host.contains(where: { $0.isWhitespace || $0.isNewline }) else {
                throw URLError(.badURL)
            }

            guard let record = try await lookup(host) else {
                throw URLError(.cannotParseResponse)
            }
            try Task.checkCancellation()
            let result = try JSONDecoder().decode(T.self, from: JSONEncoder().encode(record))
            recordUsage()
            return result
        }
    }
}
