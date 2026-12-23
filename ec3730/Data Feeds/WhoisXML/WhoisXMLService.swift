//
//  WhoisXMLService.swift
//  ec3730
//
//  Created by Zachary Gorak on 10/16/19.
//  Copyright © 2019 Zachary Gorak. All rights reserved.
//

import CoreData
import Foundation
import UIKit

class WhoisXMLService: Service {
    // MARK: - Properties

    var name: String
    var id: String
    var description: String

    static var cache = [String: TimedCache]()
    static let queue = DispatchQueue(label: "WhoisXMLService")

    var cache: TimedCache {
        Self.queue.sync {
            if let currentCache = Self.cache[id] {
                return currentCache
            }
            let newCache = TimedCache(expiresIn: 600) // 10 minutes
            Self.cache[id] = newCache
            return newCache
        }
    }

    // MARK: - Initializers

    init(name: String, description: String, id: String) {
        self.name = name
        self.id = id
        self.description = description
    }

    func endpoint(_ userData: [String: Any?]?) -> DataFeedEndpoint? {
        guard let userData = userData, let domain = userData["domain"] as? String else {
            return nil
        }

        let isReputation = self == WhoisXml.reputationService
        return WhoisXml.Endpoint(
            host: isReputation ? "domain-reputation.whoisxmlapi.com" : "www.whoisxmlapi.com",
            path: isReputation ? "/api/v1" : "/whoisserver/WhoisService",
            queryItems: [
                URLQueryItem(name: "domainName", value: domain),
                URLQueryItem(name: "outputFormat", value: "JSON"),
                URLQueryItem(name: "da", value: "2"),
                URLQueryItem(name: "ip", value: "1"),
            ], serviceName: name, serviceId: id, token: WhoisXml.current.userKey, authenticationKey: "apiKey"
        )
    }

    func query<T: Codable>(_ userData: [String: Any?]?, completion block: ((Error?, T?) -> Void)?) {
        Task {
            do {
                let result: T = try await query(userData)
                block?(nil, result)
            } catch {
                block?(error, nil)
            }
        }
    }

    func balance(key: String?, completion block: ((Error?, Int?) -> Void)? = nil) {
        Task {
            do { try await block?(nil, balance(for: key)) } catch { block?(error, nil) }
        }
    }

    func query<T: Decodable & Encodable>(_ userData: [String: Any?]?) async throws -> T {
        guard let endpoint = endpoint(userData), endpoint.request != nil else {
            throw DataFeedError.invalidUrl
        }

        let minimumBalance = userData?["minimumBalance"] as? Int ?? 50

        if let cached: T = cache.value(for: endpoint.cacheKey) {
            usage += 1
            return cached
        }

        let balance = try await balance(for: WhoisXml.current.userKey)

        guard balance > minimumBalance else {
            throw DataFeedError.lowBalance(balance: balance)
        }

        usage += 1

        let data = try await endpoint.data(using: WhoisXml.session)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom {
            decoder in
            let container = try decoder.singleValueContainer()
            let dateString = try container.decode(String.self)

            let formatter = DateFormatter()
            let formats = [
                "yyyy-MM-dd HH:mm:ss",
                "yyyy-MM-dd",
                "yyyy-MM-dd HH:mm:ss.SSS ZZZ",
                "yyyy-MM-dd HH:mm:ss ZZZ", // 1997-09-15 07:00:00 UTC,
                "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", // 2016-11-05T04:45:03.00Z
            ]

            for format in formats {
                formatter.dateFormat = format
                if let date = formatter.date(from: dateString) {
                    return date
                }
            }

            let iso = ISO8601DateFormatter()
            iso.timeZone = TimeZone(abbreviation: "UTC")
            if let date = iso.date(from: dateString) {
                return date
            }

            if let date = ISO8601DateFormatter().date(from: dateString) {
                return date
            }

            throw DecodingError.dataCorruptedError(in: container,
                                                   debugDescription: "Cannot decode date string \(dateString)")
        }

        let coordinator = try decoder.decode(T.self, from: data)
        cache.add(coordinator, for: endpoint.cacheKey)
        return coordinator
    }

    func balance(for key: String?) async throws -> Int {
        let endpoint = WhoisXml.Endpoint.balanceEndpoint(for: id, with: key)
        let data = try await endpoint.data(using: WhoisXml.session)

        guard let json = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
              let jsonDataArray = json["data"] as? [Any?],
              jsonDataArray.count == 1,
              let first = jsonDataArray[0] as? [String: Any?],
              let balance = first["credits"] as? Int else {
            throw DataFeedError.parse
        }

        return balance
    }
}

extension WhoisXMLService: Equatable {
    static func == (lhs: WhoisXMLService, rhs: WhoisXMLService) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name
    }
}
