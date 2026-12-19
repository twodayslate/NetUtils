import StoreKit
import UIKit

final class DataFeedCell: UITableViewCell {
    init(feed: DataFeedPurchaseProtocol, description: String, store: StoreKitModel, buy: @escaping (Product) -> Void) {
        super.init(style: .default, reuseIdentifier: nil)
        accessoryType = .disclosureIndicator

        let name = UILabel()
        name.text = feed.name
        name.setContentCompressionResistancePriority(.required, for: .vertical)
        name.font = .preferredFont(forTextStyle: .headline)
        let heading = UIStackView(arrangedSubviews: [name])
        if feed.owned {
            heading.addArrangedSubview(UIImageView(image: UIImage(systemName: "checkmark")))
        }

        let detail = UILabel()
        detail.numberOfLines = 0
        detail.setContentCompressionResistancePriority(.required, for: .vertical)
        detail.font = .preferredFont(forTextStyle: .body)
        detail.text = description

        let stack = UIStackView(arrangedSubviews: [heading, detail])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        if !feed.paid, let id = feed.purchaseGroup.productIDs.first, let product = store.products[id] {
            let button = UIButton(configuration: .filled(), primaryAction: UIAction(title: product.purchaseTitle) { _ in
                buy(product)
            })
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.isEnabled = store.hasCheckedEntitlements && !store.isProcessing
            stack.addArrangedSubview(button)
        }

        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
