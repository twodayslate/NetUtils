import StoreKit
import SwiftUI
import UIKit

final class DataFeedSubscriptionTableViewController: PurchaseTableViewController {
    private enum Section {
        case balance, packs([Product]), subscriptions([Product]), unavailable, migration, manage
        case usage(DataFeedPurchaseProtocol), apiKey(DataFeedPurchaseProtocol)
    }

    private let subscriber: DataFeedPurchaseProtocol?
    private let lookupCost: Int
    private let onPurchase: (() -> Void)?
    private var sections = [Section]()
    override var purchaseGroup: PurchaseGroup? { .credits }

    init(subscriber: DataFeedPurchaseProtocol? = nil, lookupCost: Int = 0, onPurchase: (() -> Void)? = nil) {
        self.subscriber = subscriber
        self.lookupCost = lookupCost
        self.onPurchase = onPurchase
        super.init(style: .insetGrouped)
        title = "NetUtils Credits"
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didPurchase(_: Product) {
        onPurchase?()
    }

    override func reloadStore() {
        let products = store.products(for: .credits)
        sections = [.balance]
        let packs = products.filter { $0.type == .consumable }
        let subscriptions = products.filter { $0.type == .autoRenewable }
        if !packs.isEmpty { sections.append(.packs(packs)) }
        if !subscriptions.isEmpty { sections.append(.subscriptions(subscriptions)) }
        if products.count < CreditCatalog.activeProductIDs.count { sections.append(.unavailable) }
        let legacyIDs = PurchaseGroup.allProductIDs.subtracting(CreditCatalog.activeProductIDs)
        if legacyIDs.contains(where: { store.purchasedIdentifiers.contains($0) || store.convertedLegacyProducts.contains($0) }) {
            sections.append(.migration)
        }
        sections.append(.manage)
        if let subscriber {
            if subscriber.totalUsage > 0 { sections.append(.usage(subscriber)) }
            sections.append(.apiKey(subscriber))
        }
        super.reloadStore()
    }

    override func numberOfSections(in _: UITableView) -> Int { sections.count }

    override func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sections[section] {
        case let .packs(products), let .subscriptions(products): return products.count
        case .usage: return 1
        default: return 1
        }
    }

    override func tableView(_: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.numberOfLines = 0
        cell.detailTextLabel?.numberOfLines = 0
        switch sections[indexPath.section] {
        case .balance:
            cell.textLabel?.text = store.creditBalance.map { String(localized: "\(max(0, $0).formatted()) credits available") } ?? String(localized: "Credit balance unavailable")
            cell.detailTextLabel?.text = store.creditError ?? store.wallet.message ?? String(localized: "Shared across all paid tools. Credits roll over and do not expire.")
            if let balance = store.creditBalance, balance < 0 {
                cell.detailTextLabel?.text = String(localized: "\((-balance).formatted()) refunded credits were already spent. Future credit grants repay this amount before becoming available.")
            }
            cell.accessibilityIdentifier = "credit-balance"
        case let .packs(products), let .subscriptions(products):
            let product = products[indexPath.row]
            cell.textLabel?.text = product.creditPurchaseTitle
            cell.detailTextLabel?.text = product.creditAllowanceDescription
            if lookupCost > 0, let balance = store.creditBalance, balance < lookupCost,
               let grant = CreditCatalog.pack(for: product.id)?.credits ?? CreditCatalog.subscription(for: product.id)?.creditsPerGrant {
                if balance < lookupCost - grant {
                    cell.detailTextLabel?.text = String(localized: "\(product.creditAllowanceDescription) · Not enough for this lookup")
                } else if product.id == CreditCatalog.packCovering(cost: lookupCost, balance: balance)?.id {
                    cell.detailTextLabel?.text = String(localized: "\(product.creditAllowanceDescription) · Covers this lookup")
                }
            }
            if store.isPurchasePending(product.id) {
                cell.detailTextLabel?.text = String(
                    localized: "Purchase requested. Credits will appear here after approval."
                )
            }
            cell.isUserInteractionEnabled = store.canPurchase(product)
            if store.purchasedIdentifiers.contains(product.id) { cell.accessoryType = .checkmark }
            cell.accessibilityIdentifier = product.id
        case .unavailable:
            cell.textLabel?.text = store.isLoadingProducts ? String(localized: "Loading prices…") : String(localized: "Some prices are unavailable. Tap to retry.")
            cell.isUserInteractionEnabled = !store.isLoadingProducts
        case .migration:
            let amount = CreditCatalog.lifetimeGrants.filter { store.convertedLegacyProducts.contains($0.key) }.values.reduce(0, +)
            if amount > 0 {
                cell.textLabel?.text = String(localized: "Lifetime purchase converted")
                cell.detailTextLabel?.text = String(localized: "Your previous purchase received a one-time grant of \(amount.formatted()) shared credits. Thank you for your support.")
            } else if PurchaseGroup.allCases.contains(where: { store.hasLegacyAccessAwaitingConversion($0) }) {
                cell.textLabel?.text = String(localized: "Converting your existing purchase")
                cell.detailTextLabel?.text = String(localized: "Your existing access remains available until the credit grant is saved. Restore purchases to retry conversion when credit storage is available. You don’t need to buy your previous purchase again.")
            } else {
                cell.textLabel?.text = String(localized: "Existing subscription converted")
                cell.detailTextLabel?.text = String(localized: "Your existing price and paid period are honored. Monthly grants roll over after cancellation. Manage your old plan before starting a new subscription.")
            }
            cell.selectionStyle = .none
        case .manage:
            cell.textLabel?.text = String(localized: "Manage subscriptions")
            cell.accessoryType = .disclosureIndicator
        case let .usage(subscriber): return usageCell(row: indexPath.row, subscriber: subscriber)
        case let .apiKey(subscriber):
            cell.textLabel?.text = String(localized: "API Key")
            cell.detailTextLabel?.text = subscriber.userKey == nil ? String(localized: "Hosted lookups use NetUtils credits") : String(localized: "Your API key · No NetUtils credit charge")
            cell.accessoryType = .disclosureIndicator
        }
        return cell
    }

