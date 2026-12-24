//
//  WhoIsXmlCategorizationService.swift
//  ec3730
//
//  Created by admin on 04/11/22.
//  Copyright © 2022 Zachary Gorak. All rights reserved.
//

import Foundation
import UIKit

class WhoIsXmlCategorizationService: WhoisXMLService {
    override func endpoint(_ userData: [String: Any?]?) -> DataFeedEndpoint? {
        guard let userData = userData, let userInput = userData["url"] as? URL, let url_string = userInput.host else {
            return nil
        }

        return WhoisXml.Endpoint(host: "website-categorization.whoisxmlapi.com", path: "/api/v3", queryItems: configuredQueryItems([
            URLQueryItem(name: "url", value: url_string),
            URLQueryItem(name: "outputFormat", value: "JSON"),
        ], for: userData), serviceName: name, serviceId: id, token: WhoisXml.current.userKey, authenticationKey: "apiKey")
    }
}
