//
//  WhoisXml.swift
//  ec3730
//
//  Created by Zachary Gorak on 9/10/18.
//  Copyright © 2018 Zachary Gorak. All rights reserved.
//

import Foundation
import KeychainAccess
import UIKit

/// API wrapper for https://whoisxmlapi.com/
final class WhoisXml: DataFeedSingleton, DataFeedPurchaseProtocol {
    let name: String = "WhoisXML API"

    var webpage: URL {
        URL(string: "https://www.whoisxmlapi.com/")!
    }

    var userKey: String? {
        didSet {
            let keychian = Keychain().synchronizable(true)
            if let key = userKey {
                try? keychian.set(key, key: UserDefaults.NetUtils.Keys.keyFor(dataFeed: self))
            } else {
                try? keychian.remove(UserDefaults.NetUtils.Keys.keyFor(dataFeed: self))
            }
        }
    }

    static var current: WhoisXml = {
        let retVal = WhoisXml()

        let keychian = Keychain().synchronizable(true)
        if let key = try? keychian.get(UserDefaults.NetUtils.Keys.keyFor(dataFeed: retVal)) {
            retVal.userKey = key
        }
        return retVal
    }()

    static var session = URLSession.shared

    let purchaseGroup = PurchaseGroup.whois
}

// MARK: - Endpoints

extension WhoisXml {
    typealias Endpoints = Endpoint
    /// A URL endpoint
    /// - SeeAlso:
    /// [Constructing URLs in Swift](https://www.swiftbysundell.com/posts/constructing-urls-in-swift)
    class Endpoint: GatewayDataFeedEndpoint {
        var jsonBody: Data?

        override var request: URLRequest? {
            guard var request = super.request else { return nil }
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.timeoutInterval = 100
            if let jsonBody {
                request.httpMethod = "POST"
                request.httpBody = jsonBody
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            // GatewayClient signs the complete request, including this body.
            return request
        }

        override var cacheKey: String { super.cacheKey + "|" + (jsonBody?.base64EncodedString() ?? "") }

        static func balanceEndpoint(for id: String?, with key: String?) -> Endpoint {
            var items = [URLQueryItem(name: "output_format", value: "JSON")]
            if let id { items.append(URLQueryItem(name: "productId", value: id)) }
            return Endpoint(host: "user.whoisxmlapi.com", path: id == nil ? "/user-service/account-balance" : "/service/account-balance",
                            queryItems: items, serviceName: "WhoisXML Balance", serviceId: id ?? "whoisxml-balance",
                            token: key, authenticationKey: "apiKey")
        }
    }
}

// MARK: - DataFeedService

extension WhoisXml: DataFeedService {
    static var whoisService: WhoisXMLService = .init(name: "WHOIS", description: "Our hosted WHOIS Lookup provides the registration details, also known as a WHOIS Record, of domain names", id: "1")

    static var dnsService: WhoisXMLService = WhoisXMLDnsService(name: "DNS", description: "Our hosted DNS Lookup provides the records associated with a domain", id: "26")

    static var reputationService: WhoisXMLService = .init(name: "Reputation", description: "Our hosted lookup uses hundreds of parameters to calculate reputation scores.", id: "20")

    static var contactsService: WhoisXMLService = WhoisXmlContactsService(
        name: "Contacts",
        description: "Our hosted domain contact information lookup includes company name, direct-dial phone numbers, email addresses, and social media links.",
        id: "29"
    )
    static var CategorizationService: WhoisXMLService = WhoIsXmlCategorizationService(
        name: "Website Categorization",
        description: "Our hosted lookup uses a machine learning (ML) engine to scan a website’s content and meta tags to classify the site.",
        id: "21"
    )

    static var GeoLocationService: WhoisXMLService = WhoIsXmlGeoLocationService(
        name: "Geolocation",
        description: "Our hosted lookup allows you to identify an IP's geographical location which can help prevent fraud, ensure regulatory compliance, and more.",
        id: "8"
    )

    var services: [Service] {
        [
            WhoisXml.whoisService,
            WhoisXml.dnsService,
            WhoisXml.reputationService,
            WhoisXml.contactsService,
            WhoisXml.CategorizationService,
            WhoisXml.GeoLocationService,
        ] + WhoisXml.additionalServices
    }
}
