import StoreKit
import UIKit

final class DataFeedSubscriptionTableViewController: PurchaseTableViewController {
    private enum Section {
        case balance, packs([Product]), subscriptions([Product]), unavailable, migration, manage
        case usage(DataFeedPurchaseProtocol), apiKey(DataFeedPurchaseProtocol)
    }

    private let subscriber: DataFeedPurchaseProtocol?
    private var sections = [Section]()
    override var purchaseGroup: PurchaseGroup? { .credits }

    init(subscriber: DataFeedPurchaseProtocol? = nil) {
        self.subscriber = subscriber
        super.init(style: .insetGrouped)
        title = "NetUtils Credits"
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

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
        case .usage: return 5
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
            cell.isUserInteractionEnabled = !store.isProcessing && store.hasCheckedEntitlements && store.wallet.accountToken != nil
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
                cell.detailTextLabel?.text = String(localized: "Your existing access remains available until the credit grant is saved. Sign in to iCloud and restore purchases to complete conversion.")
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

    private func usageCell(row: Int, subscriber: DataFeedPurchaseProtocol) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        let labels = [String(localized: "Past Day"), String(localized: "Past Month"), String(localized: "Past Year"), String(localized: "Total")]
        if row < 4 {
            cell.textLabel?.text = labels[row]
            cell.detailTextLabel?.text = [subscriber.usageToday, subscriber.usageThisMonth, subscriber.usageThisYear, subscriber.totalUsage][row].formatted()
            cell.selectionStyle = .none
        } else {
            cell.textLabel?.text = String(localized: "Clear")
            cell.textLabel?.textColor = tableView.tintColor
        }
        return cell
    }

    override func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch sections[section] {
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
        case let .usage(subscriber):
            guard indexPath.row == 4 else { return }
            subscriber.clearUsage { [weak self] in DispatchQueue.main.async { self?.reloadStore() } }
        case .migration: break
        }
    }
}

extension DataFeedSubscriptionTableViewController: DataFeedUserApiKeyDelegate {
    func didUpdateUserApiKey(_: DataFeed) { reloadStore() }
}
