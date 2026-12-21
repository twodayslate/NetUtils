import CoreLocation
import Foundation
import NetUtils
import Reachability
import SwiftUI
import SystemConfiguration.CaptiveNetwork
import UIKit

enum WiFiPermissionExplanation: String, Identifiable {
    case request
    case denied
    case restricted
    case preciseLocation

    var id: String { rawValue }

    init?(authorization: CLAuthorizationStatus, accuracy: CLAccuracyAuthorization) {
        switch authorization {
        case .notDetermined:
            self = .request
        case .denied:
            self = .denied
        case .restricted:
            self = .restricted
        case .authorizedWhenInUse, .authorizedAlways:
            guard accuracy == .reducedAccuracy else { return nil }
            self = .preciseLocation
        @unknown default:
            return nil
        }
    }
}

@MainActor
class ReachabilityModel: NSObject, ObservableObject {
    var reachability = Reachability.shared

    @Published var connection: Reachability.Connection = .unavailable
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var accuracyAuthorization: CLAccuracyAuthorization = .fullAccuracy

    @Published var ssid: String?
    @Published var wifiInterface: String?
    @Published var wifiInterfaceInfo: [String: Any?]?

    @Published var interfaces = [Interface]()

    private let locationManager: CLLocationManager

    var permissionExplanation: WiFiPermissionExplanation? {
        WiFiPermissionExplanation(authorization: authorization, accuracy: accuracyAuthorization)
    }

    var connectionAvailable: Bool {
        connection == .wifi || connection == .cellular
    }

    init(locationManager: CLLocationManager = CLLocationManager()) {
        self.locationManager = locationManager
        super.init()
        locationManager.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(reachabilityChanged(note:)), name: .reachabilityChanged, object: Reachability.shared)
        do {
            try Reachability.shared.startNotifier()
        } catch {
            print("could not start reachability notifier")
        }
        update()
    }

    @objc private nonisolated func reachabilityChanged(note _: Notification) {
        Task { @MainActor [weak self] in
            self?.update()
        }
    }

    private func update() {
        authorization = locationManager.authorizationStatus
        accuracyAuthorization = locationManager.accuracyAuthorization
        interfaces = Interface.allInterfaces()
        connection = reachability.connection
        ssid = nil
        wifiInterface = nil
        wifiInterfaceInfo = nil

        switch connection {
        case .wifi:
            if permissionExplanation == nil {
                if let (optionalInterface, optionalSsid, optionalInfo) = WiFi.ssidInfo() {
                    ssid = optionalSsid
                    wifiInterface = optionalInterface
                    wifiInterfaceInfo = optionalInfo
                }
            }
        default:
            break
        }
    }

    func reload() {
        update()
    }

    func requestWiFiInformationAccess() {
        guard locationManager.authorizationStatus == .notDetermined else { return }
        locationManager.requestWhenInUseAuthorization()
    }
}

extension ReachabilityModel: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_: CLLocationManager) {
        Task { @MainActor [weak self] in
            self?.update()
        }
    }
}
