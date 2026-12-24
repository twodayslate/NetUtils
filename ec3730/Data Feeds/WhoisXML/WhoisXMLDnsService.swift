//
//  WhoisXMLDnsService.swift
//  ec3730
//
//  Created by Zachary Gorak on 10/16/19.
//  Copyright © 2019 Zachary Gorak. All rights reserved.
//

import Foundation
import UIKit

class WhoisXMLDnsService: WhoisXMLService {
    override func endpoint(_ userData: [String: Any?]?) -> DataFeedEndpoint? {
        guard let userData = userData, let domain = userData["domain"] as? String else {
            return nil
        }

        return WhoisXml.Endpoint(host: "www.whoisxmlapi.com", path: "/whoisserver/DNSService", queryItems: configuredQueryItems([
            URLQueryItem(name: "domainName", value: domain),
            URLQueryItem(name: "outputFormat", value: "JSON"),
            URLQueryItem(name: "type", value: "_all"),
        ], for: userData), serviceName: name, serviceId: id, token: WhoisXml.current.userKey, authenticationKey: "apiKey")
    }
}
