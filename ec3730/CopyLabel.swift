//
//  CopyLabel.swift
//  ec3730
//
//  Created by Zachary Gorak on 8/12/19.
//  Copyright © 2019 Zachary Gorak. All rights reserved.
//

import Foundation
import UIKit

class CopyLabel: UILabel, UIEditMenuInteractionDelegate {
    private lazy var editMenu = UIEditMenuInteraction(delegate: self)

    @objc func copyAction(_ sender: UIGestureRecognizer) {
        guard sender.state == .began else { return }
        if editMenu.view == nil { addInteraction(editMenu) }
        let configuration = UIEditMenuConfiguration(identifier: nil, sourcePoint: sender.location(in: self))
        editMenu.presentEditMenu(with: configuration)
    }

    func editMenuInteraction(_: UIEditMenuInteraction, menuFor _: UIEditMenuConfiguration, suggestedActions _: [UIMenuElement]) -> UIMenu? {
        let copy = UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            UIPasteboard.general.string = self?.text
        }
        return UIMenu(children: [copy])
    }
}
