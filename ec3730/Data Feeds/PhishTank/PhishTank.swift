import Foundation
import KeychainAccess

final class PhishTank: DataFeedSingleton, DataFeedService {
    let name = "PhishTank"
    let webpage = URL(string: "https://phishtank.org/api_info.php")!

    var userKey: String? {
        didSet {
            let keychain = Keychain().synchronizable(true)
            let keyName = UserDefaults.NetUtils.Keys.keyFor(dataFeed: self)
            if let userKey {
                try? keychain.set(userKey, key: keyName)
            } else {
                try? keychain.remove(keyName)
            }
        }
    }

    static let current: PhishTank = {
        let feed = PhishTank()
        feed.userKey = try? Keychain().synchronizable(true)
            .get(UserDefaults.NetUtils.Keys.keyFor(dataFeed: feed))
        return feed
    }()

    static let session = URLSession.shared
    static let lookupService = LookupService()
    var services: [Service] { [Self.lookupService] }

    final class LookupService: Service {
        let name = "PhishTank"
        let description = "Check URLs against PhishTank's community phishing reports"
        private let session: URLSession
        private let apiKey: () -> String?

        init(
            session: URLSession = PhishTank.session,
            apiKey: @escaping () -> String? = { PhishTank.current.userKey }
        ) {
            self.session = session
            self.apiKey = apiKey
        }

        func endpoint(_ userData: [String: Any?]?) -> DataFeedEndpoint? {
            guard let targetURI = userData?["uri"] as? String,
                  let targetURL = URL(string: targetURI),
                  ["http", "https"].contains(targetURL.scheme?.lowercased() ?? ""),
                  let host = targetURL.host, !host.isEmpty else {
                return nil
            }
            return DataFeedEndpoint(host: "checkurl.phishtank.com", path: "/checkurl/")
        }

        func request(_ userData: [String: Any?]?) throws -> URLRequest {
            guard let endpointURL = endpoint(userData)?.url,
                  let targetURI = userData?["uri"] as? String else {
                throw URLError(.badURL)
            }
            var fields = [
                URLQueryItem(name: "url", value: targetURI),
                URLQueryItem(name: "format", value: "json"),
            ]
            if let userKey = apiKey()?.trimmingCharacters(in: .whitespacesAndNewlines), !userKey.isEmpty {
                fields.append(URLQueryItem(name: "app_key", value: userKey))
            }
            var form = URLComponents()
            form.queryItems = fields

            var request = URLRequest(url: endpointURL)
            request.httpMethod = "POST"
            // A literal '+' is a space in form encoding, including inside URLs and keys.
            request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
                .data(using: .utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(
                "NetUtils/1.0 (+https://github.com/twodayslate/NetUtils)",
                forHTTPHeaderField: "User-Agent"
            )
            request.timeoutInterval = 30
            return request
        }

        func query<T: Codable>(_ userData: [String: Any?]?) async throws -> T {
            let request = try request(userData)
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            switch response.statusCode {
            case 200 ..< 300: break
            case 429, 509: throw LookupError.rateLimited
            case 401, 403: throw LookupError.accessDenied
            default: throw LookupError.httpStatus(response.statusCode)
            }
            return try JSONDecoder().decode(T.self, from: data)
        }
    }

    enum LookupError: LocalizedError {
        case rateLimited
        case accessDenied
        case httpStatus(Int)

        var errorDescription: String? {
            switch self {
            case .rateLimited:
                return String(
                    localized: """
                    PhishTank's request limit was reached. Try again later. \
                    An optional API key can be set in Settings → Data Feeds.
                    """
                )
            case .accessDenied:
                return String(
                    localized: """
                    PhishTank denied access. Try again later or check your API key \
                    in Settings → Data Feeds.
                    """
                )
            case let .httpStatus(status):
                return String(localized: "PhishTank request failed (HTTP \(status)).")
            }
        }
    }
}
