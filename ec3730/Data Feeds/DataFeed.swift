//
//  DataFeed.swift
//  ec3730
//
//  Created by Zachary Gorak on 9/26/19.
//  Copyright © 2019 Zachary Gorak. All rights reserved.
//

import Foundation
import KeychainAccess

protocol DataFeedSingleton: DataFeed {
    static var current: Self { get }
    static var session: URLSession { get }
}

protocol DataFeed: AnyObject {
    var name: String { get }
    var userKey: String? { get set }

    var webpage: URL { get }

    typealias Endpoints = DataFeedEndpoint
}

extension DataFeed {
    // Keep fixture keys in the feed instance, away from the user's synced Keychain.
    private var apiKeyStore: Keychain? {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("UI-Testing") || NSClassFromString("XCTestCase") != nil {
                return nil
            }
        #endif
        return Keychain().synchronizable(true)
    }

    var storedAPIKey: String? {
        get { try? apiKeyStore?.get(UserDefaults.NetUtils.Keys.keyFor(dataFeed: self)) }
        set {
            let name = UserDefaults.NetUtils.Keys.keyFor(dataFeed: self)
            if let newValue {
                try? apiKeyStore?.set(newValue, key: name)
            } else {
                try? apiKeyStore?.remove(name)
            }
        }
    }
}
