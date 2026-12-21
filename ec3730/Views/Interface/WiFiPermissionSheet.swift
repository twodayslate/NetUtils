import SwiftUI

struct WiFiPermissionSheet: View {
    let explanation: WiFiPermissionExplanation
    let continueAction: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                WiFiPermissionDetails(explanation: explanation)
                    .padding(24)
            }
            WiFiPermissionActions(explanation: explanation, continueAction: continueAction)
                .padding(24)
        }
    }
}

private struct WiFiPermissionDetails: View {
    let explanation: WiFiPermissionExplanation

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "wifi")
                .font(.largeTitle)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("See your Wi-Fi details")
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Connectivity can show your Wi-Fi network name (SSID) and access point (BSSID). iOS requires location access for these details because Wi-Fi information can reveal your location.")
            Text("NetUtils uses this access only to read Wi-Fi information. Host lookups and basic connectivity status are available without it.")
                .foregroundStyle(.secondary)
            Text(instructions)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var instructions: LocalizedStringKey {
        switch explanation {
        case .request:
            return "On the next screen, choose Allow While Using App and leave Precise Location enabled to see your Wi-Fi details."
        case .denied:
            return "Location access is off. Open Settings, choose Location, and select While Using the App with Precise Location enabled. If Location Services are off for your device, enable them in Settings > Privacy & Security > Location Services."
        case .restricted:
            return "Location access is restricted on this device. Check Screen Time or device management restrictions in Settings to allow access to Wi-Fi details."
        case .preciseLocation:
            return "Precise Location is off. Open Settings, choose Location, and enable Precise Location so iOS can share your Wi-Fi details with NetUtils."
        }
    }
}

private struct WiFiPermissionActions: View {
    @Environment(\.dismiss) private var dismiss
    let explanation: WiFiPermissionExplanation
    let continueAction: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Button(action: continueAction) {
                Text(actionTitle)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Button("Not Now") {
                dismiss()
            }
            .frame(maxWidth: .infinity)
            .controlSize(.large)
        }
    }

    private var actionTitle: LocalizedStringKey {
        explanation == .request ? "Continue" : "Open Settings"
    }
}
