import Foundation

/// The public, keyless DNS-over-HTTPS service used by 1.1.1.1 for Families.
final class CloudflareFamilyDNS: DataFeedSingleton, DataFeedService {
    let name = "Cloudflare 1.1.1.1 for Families"
    let webpage = URL(string: "https://developers.cloudflare.com/1.1.1.1/setup/")!
    var userKey: String?

    static let current = CloudflareFamilyDNS()
    static let session = URLSession.shared
    static let lookupService = LookupService()

    var services: [Service] { [Self.lookupService] }

    final class LookupService: Service {
        let name = "NSFW Check"
        let description = "Check whether Cloudflare blocks a host for adult content or malware"

        private let session: URLSession

        init(session: URLSession = CloudflareFamilyDNS.session) {
            self.session = session
        }

        func endpoint(_ userData: [String: Any?]?) -> DataFeedEndpoint? {
            guard let host = userData?["host"] as? String, !host.isEmpty else {
                return nil
            }

            return DataFeedEndpoint(host: "family.cloudflare-dns.com", path: "/dns-query", queryItems: [
                URLQueryItem(name: "name", value: host),
                URLQueryItem(name: "type", value: "A"),
            ])
        }

        func query<T: Codable>(_ userData: [String: Any?]?) async throws -> T {
            guard let url = endpoint(userData)?.url else {
                throw URLError(.badURL)
            }

            var request = URLRequest(url: url)
            request.setValue("application/dns-json", forHTTPHeaderField: "Accept")
            request.timeoutInterval = 30

            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse, (200 ..< 300).contains(response.statusCode) else {
                throw URLError(.badServerResponse)
            }

            let result = try JSONDecoder().decode(T.self, from: data)
            recordUsage()
            return result
        }
    }
}
