//
//  HostViewSectionContent.swift
//  ec3730
//
//  Created by Ahmad Azam on 22/05/2022.
//  Copyright © 2022 Zachary Gorak. All rights reserved.
//

import SwiftUI

struct HostViewSectionContent: View {
    @Environment(\.informationBackground) private var backgroundColor
    @ObservedObject var sectionModel: HostSectionModel
    var canQuery: Bool

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if !canQuery, sectionModel.content.isEmpty, let feed = sectionModel.dataFeed as? DataFeedPurchaseProtocol {
                PurchaseCellView(group: feed.purchaseGroup, sectionModel: sectionModel)
            } else {
                ForEach(sectionModel.content) { row in
                    row
                }
            }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
        .background(backgroundColor)
    }
}
