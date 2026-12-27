//
//  DataFeedUserApiKeyTableViewController.swift
//  ec3730
//
//  Created by Zachary Gorak on 10/15/19.
//  Copyright © 2019 Zachary Gorak. All rights reserved.
//

import Foundation
import UIKit

class UserApiKeyFooterView: UITableViewHeaderFooterView {
    let label = UITextView()
    let subscriber: DataFeed

    /// https://developer.apple.com/design/human-interface-guidelines/subscriptions/overview/
    func legaleeze(color _: UIColor = .systemGray) -> NSMutableAttributedString {
        // swiftlint:disable line_length
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = NSTextAlignment.center

        return NSMutableAttributedString(string: "Manage your API key from \(subscriber.name)", attributes: [NSAttributedString.Key.link: subscriber.webpage.absoluteString, NSAttributedString.Key.paragraphStyle: paragraphStyle])
    }

    init(subscriber: DataFeed) {
        self.subscriber = subscriber
        super.init(reuseIdentifier: "UserAPIKeyFooter")

        label.isEditable = false
        label.isScrollEnabled = false
        label.translatesAutoresizingMaskIntoConstraints = false
        label.textAlignment = .center
        label.backgroundColor = .clear

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(label)

        label.attributedText = legaleeze()

        contentView.addSubview(stack)
        contentView.addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "V:|-[scrollview]-|", options: .alignAllCenterY, metrics: nil, views: ["scrollview": stack]))
        contentView.addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "H:|-[scrollview]-|", options: .alignAllCenterY, metrics: nil, views: ["scrollview": stack]))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

class InputTableViewCell: UITableViewCell {
    let input = UITextField()

    init() {
        super.init(style: .default, reuseIdentifier: "input")

        contentView.addSubview(input)
        input.translatesAutoresizingMaskIntoConstraints = false
        selectionStyle = .none
        input.autocorrectionType = .no
        input.clearButtonMode = .whileEditing

        contentView.addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "V:|-[scrollview]-|", options: .alignAllCenterY, metrics: nil, views: ["scrollview": input]))
        contentView.addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "H:|-[scrollview]-|", options: .alignAllCenterY, metrics: nil, views: ["scrollview": input]))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Capture only whether a key existed, never a copy of the key.
@MainActor
struct DataFeedKeyEdit {
    let feed: DataFeed
    private let hadKey: Bool

    init(_ feed: DataFeed) {
        self.feed = feed
        hadKey = feed.userKey != nil
    }

    var removalWarning: String? {
        guard hadKey, feed.userKey == nil,
              ScheduledQueryStore.shared.queries.contains(where: { $0.usesCredits(for: feed) }) else { return nil }
        return String(localized: "You removed your key for \(feed.name). Scheduled queries that use this provider can now spend NetUtils credits automatically. To pause them, open Host → History → Schedules.")
    }
}

protocol DataFeedUserApiKeyDelegate: AnyObject {
    func didUpdateUserApiKey(_ feed: DataFeed)
    func showKeyRemovalWarning(_ message: String)
}

class DataFeedUserApiKeyController: UINavigationController {
    let subscriber: DataFeed
    var userApiDelegate: DataFeedUserApiKeyDelegate? {
        didSet {
            tableController.userApiDelegate = userApiDelegate
        }
    }

    var tableController: DataFeedUserApiKeyTableViewController

    init(subscriber: DataFeed) {
        self.subscriber = subscriber
        tableController = DataFeedUserApiKeyTableViewController(subscriber: subscriber)
        super.init(rootViewController: tableController)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

class DataFeedUserApiKeyTableViewController: UITableViewController, UIAdaptivePresentationControllerDelegate {
    private let edit: DataFeedKeyEdit
    private var subscriber: DataFeed { edit.feed }
    var userApiDelegate: DataFeedUserApiKeyDelegate?

    init(subscriber: DataFeed) {
        edit = DataFeedKeyEdit(subscriber)
        super.init(style: .grouped)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        tableView.keyboardDismissMode = .interactive
        title = subscriber.name

        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Save", style: .prominent, target: self, action: #selector(save(_:)))
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if userApiDelegate != nil { navigationController?.presentationController?.delegate = self }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // A sheet can be dragged away while the field is still first responder.
        // Commit editing before the presenter checks the final key on dismissal.
        view.endEditing(true)
    }

    @objc func save(_: Any?) {
        view.endEditing(true)
        dismiss(animated: true) { self.notifyRemoval() }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        notifyRemoval()
    }

    private func notifyRemoval() {
        guard let userApiDelegate, let warning = edit.removalWarning else { return }
        userApiDelegate.showKeyRemovalWarning(warning)
    }

    override func numberOfSections(in _: UITableView) -> Int {
        1
    }

    override func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
        1
    }

    override func tableView(_: UITableView, cellForRowAt _: IndexPath) -> UITableViewCell {
        let cell = InputTableViewCell()
        cell.input.placeholder = "API Key"
        cell.input.text = subscriber.userKey
        cell.input.addTarget(self, action: #selector(updateKey(_:)), for: .editingDidEnd)
        return cell
    }

    @objc func updateKey(_ sender: UITextField?) {
        guard let keyText = sender?.text?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            subscriber.userKey = nil
            return
        }

        if keyText.isEmpty {
            subscriber.userKey = nil
        } else {
            subscriber.userKey = keyText
        }

        userApiDelegate?.didUpdateUserApiKey(subscriber)
    }

    override func tableView(_: UITableView, viewForFooterInSection _: Int) -> UIView? {
        let footer = UserApiKeyFooterView(subscriber: subscriber)
        footer.label.delegate = self
        return footer
    }
}

extension DataFeedUserApiKeyTableViewController: UITextViewDelegate {
    func textView(_: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case let .link(url) = textItem.content else { return defaultAction }
        return UIAction { [weak self] _ in self?.open(url, title: "") }
    }
}
