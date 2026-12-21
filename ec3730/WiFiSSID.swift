import Foundation
import NetworkExtension
import SystemConfiguration.CaptiveNetwork

struct WiFiNetworkInfo: Sendable {
    let interface: String?
    let ssid: String
    let bssid: String
}

open class WiFi {
    typealias InformationCompletion = @MainActor (WiFiNetworkInfo?) -> Void

    class func fetchCurrent(completion: @escaping InformationCompletion) {
        NEHotspotNetwork.fetchCurrent { network in
            let info = network.map {
                WiFiNetworkInfo(
                    interface: (CNCopySupportedInterfaces() as? [String])?.first,
                    ssid: $0.ssid,
                    bssid: $0.bssid
                )
            }
            Task { @MainActor in
                completion(info)
            }
        }
    }

    public class func proxySettings(for interface: String) -> [String: Any?]? {
        let cfDict = CFNetworkCopySystemProxySettings()
        let nsDict = cfDict!.takeRetainedValue() as NSDictionary
        guard let keys = nsDict["__SCOPED__"] as? NSDictionary else {
            return nil
        }

        return keys.object(forKey: interface) as? [String: Any?]
    }
}