    private func usageCell(row _: Int, subscriber _: DataFeedPurchaseProtocol) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = String(localized: "View Usage")
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch sections[section] {
        case .balance where lookupCost > 0:
            return String(localized: "Lookup estimate · Up to \(lookupCost.formatted()) credits")
        case .packs: return String(localized: "Credit Packs")
        case .subscriptions: return String(localized: "Credit Subscriptions")
        case .usage: return String(localized: "Tool Usage")
        default: return nil
        }
    }

    override func tableView(_: UITableView, titleForFooterInSection section: Int) -> String? {
        switch sections[section] {
        case .balance: return String(localized: "iCloud and an internet connection are required for credit purchases and hosted lookups. Successful empty results are charged. Cached results, failed lookups, and personal API keys use no NetUtils credits.")
        case .packs: return String(localized: "Credit packs can be purchased repeatedly. Credits do not expire.")
        default: return nil
        }
    }

    override func tableView(_: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard case .subscriptions = sections[section] else { return nil }
        let footer = IAPFooterView()
        let text = NSMutableAttributedString(string: String(localized: "Weekly and monthly plans grant credits on purchase and renewal. Annual plans grant credits each month during the paid year. All granted credits remain available after cancellation.") + "\n\n", attributes: [.foregroundColor: UIColor.secondaryLabel])
        text.append(IAPFooterView.legaleeze(color: .secondaryLabel))
        text.addAttribute(.font, value: UIFont.preferredFont(forTextStyle: .footnote), range: NSRange(location: 0, length: text.length))
        footer.label.attributedText = text
        footer.label.adjustsFontForContentSizeCategory = true
        footer.label.delegate = self
        return footer
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch sections[indexPath.section] {
        case let .packs(products), let .subscriptions(products): buy(products[indexPath.row])
        case .balance: Task { await store.refreshEntitlements() }
        case .unavailable: Task { await store.loadProducts() }
        case .manage:
            guard let scene = view.window?.windowScene else { return }
            Task {
                do { try await AppStore.showManageSubscriptions(in: scene) } catch { alert(with: error) }
            }
        case let .apiKey(subscriber):
            let controller = DataFeedUserApiKeyController(subscriber: subscriber)
            controller.userApiDelegate = self
            present(controller, animated: true)
        case .usage:
            navigationController?.pushViewController(UIHostingController(rootView: CreditUsageView()), animated: true)
        case .migration: break
        }
    }
}

extension DataFeedSubscriptionTableViewController: DataFeedUserApiKeyDelegate {
    func didUpdateUserApiKey(_: DataFeed) { reloadStore() }

    func didRemoveUserApiKey(_ feed: DataFeed) {
        guard ScheduledQueryStore.shared.queries.contains(where: { $0.usesCredits(for: feed) }) else { return }
        let alert = UIAlertController(
            title: String(localized: "Scheduled queries may use credits"),
            message: String(localized: "You removed your \(feed.name) API key. Scheduled queries that use this provider can now spend NetUtils credits automatically. Review your scheduled queries to pause them."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}
