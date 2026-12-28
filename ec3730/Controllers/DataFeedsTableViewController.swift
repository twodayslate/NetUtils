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
        guard store.hasPurchaseHistory == false else { return nil }
        return String(localized: "No previous purchases were found.")
    }

    func buy(_ product: Product) {
        Task {
            do {
                switch try await store.purchase(product) {
                case .purchased:
                    didPurchase(product)
                case .pending:
                    if let message = store.pendingMessage(for: product.id) { alert(with: message) }
                case .cancelled:
                    break
                }
            } catch {
                alert(with: error)
            }
        }
    }

    func didPurchase(_: Product) {}
}

final class DataFeedsTableViewController: PurchaseTableViewController {
    private let feeds: [(feed: DataFeedPurchaseProtocol, description: String)] = [
        (WhoisXml.current, "Look up WHOIS records, DNS, reputation, contacts, geolocation, and website categories."),
        (GoogleWebRisk.current, "Check URLs for security threats."),
        (Treg.current, "Check mail security, domain authority, backlinks, and search traffic."),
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

    override func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
        feeds.count
    }

    override func tableView(_: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let (feed, description) = feeds[indexPath.row]
        return DataFeedCell(feed: feed, description: description, store: store) { [weak self] product in
            self?.buy(product)
        }
    }

    override func tableView(_: UITableView, viewForFooterInSection _: Int) -> UIView? {
        let footer = IAPFooterView()
        footer.label.delegate = self
        return footer
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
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
