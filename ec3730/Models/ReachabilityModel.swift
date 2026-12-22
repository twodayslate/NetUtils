import CoreLocation
import Foundation
import NetUtils
import Network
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
    @Published var connection: Reachability.Connection = .unavailable
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var accuracyAuthorization: CLAccuracyAuthorization = .fullAccuracy

    @Published var ssid: String?
    @Published var wifiInterface: String?
    @Published var wifiInterfaceInfo: [String: Any?]?

    @Published var interfaces = [Interface]()
    @Published private(set) var networkInterfaces = [NetworkInterfaceSnapshot]()
    let systemBootDate = UIDevice.current.boottime
    @Published private(set) var wifiInterfaceNames = Set(CNCopySupportedInterfaces() as? [String] ?? [])

    private let locationManager: CLLocationManager
    private let currentConnection: () -> Reachability.Connection
    private let fetchWiFiInformation: (@escaping WiFi.InformationCompletion) -> Void
    private var wifiInformationRequestID = UUID()
    private let pathMonitor = NWPathMonitor()

    var permissionExplanation: WiFiPermissionExplanation? {
        WiFiPermissionExplanation(authorization: authorization, accuracy: accuracyAuthorization)
    }

    var connectionAvailable: Bool {
        connection == .wifi || connection == .cellular
    }

    init(
        locationManager: CLLocationManager = CLLocationManager(),
        currentConnection: @escaping () -> Reachability.Connection = { Reachability.shared.connection },
        fetchWiFiInformation: @escaping (@escaping WiFi.InformationCompletion) -> Void = WiFi.fetchCurrent
    ) {
        self.locationManager = locationManager
        self.currentConnection = currentConnection
        self.fetchWiFiInformation = fetchWiFiInformation
        super.init()
        locationManager.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(reachabilityChanged(note:)), name: .reachabilityChanged, object: Reachability.shared)
        do {
            try Reachability.shared.startNotifier()
        } catch {
            print("could not start reachability notifier")
        }
        update()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let wifiNames = Set(path.availableInterfaces.filter { $0.type == .wifi }.map(\.name))
            Task { @MainActor [weak self] in
                self?.wifiInterfaceNames = wifiNames.union(CNCopySupportedInterfaces() as? [String] ?? [])
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "netutils.interface-types"))
    }

    deinit {
        pathMonitor.cancel()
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
        networkInterfaces = NetworkInterfaceSnapshot.capture(addresses: interfaces)
        connection = currentConnection()
        wifiInformationRequestID = UUID()
        ssid = nil
        wifiInterface = nil
        wifiInterfaceInfo = nil

        guard connection == .wifi, permissionExplanation == nil else { return }
        let requestID = wifiInformationRequestID
        fetchWiFiInformation { [weak self] network in
            guard let self,
                  wifiInformationRequestID == requestID,
                  currentConnection() == .wifi,
                  WiFiPermissionExplanation(
                      authorization: locationManager.authorizationStatus,
                      accuracy: locationManager.accuracyAuthorization
                  ) == nil,
                  let network
            else { return }

            ssid = network.ssid
            wifiInterface = network.interface
            wifiInterfaceInfo = [
                kCNNetworkInfoKeySSID as String: network.ssid,
                kCNNetworkInfoKeyBSSID as String: network.bssid,
            ]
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
