import AddressURL
import CloudKit
import CoreData
import Foundation
import KeychainAccess

final class LocalDns: DataFeedSingleton {
    var name: String = "Simple IP Lookup"

    var webpage: URL = .init(string: "https://zac.gorak.us/")!

    var userKey: String?

    static var current: LocalDns = .init()

    static var session = URLSession.shared

    var services: [Service] = [LocalDns.lookupService]
}

extension LocalDns: DataFeedService {
    var totalUsage: Int {
        services.reduce(0) { $0 + $1.usage }
    }

    static var lookupService: IPLookupService = .init()

    class IPLookupService: Service {
        var name: String = "Simple IP Lookup"
        var description = "Simple IP Lookup"

        var cache = TimedCache(expiresIn: 60)

        func endpoint(_: [String: Any?]?) -> DataFeedEndpoint? {
            nil
        }

        func query<T: Codable>(_ userData: [String: Any?]?, completion block: ((Error?, T?) -> Void)?) {
            guard let host = userData?["host"] as? String else {
                block?(URLError(.badURL), nil)
                return
            }

            DNSResolver.resolve(host: host) { error, addresses in
                guard error == nil else {
                    block?(error, nil)
                    return
                }
                guard let addresses = addresses as? T else {
                    block?(URLError(.badURL), nil)
                    return
                }

                self.recordUsage()
                block?(nil, addresses)
            }
        }

        func query<T: Codable>(_ userData: [String: Any?]?) async throws -> T {
            guard let host = userData?["host"] as? String else {
                throw URLError(.badURL)
            }

            return try await withCheckedThrowingContinuation { continuation in
                DNSResolver.resolve(host: host) { error, addresses in
                    if let error {
                        continuation.resume(with: .failure(error))
                        return
                    }
                    guard let addresses = addresses as? T else {
                        continuation.resume(with: .failure(URLError(.badURL)))
                        return
                    }

                    self.recordUsage()
                    continuation.resume(with: .success(addresses))
                }
            }
        }
    }
}
