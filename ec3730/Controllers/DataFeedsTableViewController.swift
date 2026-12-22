import Combine
import StoreKit
import UIKit

class PurchaseTableViewController: UITableViewController {
    let store = StoreKitModel.shared
    private var storeChanges: AnyCancellable?

    var purchaseGroup: PurchaseGroup? { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Restore", style: .plain, target: self, action: #selector(restore))
        storeChanges = store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.reloadStore() }
        reloadStore()
    }

    func reloadStore() {
        navigationItem.rightBarButtonItem?.isEnabled = !store.isProcessing
        tableView.reloadData()
    }

    @objc private func restore() {
        Task {
            do {
                if let message = try await restorePurchases() {
                    alert(with: message)
                }
            } catch {
                alert(with: error)
            }
        }
    }

    func restorePurchases() async throws -> String? {
        try await store.restore()
        if let purchaseGroup {
            return store.owns(purchaseGroup) ? nil : "No active purchases were found for this data feed."
        }
        return store.purchasedIdentifiers.isEmpty ? "No active purchases were found." : nil
    }

    func buy(_ product: Product) {
        Task {
            do {
                if try await store.purchase(product) == .pending {
                    alert(with: "Your purchase is pending approval.")
                }
            } catch {
                alert(with: error)
            }
        }
    }
}

final class DataFeedsTableViewController: PurchaseTableViewController {
    private let feeds: [(feed: DataFeedPurchaseProtocol, description: String)] = [
        (WhoisXml.current, "Look up WHOIS records, DNS, reputation, contacts, geolocation, and website categories."),
        (GoogleWebRisk.current, "Check URLs for security threats."),
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Data Feeds"
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 150
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadStore()
    }

    override func numberOfSections(in _: UITableView) -> Int { 2 }

    override func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? feeds.count : 1
    }

    override func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 1 ? String(localized: "Free Data Feeds") : nil
    }

    override func tableView(_: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 1 {
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            cell.textLabel?.text = PhishTank.current.name
            cell.detailTextLabel?.text = String(localized: "Check URLs for phishing. Optional API key; keyless requests have lower limits.")
            cell.detailTextLabel?.numberOfLines = 0
            cell.accessoryType = .disclosureIndicator
            return cell
        }
        let (feed, description) = feeds[indexPath.row]
        return DataFeedCell(feed: feed, description: description, store: store) { [weak self] product in
            self?.buy(product)
        }
    }

    override func tableView(_: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard section == 0 else { return nil }
        let footer = IAPFooterView()
        footer.label.delegate = self
        return footer
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 1 {
            present(DataFeedUserApiKeyController(subscriber: PhishTank.current), animated: true)
            return
        }
        let controller = DataFeedSubscriptionTableViewController(subscriber: feeds[indexPath.row].feed)
        navigationController?.pushViewController(controller, animated: true)
    }
}

extension PurchaseTableViewController: UITextViewDelegate {
    func textView(_: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case let .link(url) = textItem.content else { return defaultAction }
        return UIAction { [weak self] _ in self?.open(url, title: "") }
    }
}
