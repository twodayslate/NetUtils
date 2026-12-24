//
//  WhoisXmlContactsService.swift
//  ec3730
//
//  Created by Jaspreet Singh on 18/10/22.
//  Copyright © 2022 Zachary Gorak. All rights reserved.
//

import Foundation
import UIKit

class WhoisXmlContactsService: WhoisXMLService {
    override func endpoint(_ userData: [String: Any?]?) -> DataFeedEndpoint? {
        guard let userData = userData, let domain = userData["domain"] as? String else {
            return nil
        }

        return WhoisXml.Endpoint(host: "website-contacts.whoisxmlapi.com", path: "/api/v1", queryItems: configuredQueryItems([
            URLQueryItem(name: "domainName", value: domain),
            URLQueryItem(name: "outputFormat", value: "JSON"),
        ], for: userData), serviceName: name, serviceId: id, token: WhoisXml.current.userKey, authenticationKey: "apiKey")
    }
}
