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
            queryItems: configuredQueryItems([
                URLQueryItem(name: "domainName", value: domain),
                URLQueryItem(name: "outputFormat", value: "JSON"),
                URLQueryItem(name: "da", value: "2"),
                URLQueryItem(name: "ip", value: "1"),
            ], for: userData), serviceName: name, serviceId: id, token: WhoisXml.current.userKey, authenticationKey: "apiKey"
        )
    }

    /// Converts non-JSON success responses (such as screenshots) into a saved JSON payload.
    func responseData(_ data: Data) throws -> Data { data }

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

    func query<T: Codable>(_ userData: [String: Any?]?) async throws -> T {
        try Task.checkCancellation()
        let configuration = toolSettings(for: userData)
        let cacheTarget = CachedLookupPolicy.target(for: userData?["url"] as? URL, configuration: configuration)
        var input = userData
        input?["toolSettings"] = configuration
        if let cacheTarget {
            input?["url"] = cacheTarget
            input?["domain"] = cacheTarget.host
            if let service = self as? WhoisXMLHostService, service.api.requiresAddress {
                input?["ipAddress"] = try await CachedLookupPolicy.address(for: cacheTarget, ipv4Only: service.api.requiresIPv4)
            }
        }
        guard let endpoint = endpoint(input) else { throw DataFeedError.invalidUrl }
        if let cacheTarget {
            guard let gateway = endpoint as? GatewayDataFeedEndpoint else { throw CachedLookupPolicy.unavailable }
            gateway.serverCacheTarget = cacheTarget
        }
        guard endpoint.request != nil else { throw DataFeedError.invalidUrl }
        let cacheKey = endpoint.cacheKey
        let key = (endpoint as? GatewayDataFeedEndpoint)?.token
        let minimumBalance = userData?["minimumBalance"] as? Int ?? 50
        let requiredBalance = minimumBalance + (configuration?.extraProviderCredits ?? 0)
        let data = try await PaidLookupCoordinator.shared.perform(key: cacheKey, serviceID: id,
                                                                  personalKey: key != nil, group: .whois,
                                                                  serverCached: cacheTarget != nil,
                                                                  cache: cacheTarget == nil && configuration?.bypassesCache != true ? cache : nil,
                                                                  configuration: configuration, preflight: {
                                                                      guard cacheTarget == nil else { return }
                                                                      let availableBalance = try await self.balance(for: key)
                                                                      guard availableBalance > requiredBalance else {
                                                                          throw DataFeedError.lowBalance(balance: availableBalance)
                                                                      }
                                                                  }) {
            let (data, response) = try await endpoint.response(using: WhoisXml.session)
            try Task.checkCancellation()
            try Self.validate(data, response: response)
            let normalized = try self.responseData(data)
            _ = try Self.decoder().decode(T.self, from: normalized)
            return normalized
        }
        let result = try Self.decoder().decode(T.self, from: data)
        recordUsage()
        return result
    }

    func balance(key: String?, completion block: ((Error?, Int?) -> Void)? = nil) {
        Task {
            do {
                let credits = try await balance(for: key)
                block?(nil, credits)
            } catch {
                block?(error, nil)
            }
        }
    }

    func balance(for key: String?) async throws -> Int {
        let endpoint = WhoisXml.Endpoint.balanceEndpoint(for: id, with: key)
        let (data, response) = try await endpoint.response(using: WhoisXml.session)
        try Self.validate(data, response: response)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["data"] as? [[String: Any]],
              let first = entries.first, entries.count == 1,
              let credits = first["credits"] as? Int else {
            throw DataFeedError.parse
        }
        return credits
    }

    static func validate(_ data: Data, response: URLResponse) throws {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        // WhoisXML services use several different error envelopes, sometimes with HTTP 200.
        let failure = json?["ErrorMessage"] ?? json?["error"] ?? json?["Error"]
        if let failure, !(failure is NSNull), (failure as? Bool) != false {
            let details = failure as? [String: Any]
            let message = (failure as? String) ?? (details?["msg"] as? String)
                ?? (details?["message"] as? String) ?? (json?["message"] as? String)
                ?? "WhoisXML API could not complete the lookup."
            throw DataFeedError.custom(description: message, reason: nil, suggestion: nil, help: nil)
        }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200 ..< 300).contains(http.statusCode) else {
            if let message = json?["message"] as? String {
                throw DataFeedError.custom(description: message, reason: nil, suggestion: nil, help: nil)
            }
            throw DataFeedError.custom(description: "The data service returned HTTP \(http.statusCode).",
                                       reason: nil, suggestion: "Try again later or check your API key in Usage.", help: nil)
        }
        guard !data.isEmpty else { throw DataFeedError.empty }
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = isoFormatter.date(from: value) { return date }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            let formats = [
                "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd", "yyyy-MM-dd HH:mm:ss.SSS ZZZ",
                "yyyy-MM-dd HH:mm:ss ZZZ", "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",
            ]
            for format in formats {
                formatter.dateFormat = format
                if let date = formatter.date(from: value) { return date }
            }
            if let date = ISO8601DateFormatter().date(from: value) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Cannot decode date string \(value)")
        }
        return decoder
    }
}

extension WhoisXMLService: Equatable {
    static func == (lhs: WhoisXMLService, rhs: WhoisXMLService) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name
    }
}
