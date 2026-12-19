import StoreKit
import UIKit

final class DataFeedSubscriptionTableViewController: PurchaseTableViewController {
    private enum Section {
        case products([Product])
        case unavailable
        case usage
        case apiKey
    }

    private let subscriber: DataFeedPurchaseProtocol
    private var sections = [Section]()

    init(subscriber: DataFeedPurchaseProtocol) {
        self.subscriber = subscriber
        super.init(style: .insetGrouped)
        title = subscriber.name
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func reloadStore() {
        let products = store.products(for: subscriber.purchaseGroup)
        let subscriptions = products.filter { $0.type == .autoRenewable }
        let oneTime = products.filter { $0.type == .nonConsumable }

        sections = []
        if !subscriptions.isEmpty {
            sections.append(.products(subscriptions))
        }
        if !oneTime.isEmpty {
            sections.append(.products(oneTime))
        }
        if products.count < subscriber.purchaseGroup.productIDs.count, !subscriber.paid {
            sections.append(.unavailable)
        }
        if subscriber.totalUsage > 0 {
            sections.append(.usage)
        }
        sections.append(.apiKey)
        super.reloadStore()
    }

    override func numberOfSections(in _: UITableView) -> Int {
        sections.count
    }

    override func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sections[section] {
        case let .products(products): return products.count
        case .usage: return 5
        case .apiKey, .unavailable: return 1
        }
    }

    override func tableView(_: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        switch sections[indexPath.section] {
        case let .products(products):
            let product = products[indexPath.row]
            cell.textLabel?.text = product.purchaseOption
            if store.purchasedIdentifiers.contains(product.id) {
                cell.accessoryType = .checkmark
            }
            if !subscriber.paid {
                cell.detailTextLabel?.text = product.displayPrice
            }
            cell.isUserInteractionEnabled = !subscriber.paid && !store.isProcessing && store.hasCheckedEntitlements
        case .unavailable:
            cell.textLabel?.text = store.isLoadingProducts ? "Loading prices…" : "Prices unavailable. Try again"
            cell.isUserInteractionEnabled = !store.isLoadingProducts
        case .usage:
            return usageCell(row: indexPath.row)
        case .apiKey:
            cell.textLabel?.text = "API Key"
            cell.accessoryType = .disclosureIndicator
            cell.detailTextLabel?.text = subscriber.userKey == nil ? "Default" : "User Provided"
        }
        return cell
    }

    private func usageCell(row: Int) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: "usage")
        cell.selectionStyle = .none
        switch row {
        case 0:
            cell.textLabel?.text = "Past Day"
            cell.detailTextLabel?.text = "\(subscriber.usageToday)"
        case 1:
            cell.textLabel?.text = "Past Month"
            cell.detailTextLabel?.text = "\(subscriber.usageThisMonth)"
        case 2:
            cell.textLabel?.text = "Past Year"
            cell.detailTextLabel?.text = "\(subscriber.usageThisYear)"
        case 3:
            cell.textLabel?.text = "Total"
            cell.detailTextLabel?.text = "\(subscriber.totalUsage)"
        default:
            let center = CenterTextTableViewCell()
            center.centerLabel.text = "Clear"
            center.centerLabel.textColor = tableView.tintColor
            return center
        }
        return cell
    }

    override func tableView(_: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard case let .products(products) = sections[section] else { return nil }

        if products.contains(where: { store.purchasedIdentifiers.contains($0.id) }) {
            let thankYou = UILabel()
            thankYou.text = "Thank you for your support!"
            thankYou.textAlignment = .center
            thankYou.textColor = .systemGray
            return thankYou
        }

        if products.first?.subscription != nil, !subscriber.paid {
            let footer = IAPFooterView()
            footer.label.delegate = self
            return footer
        }
        return nil
    }

    override func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        if case .usage = sections[section] { return "Usage" }
        return nil
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch sections[indexPath.section] {
        case let .products(products):
            guard !subscriber.paid else { return }
            buy(products[indexPath.row])
        case .unavailable:
            Task { await store.loadProducts() }
        case .apiKey:
            let controller = DataFeedUserApiKeyController(subscriber: subscriber)
            controller.userApiDelegate = self
            present(controller, animated: true)
        case .usage:
            guard indexPath.row == 4 else { return }
            subscriber.clearUsage { [weak self] in
                DispatchQueue.main.async { self?.reloadStore() }
            }
        }
    }
}

extension DataFeedSubscriptionTableViewController: UITextViewDelegate {
    func textView(_: UITextView, shouldInteractWith URL: URL, in _: NSRange, interaction _: UITextItemInteraction) -> Bool {
        open(URL, title: "")
        return false
    }
}

extension DataFeedSubscriptionTableViewController: DataFeedUserApiKeyDelegate {
    func didUpdateUserApiKey(_: DataFeed) {
        reloadStore()
    }
}
