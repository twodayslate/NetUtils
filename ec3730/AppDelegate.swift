//
//  AppDelegate.swift
//  ec3730
//
//  Created by Zachary Gorak on 8/22/18.
//  Copyright © 2018 Zachary Gorak. All rights reserved.
//

import CloudKit
import CoreData
import SimpleCommon
import SKVersion
import SwiftUI
import UIKit
import UserNotifications
import Version

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    let services = WhoisXml.current.services + GoogleWebRisk.current.services

    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if DEBUG
            // Hosted tests need to configure their local StoreKit session before the first request.
            if NSClassFromString("XCTestCase") != nil {
                return true
            }

            // https://docs.fastlane.tools/actions/snapshot/#speed-up-snapshots
            if ProcessInfo().arguments.contains("SKIP_ANIMATIONS") {
                UIView.setAnimationsEnabled(false)
            }

            handleUITests()
            HostScrollReproduction.configureIfRequested()
            if HostScrollReproduction.isEnabled { return true }
        #endif

        StoreKitModel.shared.start()
        if ScheduledQueryStore.storageURL != nil { LocalQueryScheduler.register() }
        UNUserNotificationCenter.current().delegate = ScheduledQueryNotifications.shared

        SimpleAppIcon.allIcons.insert(.dark)
        SimpleAppIcon.allIcons.insert(.light)
        SimpleAppIcon.allIcons.insert(.legacy)

        UIDevice.current.isBatteryMonitoringEnabled = true

        return true
    }

    func handleUITests() {
        if ProcessInfo.processInfo.arguments.contains("UI-Testing") {
            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
            UserDefaults.standard.dictionaryRepresentation().keys.forEach(UserDefaults.standard.removeObject(forKey:))
            UserDefaults.standard.synchronize()
        }
    }

    /// Hop to the main queue before touching the lazy initializer. Initializing
    /// on a worker while configuring viewContext can wait for the main queue,
    /// which may itself be waiting for this same store in a DNS callback.
    static var persistantStore: NSPersistentCloudKitContainer? {
        get {
            if Thread.isMainThread { return usageStore }
            return DispatchQueue.main.sync { usageStore }
        }
        set {
            if Thread.isMainThread { usageStore = newValue } else {
                DispatchQueue.main.sync { usageStore = newValue }
            }
        }
    }

    private static var usageStore: NSPersistentCloudKitContainer? = {
        let container = NSPersistentCloudKitContainer(name: "NetUtilsCoreData")
        container.configureUITestStorageIfRequested()
        for persistentStoreDescription in container.persistentStoreDescriptions {
            persistentStoreDescription.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            persistentStoreDescription.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        }
        container.viewContext.automaticallyMergesChangesFromParent = true
        container.loadPersistentStores { _, error in
            guard error == nil else {
                return
            }
        }
        return container
    }()
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo _: UISceneSession, options _: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.backgroundColor = .black
        #if DEBUG
            // Keep a foreground scene for StoreKit, but let hosted tests configure
            // their own catalog before any app views or update dialogs can run.
            if NSClassFromString("XCTestCase") != nil {
                window.rootViewController = UIViewController()
                self.window = window
                window.makeKeyAndVisible()
                return
            }
        #endif
        window.rootViewController = UIHostingController(rootView: ContentView())
        self.window = window
        window.makeKeyAndVisible()

        Bundle.main.storeVersion?.update { canUpdate, version, error in
            guard error == nil else {
                print("An error has occured! \(error!.localizedDescription)")
                return
            }

            guard let version = version else {
                print("Unable to get new version")
                return
            }

            if canUpdate {
                DispatchQueue.main.async {
                    self.window?.rootViewController?.showError("Update Available!", message: "An update to \(String(describing: version)) is available in the App Store")
                }
            }
        }
    }

    func sceneDidBecomeActive(_: UIScene) {
        #if DEBUG
            guard NSClassFromString("XCTestCase") == nil else { return }
        #endif
        ScheduledQueryStore.shared.setActive(true)
        guard StoreKitModel.shared.hasCheckedEntitlements else { return }
        Task {
            await StoreKitModel.shared.refreshEntitlements()
        }
    }

    func sceneDidEnterBackground(_: UIScene) {
        #if DEBUG
            guard NSClassFromString("XCTestCase") == nil else { return }
        #endif
        ScheduledQueryStore.shared.setActive(false)
    }
}
