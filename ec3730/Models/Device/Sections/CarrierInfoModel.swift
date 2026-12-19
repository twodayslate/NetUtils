import CoreTelephony
import SwiftUI

class CarrierInfoModel: DeviceInfoSectionModel {
    private let networkInfo = CTTelephonyNetworkInfo()

    override init() {
        super.init()
        title = "Cellular Services"
        NotificationCenter.default.addObserver(self, selector: #selector(radioAccessChanged), name: .CTServiceRadioAccessTechnologyDidChange, object: nil)
    }

    @objc private func radioAccessChanged() {
        Task { @MainActor in await reload() }
    }

    @MainActor override func reload() async {
        rows.removeAll()

        if let value = networkInfo.dataServiceIdentifier {
            rows.append(.row(title: "Data Service Identifier", content: value))
        }

        if let technologies = networkInfo.serviceCurrentRadioAccessTechnology {
            for (service, technology) in technologies.sorted(by: { $0.key < $1.key }) {
                rows.append(.row(title: "Data Service \(service) Radio Access Technology", content: technology))
            }
        }

        enabled = !rows.isEmpty
    }
}
