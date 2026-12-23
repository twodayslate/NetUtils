//
//  DataFeedEndpoint.swift
//  ec3730
//
//  Created by Zachary Gorak on 10/10/19.
//  Copyright © 2019 Zachary Gorak. All rights reserved.
//

import AppServices
import Foundation

open class DataFeedEndpoint {
    var schema: String
    var host: String
    var path: String
    var queryItems: [URLQueryItem]

    init(schema: String = "https", host: String, path: String = "", queryItems: [URLQueryItem] = []) {
        self.schema = schema
        self.host = host
        self.path = path
        self.queryItems = queryItems
    }

    func with(schema: String? = nil, host: String? = nil, path: String? = nil, queryItems: [URLQueryItem]? = nil) -> DataFeedEndpoint {
        DataFeedEndpoint(schema: schema ?? self.schema,
                         host: host ?? self.host,
                         path: path ?? self.path,
                         queryItems: queryItems ?? self.queryItems)
    }

    var request: URLRequest? {
        url.map { URLRequest(url: $0) }
    }

    var cacheKey: String { url?.absoluteString ?? "" }

    func response(using session: URLSession) async throws -> (Data, URLResponse) {
        guard let request else { throw DataFeedError.invalidUrl }
        return try await session.data(for: request, delegate: DataFeedRedirectDelegate.shared)
    }

    func data(using session: URLSession) async throws -> Data {
        let (data, response) = try await response(using: session)
        guard let response = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200 ..< 300).contains(response.statusCode) else {
            throw DataFeedError.custom(description: "The data service returned HTTP \(response.statusCode).",
                                       reason: nil, suggestion: "Try again later or check your API key in Data Feeds.", help: nil)
        }
        return data
    }

    var url: URL? {
        var components = URLComponents()
        components.scheme = schema
        components.host = host
        components.path = path
        components.queryItems = queryItems
        return components.url
    }
}

private final class DataFeedRedirectDelegate: NSObject, URLSessionTaskDelegate {
    static let shared = DataFeedRedirectDelegate()

    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
                    newRequest _: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // A redirect needs a new gateway request so the user key stays on the gateway origin.
        completionHandler(nil)
    }
}

/// Routes upstream requests through the shared gateway. Keys supplied by users stay in headers.
class GatewayDataFeedEndpoint: DataFeedEndpoint {
    static let gateway = URL(string: "https://gateway-service.app")!
    #if DEBUG && !targetEnvironment(simulator)
        static let appId = "netutils-development"
    #else
        static let appId = "netutils"
    #endif
    /// All tools share one persisted enrollment and the SDK's serialized assertion queue.
    static var identity = Result { try AppAttestIdentity(appId: appId, scope: "twodayslate.production") }

    static func authentication(environment: [String: String] = ProcessInfo.processInfo.environment) -> GatewayAuthentication {
        #if DEBUG && targetEnvironment(simulator)
            if let key = environment["NETUTILS_GATEWAY_DEVELOPER_KEY"], !key.isEmpty {
                return .developerKey(key)
            }
        #endif
        return .appAttest
    }

    static var authenticationProvider: () -> GatewayAuthentication = { authentication() }

    let serviceName: String
    let serviceId: String
    let token: String?
    let authenticationKey: String

    init(host: String, path: String, queryItems: [URLQueryItem], serviceName: String,
         serviceId: String, token: String?, authenticationKey: String) {
        self.serviceName = serviceName
        self.serviceId = serviceId
        self.token = token
        self.authenticationKey = authenticationKey
        super.init(host: host, path: path, queryItems: queryItems)
    }

    override var cacheKey: String { super.cacheKey + "|" + (token ?? "") }

    override var request: URLRequest? {
        guard let url else { return nil }
        return URLRequest(gateway: Self.gateway, url: url, serviceName: serviceName,
                          serviceId: serviceId, token: token, authenticationType: .query,
                          authenticationKey: authenticationKey, authenticationPrefix: nil,
                          appId: Self.appId)
    }

    override func response(using session: URLSession) async throws -> (Data, URLResponse) {
        guard let request else { throw DataFeedError.invalidUrl }
        let client = try GatewayClient(gateway: Self.gateway, appId: Self.appId, authentication: Self.authenticationProvider(),
                                       failurePolicy: .fail, identity: Self.identity.get(), session: session)
        do {
            return try await client.data(for: request)
        } catch GatewayAuthenticationError.appAttestUnsupported {
            throw DataFeedError.custom(description: "App verification is unavailable on this device.",
                                       reason: nil, suggestion: "Use a supported physical iPhone or iPad.", help: nil)
        }
    }
}
