import StoreKit
import SwiftUI

struct PurchaseCellView: View {
    @Environment(\.informationBackground) private var backgroundColor
    @Environment(\.selectedScreen) private var selectedScreen
    @Environment(\.hostToolCreditCost) private var quotedCreditCost
    @EnvironmentObject var demoSheet: DemoSheet
    let group: PurchaseGroup
    @ObservedObject private var model = StoreKitModel.shared
    @ObservedObject var sectionModel: HostSectionModel
    @State private var showMessage = false
    @State private var message = ""

    private var creditCost: Int { quotedCreditCost ?? sectionModel.creditCost }

    private var pack: CreditCatalog.Pack? {
        CreditCatalog.packs.first { $0.credits >= creditCost }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(sectionModel.title, systemImage: "creditcard")
                .font(.headline)
            Text(sectionModel.service.description)
                .font(.subheadline)
            Text("This tool uses \(creditCost.formatted()) credits per hosted lookup.")
                .font(.subheadline)
            if let balance = model.creditBalance {
                Text("Available balance: \(max(0, balance).formatted()) credits")
                    .font(.subheadline)
            } else {
                Text(model.creditError ?? model.wallet.message ?? CreditError.unavailable.localizedDescription)
                    .font(.footnote)
            }
            if let pack, let product = model.products[pack.id] {
                Button("Get \(pack.credits.formatted()) credits for \(product.displayPrice)") {
                    Task {
                        do {
                            if try await model.purchase(product) == .pending {
                                presentMessage(String(localized: "Your purchase is pending approval."))
                            }
                        } catch { presentMessage(error.localizedDescription) }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isProcessing || !model.hasCheckedEntitlements || model.wallet.accountToken == nil)
            } else {
                Button("Load credit packs") { Task { await model.loadProducts() } }
                    .disabled(model.isLoadingProducts)
            }
            Button("Credit packs and subscriptions in Settings") { selectedScreen.wrappedValue = .settings }
            Button("See an example query result") { demoSheet.model = sectionModel }
                .font(.footnote)
            Button("Restore purchases") {
                Task {
                    do { try await model.restore() } catch { presentMessage(error.localizedDescription) }
                }
            }
            .font(.footnote)
            .disabled(model.isProcessing)
            Text("Credits are shared across paid tools and do not expire. Shared cached lookups are free with default tool options. Local cache hits and lookups using your own API key use no NetUtils credits.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("[Privacy Policy](https://zac.gorak.us/ios/privacy) · [Terms of Use](https://zac.gorak.us/ios/terms)")
                .font(.caption)
        }
        .padding()
        .background(backgroundColor)
        .alert("App Store", isPresented: $showMessage) {
            Button("OK", role: .cancel) {}
        } message: { Text(message) }
    }

    private func presentMessage(_ text: String) {
        message = text
        showMessage = true
    }
}
