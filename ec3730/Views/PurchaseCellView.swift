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
    var lookupCost: Int?
    @State private var showMessage = false
    @State private var message = ""

    private var creditCost: Int { quotedCreditCost ?? sectionModel.creditCost }

    private var pack: CreditCatalog.Pack? {
        guard let balance = model.creditBalance else { return nil }
        return CreditCatalog.packCovering(cost: lookupCost ?? creditCost, balance: balance)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(sectionModel.title, systemImage: "creditcard")
                .font(.headline)
            Text(sectionModel.service.description)
                .font(.subheadline)
            Text("This tool uses \(creditCost.formatted()) credits per hosted lookup.")
                .font(.subheadline)
            if let lookupCost, lookupCost > creditCost {
                Text("All selected tools need up to \(lookupCost.formatted()) credits for this lookup.")
                    .font(.subheadline.bold())
            }
            if let balance = model.creditBalance {
                Text("Available balance: \(max(0, balance).formatted()) credits")
                    .font(.subheadline)
            } else {
                Text(model.creditError ?? model.wallet.message ?? CreditError.unavailable.localizedDescription)
                    .font(.footnote)
            }
            if let pack, model.isPurchasePending(pack.id) {
                Label("Purchase requested. Credits will appear here after approval.", systemImage: "clock")
                    .font(.subheadline)
            } else if let pack, let product = model.products[pack.id] {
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
                .disabled(!model.canPurchase(product))
            } else if pack != nil {
                Button("Load credit packs") { Task { await model.loadProducts() } }
                    .disabled(model.isLoadingProducts)
            } else if model.creditBalance == nil {
                Button("Refresh balance") { Task { await model.refreshEntitlements() } }
                    .disabled(model.wallet.isRefreshing)
            } else {
                Text("Choose fewer tools to reduce the lookup cost.")
                    .font(.footnote)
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
