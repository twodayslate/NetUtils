import StoreKit
import SwiftUI

struct HostMoreChecksView: View {
    let lookup: HostBasicLookup
    @State private var selection: HostExtraCheck?
    @State private var result: HostSectionModel?
    @State private var detent = PresentationDetent.medium
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @ObservedObject private var store = StoreKitModel.shared

    init(lookup: HostBasicLookup, goal: HostOnboardingGoal?) {
        self.lookup = lookup
        _selection = State(initialValue: lookup.recommendation(for: goal))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let result {
                    HostServiceTitle(serviceName: result.title, sourceName: result.sourceLabel)
                        .font(.title2.bold())
                    Text(verbatim: lookup.host).foregroundStyle(.secondary)
                    if result.hasNoRecords {
                        Text("No records found")
                    } else {
                        HostViewSectionContent(sectionModel: result, canQuery: true)
                    }
                } else if let selection {
                    HostCheckOfferView(
                        lookup: lookup, check: selection, store: store,
                        chooseAnother: { self.selection = nil },
                        completed: { model in
                            result = model
                            detent = .large
                        }
                    )
                    .id(selection.id)
                } else {
                    Text("Which check would you like to add?")
                        .font(.title.bold())
                    Text("Choose one check for \(lookup.host). Your saved tools stay the same.")
                        .foregroundStyle(.secondary)
                    ForEach(lookup.remaining) { check in
                        Button {
                            selection = check
                        } label: {
                            LabeledContent {
                                Text("\(lookup.cost(check).formatted()) credits")
                            } label: {
                                Label { Text(check.title) } icon: { Image(systemName: check.symbol) }
                            }
                            .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("host-check-\(check.configuration.tool.rawValue)")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 8)
            .disabled(lookup.isRunning || store.isProcessing)
        }
        .safeAreaBar(edge: .bottom) {
            Button(result == nil ? "Not now" : "Done") { dismiss() }
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(lookup.isRunning || store.isProcessing)
                .accessibilityIdentifier("host-check-close")
        }
        .interactiveDismissDisabled(lookup.isRunning || store.isProcessing)
        .presentationDetents([.medium, .large], selection: $detent)
        .onChange(of: textSize, initial: true) { _, size in
            if size.isAccessibilitySize { detent = .large }
        }
        .presentationDragIndicator(.visible)
    }
}

private struct HostCheckOfferView: View {
    let lookup: HostBasicLookup
    let check: HostExtraCheck
    @ObservedObject var store: StoreKitModel
    let chooseAnother: () -> Void
    let completed: (HostSectionModel) -> Void
    @State private var reviewingPack = false
    @State private var showPlans = false
    @State private var message: String?

    var body: some View {
        let cost = lookup.cost(check)
        let balance = store.creditBalance
        let pack = balance.flatMap { CreditCatalog.packCovering(cost: cost, balance: $0) }
        let product = pack.flatMap { store.products[$0.id] }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label { Text(check.title) } icon: { Image(systemName: check.symbol) }
                    .font(.headline)
                    .foregroundStyle(.tint)
                Spacer()
                if lookup.remaining.count > 1 {
                    Button("Other checks", action: chooseAnother)
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("host-other-checks")
                }
            }
            Text(check.question)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("host-check-question")
            Text(check.detail(host: lookup.host))
                .foregroundStyle(.secondary)
            Divider()
            LabeledContent {
                if let balance {
                    Text("\(max(0, balance).formatted()) available")
                }
            } label: {
                Text("Up to \(cost.formatted()) credits").bold()
            }
            .accessibilityIdentifier("host-check-quote")
            if cost == 0 || (balance ?? 0) >= cost {
                if cost > 0 {
                    Text("Only this check will run. Successful checks with no records still use credits.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    Task { await run(cost: cost) }
                } label: {
                    if lookup.isRunning {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Run check · \(cost.formatted()) credits").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("host-check-run")
            } else if let pack, store.isPurchasePending(pack.id) {
                Label("Purchase requested. Credits will appear here after approval.", systemImage: "clock")
                    .font(.subheadline)
                    .accessibilityIdentifier("host-check-requested")
            } else if let balance, let pack, let product {
                if reviewingPack {
                    let left = (balance + pack.credits - cost).formatted()
                    Text("One-time purchase. You’ll have at least \(left) credits left after this check.")
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                    Button {
                        Task { await buy(product) }
                    } label: {
                        Text("Buy \(pack.credits.formatted()) credits · \(product.displayPrice)")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!store.canPurchase(product))
                    .accessibilityIdentifier("host-check-buy")
                } else {
                    Button {
                        reviewingPack = true
                    } label: {
                        Text("View credit pack").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("host-check-pack")
                }
            } else if balance == nil {
                let reason = store.creditError ?? store.wallet.message
                Text(reason ?? CreditError.unavailable.localizedDescription)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if cost > 0, (balance ?? 0) < cost, !reviewingPack || product == nil {
                HStack {
                    if balance == nil {
                        Button("Retry balance") { Task { await store.refreshEntitlements() } }
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    Button("All credit plans") { showPlans = true }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("host-check-plans")
                }
            }
        }
        .sheet(isPresented: $showPlans) { HostOnboardingPlansView(lookupCost: cost) }
        .alert("More checks", isPresented: Binding(get: { message != nil }, set: { _ in message = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private func buy(_ product: Product) async {
        do {
            _ = try await store.purchase(product)
            reviewingPack = false
        } catch { message = error.localizedDescription }
    }

    private func run(cost: Int) async {
        do {
            try await lookup.run(check, quotedCost: cost)
            let context = PersistenceController.shared.container.viewContext
            if HostDataGroup(context: context, url: lookup.address, sections: [check.model]) != nil {
                try? context.save()
            }
            completed(check.model)
        } catch { message = error.localizedDescription }
    }
}

private extension HostExtraCheck {
    var title: LocalizedStringResource {
        switch topic {
        case .certificates: "HTTPS certificate"
        case .email: "Email records"
        default: "Network details"
        }
    }

    var symbol: String {
        switch topic {
        case .certificates: "lock"
        case .email: "envelope"
        default: "network"
        }
    }

    var question: LocalizedStringResource {
        switch topic {
        case .certificates: "When does the certificate expire?"
        case .email: "Who can send email for this domain?"
        default: "Which network provides this address?"
        }
    }

    func detail(host: String) -> LocalizedStringResource {
        switch topic {
        case .certificates: "Check the names, issuer and expiration date on the certificate for \(host)."
        case .email: "Look up the mail servers and sender policy published by \(host)."
        default: "Check the network provider and allocated IP range behind \(host)."
        }
    }
}
