import Foundation
import UIKit

class WhoIsXmlGeoLocationService: WhoisXMLService {
    override func endpoint(_ userData: [String: Any?]?) -> DataFeedEndpoint? {
        guard let userData = userData, let domain = userData["domain"] as? String else {
            return nil
        }

        return WhoisXml.Endpoint(host: "ip-geolocation.whoisxmlapi.com", path: "/api/v1", queryItems: [
            URLQueryItem(name: "domain", value: domain),
        ], serviceName: name, serviceId: id, token: WhoisXml.current.userKey, authenticationKey: "apiKey")
    }
}
