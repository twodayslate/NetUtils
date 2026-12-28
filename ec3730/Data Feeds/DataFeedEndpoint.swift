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
                                       reason: nil, suggestion: "Try again later or check your API key in Usage.", help: nil)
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
    let authenticationType: GatewayServiceAuthType
    /// The app's free URL policy opts normal provider requests into shared caching.
    var serverCacheTarget: URL?

    init(host: String, path: String, queryItems: [URLQueryItem], serviceName: String,
         serviceId: String, token: String?, authenticationKey: String, authenticationType: GatewayServiceAuthType = .query) {
        self.serviceName = serviceName
        self.serviceId = serviceId
        self.token = token
        self.authenticationKey = authenticationKey
        self.authenticationType = authenticationType
        super.init(host: host, path: path, queryItems: queryItems)
    }

    override var cacheKey: String {
        if serverCacheTarget != nil { return super.cacheKey + "|server-cache-ttl=\(Int(CachedLookupPolicy.lifetime))" }
        return super.cacheKey + "|" + (token ?? "")
    }

    override var request: URLRequest? {
        guard let url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let upstreamHost = components.host, !upstreamHost.isEmpty else { return nil }
        components.scheme = Self.gateway.scheme
        components.host = Self.gateway.host
        components.port = Self.gateway.port
        guard let gatewayURL = components.url else { return nil }

        // The SDK's convenience initializer reads UIDevice.identifierForVendor synchronously.
        // Keep parallel request construction free of UIKit; GatewayClient authenticates on send.
        var request = URLRequest(url: gatewayURL)
        request.setValue(Self.appId, forHTTPHeaderField: "x-gateway-app-id")
        request.setValue(upstreamHost, forHTTPHeaderField: "x-gateway-service-host")
        request.setValue(serviceName, forHTTPHeaderField: "x-gateway-service-name")
        request.setValue(serviceId, forHTTPHeaderField: "x-gateway-service-id")
        request.setValue(authenticationType.rawValue, forHTTPHeaderField: "x-gateway-service-auth-type")
        request.setValue(authenticationKey, forHTTPHeaderField: "x-gateway-service-auth-key")
        request.setValue(serverCacheTarget == nil ? token : nil, forHTTPHeaderField: "x-gateway-service-token")
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "x-gateway-bundle-identifier")
        request.setValue(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String, forHTTPHeaderField: "x-gateway-bundle-version")
        if serverCacheTarget != nil {
            request.setValue(String(Int(CachedLookupPolicy.lifetime)), forHTTPHeaderField: "x-gateway-cache-ttl")
            // Keep the cached application request identical across devices and app versions.
            request.setValue("NetUtils-Shared-Cache/1", forHTTPHeaderField: "User-Agent")
            request.setValue("en", forHTTPHeaderField: "Accept-Language")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpShouldHandleCookies = false
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }
        return request
    }

    override func response(using session: URLSession) async throws -> (Data, URLResponse) {
        guard let request else { throw DataFeedError.invalidUrl }
        if serverCacheTarget != nil {
            // Require an explicit handshake before sending any free lookup. Older
            // gateway versions must never interpret this as a live provider request.
            var capability = URLRequest(url: Self.gateway.appendingPathComponent("_gateway/cache"))
            capability.cachePolicy = .reloadIgnoringLocalCacheData
            let (_, response) = try await session.data(for: capability, delegate: DataFeedRedirectDelegate.shared)
            guard let http = response as? HTTPURLResponse, http.statusCode == 204,
                  http.value(forHTTPHeaderField: "x-gateway-cache-version") == "2" else {
                throw CachedLookupPolicy.unavailable
            }
        }
        let client = try GatewayClient(gateway: Self.gateway, appId: Self.appId, authentication: Self.authenticationProvider(),
                                       failurePolicy: .fail, identity: Self.identity.get(), session: session)
        do {
            let (data, response) = try await client.data(for: request)
            if serverCacheTarget != nil {
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      http.value(forHTTPHeaderField: "x-gateway-cache-status") == "HIT",
                      let fetched = http.value(forHTTPHeaderField: "x-gateway-cache-fetched-at").flatMap(TimeInterval.init),
                      let expiration = http.value(forHTTPHeaderField: "x-gateway-cache-expires-at").flatMap(TimeInterval.init),
                      expiration - fetched == CachedLookupPolicy.lifetime,
                      expiration > Date.now.timeIntervalSince1970 else { throw CachedLookupPolicy.unavailable }
            }
            return (data, response)
        } catch GatewayAuthenticationError.appAttestUnsupported {
            throw DataFeedError.custom(description: "App verification is unavailable on this device.",
                                       reason: nil, suggestion: "Use a supported physical iPhone or iPad.", help: nil)
        }
    }
}
