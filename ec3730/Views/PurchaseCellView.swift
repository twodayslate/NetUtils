import NavigationSplitTab
import StoreKit
import SwiftUI

struct PurchaseCellView: View {
    let group: PurchaseGroup
    @ObservedObject private var model = StoreKitModel.shared
    @ObservedObject var sectionModel: HostSectionModel

    @EnvironmentObject var demoSheet: DemoSheet
    @EnvironmentObject var navigation: NavigationSplitTabModel<ScreenId>

    @State private var subscriptionPeriod = Product.SubscriptionPeriod.Unit.month
    @State private var isWorking = false
    @State private var showMessage = false
    @State private var message = ""

    var heading: String {
        sectionModel.dataFeed.name
    }

    var subheading: String {
        sectionModel.service.description
    }

    let imageSize: CGFloat = UIDevice.current.userInterfaceIdiom == .phone ? 48.0 : 64.0
    @State var showTerms = false

    enum Style {
        static let termsOpacity: CGFloat = 0.7
        static let buyButtonCornerRadius: CGFloat = 16.0
    }

    var isOneTimePurchase: Bool {
        group == .webRisk
    }

    @State var supportsIntroOffer = false

    var body: some View {
        VStack(alignment: .leading) {
            HStack(alignment: .top) {
                Image(systemName: "lock.shield.fill")
                    .renderingMode(.template)
                    .resizable()
                    .foregroundColor(.accentColor)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: imageSize)
                VStack(alignment: .leading) {
                    Text(heading)
                        .font(.headline)
                    Text(subheading)
                        .font(.subheadline)
                }
                .foregroundColor(Color(uiColor: UIColor.label))
            }

            Button(action: {
                demoSheet.model = sectionModel
            }, label: {
                Text("See an example query result!")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundColor(.accentColor)
            })
            .frame(maxWidth: .infinity)
            .padding(.bottom, 6)

            if supportsIntroOffer, let offer = product?.subscription?.introductoryOffer {
                Text("Try free for \(offer.period.displayDuration). The subscription then renews automatically at the price below.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            VStack(alignment: .center) {
                buyButton()
                    .padding(.vertical, 4)

                DisclosureGroup(
                    isExpanded: $showTerms,
                    content: {
                        VStack {
                            HStack {
                                Button(action: {
                                    Task {
                                        await restore()
                                    }
                                }, label: {
                                    Label("Restore", systemImage: "arrow.clockwise.circle")
                                })
                                .disabled(model.isProcessing)
                                Spacer()

                                Button {
                                    navigation.selectedScreen = .settings
                                } label: {
                                    Label(isOneTimePurchase ? "Full Purchase Information in Settings" : "More Subscription Options in Settings", systemImage: "gear.circle")
                                }
                            }
                            .font(.footnote)
                            .padding()
                            .labelStyle(.titleOnly)

                            purchaseTerms()
                        }
                    },
                    label: {
                        Label("Purchase Information, Terms of Use, & Privacy Policy", systemImage: "info.circle")
                            .font(.caption)
                            .opacity(showTerms ? 1.0 : 0.7)
                    }
                )
            }
        }
        .padding()
        .background(Color(UIColor.systemBackground))
        .contextMenu(menuItems: {
            if let product {
                Button {
                    Task { await buy(product) }
                } label: {
                    Label(product.purchaseTitle, systemImage: "lock")
                }
                .disabled(model.isProcessing || !model.hasCheckedEntitlements)
            }
            Button {
                Task {
                    await restore()
                }
            } label: {
                Label("Restore", systemImage: "arrow.clockwise")
            }
            .disabled(model.isProcessing)
            if subscriptions.count > 1 {
                Button {
                    if subscriptionPeriod == .month {
                        subscriptionPeriod = .year
                    } else {
                        subscriptionPeriod = .month
                    }
                } label: {
                    Label("Change subscription period", systemImage: "calendar")
                }
            }
            Divider()
            Button {
                demoSheet.model = sectionModel
            } label: {
                Label("Show example query", systemImage: "doc.text")
            }
            Button {
                navigation.selectedScreen = .settings
            } label: {
                Label("Go to Settings", systemImage: "gear")
            }
        })
        .task(id: product) {
            supportsIntroOffer = false
            guard let subscription = product?.subscription,
                  subscription.introductoryOffer?.paymentMode == .freeTrial else { return }
            let eligible = await subscription.isEligibleForIntroOffer
            guard !Task.isCancelled else { return }
            supportsIntroOffer = eligible
        }
        .alert("App Store", isPresented: $showMessage) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message)
        }
    }

    private var subscriptions: [Product] {
        model.products(for: group).filter { $0.type == .autoRenewable }
    }

    private var product: Product? {
        if isOneTimePurchase {
            return model.products(for: group).first
        }
        return subscriptions.first { $0.subscription?.subscriptionPeriod.unit == subscriptionPeriod } ?? subscriptions.first
    }

    @ViewBuilder
    private func buyButton() -> some View {
        if isWorking || !model.hasCheckedEntitlements || (product == nil && model.isLoadingProducts) {
            ProgressView().frame(maxWidth: .infinity)
        } else if let product {
            Button {
                Task { await buy(product) }
            } label: {
                Text(product.purchaseTitle)
                    .bold()
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.accentColor)
                    .foregroundColor(.white)
                    .cornerRadius(Style.buyButtonCornerRadius)
            }
            .disabled(model.isProcessing)
        } else {
            Button("Prices unavailable. Try again") {
                Task { await model.loadProducts() }
            }
        }
    }

    private func purchaseTerms() -> some View {
        Group {
            if isOneTimePurchase {
                Text("Payment will be charged to your Apple ID account at the confirmation of purchase. ") + privacyAndTerms()
            } else {
                Text("Payment will be charged to your Apple ID account at the confirmation of purchase. The subscription automatically renews unless it is canceled at least 24 hours before the end of the current period. Your account will be charged for renewal within 24 hours prior to the end of the current period. You can manage and cancel your subscriptions by going to your App Store account settings after purchase. ") + privacyAndTerms()
            }
        }
        .font(.caption2)
        .foregroundColor(Color(UIColor.tertiaryLabel))
        .tint(Color(UIColor.secondaryLabel).opacity(Style.termsOpacity))
    }

    private func privacyAndTerms() -> Text {
        Text("By using our services you agree to and have read our ") +
            Text("[Privacy Policy](https://zac.gorak.us/ios/privacy)")
            .underline() +
            Text(" and ") +
            Text("[Terms of Use](https://zac.gorak.us/ios/terms)")
            .underline() +
            Text(".")
    }

    private func restore() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.restore()
            if !model.owns(group) {
                presentMessage("No active purchases were found for this data feed.")
            }
        } catch {
            presentMessage(error.localizedDescription)
        }
    }

    private func buy(_ product: Product) async {
        isWorking = true
        defer { isWorking = false }
        do {
            if try await model.purchase(product) == .pending {
                presentMessage("Your purchase is pending approval.")
            }
        } catch {
            presentMessage(error.localizedDescription)
        }
    }

    private func presentMessage(_ text: String) {
        message = text
        showMessage = true
    }
}

struct LockedCellView_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            Group {
                PurchaseCellView(group: .whois, sectionModel: WhoisXmlDnsSectionModel())
            }
            Group {
                PurchaseCellView(group: .webRisk, sectionModel: GoogleWebRiskSectionModel())
            }
            Group {
                PurchaseCellView(group: .whois, sectionModel: WhoisXmlDnsSectionModel())
            }.preferredColorScheme(.dark)
        }.environmentObject(NavigationSplitTabModel(root: ScreenId.host, screens: [.host, .settings]))
    }
}
