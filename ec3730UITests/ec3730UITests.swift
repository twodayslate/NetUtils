//
//  ec3730UITests.swift
//  ec3730UITests
//
//  Created by Zachary Gorak on 8/22/18.
//  Copyright © 2018 Zachary Gorak. All rights reserved.
//

import XCTest

class EC3730UITests: XCTestCase {
    var app: XCUIApplication!

    private var tabButtons: XCUIElementQuery {
        app.tabBars.buttons
    }

    override func setUp() {
        super.setUp()

        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false
        // UI tests must launch the application that they test. Doing this in setup will make sure it happens for each test method.
        app = XCUIApplication()
        app.launchArguments += ["UI-Testing"]
        setupSnapshot(app)
        app.launch()

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    func testSnapshots() {
        openVC("Host")
        app.buttons["Lookup"].tap()
        sleep(1)
        snapshot("Host")

        openVC("Device")
        snapshot("Device")

        openVC("Ping")
        app.buttons["ping"].tap()
        sleep(1)
        snapshot("Ping")

        openVC("Connectivity")
        snapshot("Connectivity")

        openVC("View Source")
        sleep(2)
        snapshot("ViewSource")
    }

    func testDefaultPagesAndHiddenNavigation() {
        let tabs = tabButtons
        for title in ["Host", "Connectivity", "Ping", "Device", "Pages"] {
            XCTAssertTrue(tabs[title].firstMatch.waitForExistence(timeout: 5))
        }
        XCTAssertFalse(tabs["More"].exists)
        XCTAssertFalse(tabs["View Source"].exists)
        XCTAssertFalse(tabs["Settings"].exists)

        tabs["Pages"].firstMatch.tap()
        for page in ["host", "connectivity", "ping", "device", "viewSource"] {
            XCTAssertTrue(app.buttons["launch-page-\(page)"].waitForExistence(timeout: 5))
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Pages"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["launch-page-viewSource"].tap()
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
        tabs["Host"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Host Information"].waitForExistence(timeout: 5))
        tabs["Pages"].firstMatch.tap()
        app.buttons["launch-page-viewSource"].tap()
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
        app.navigationBars["View Source"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["launch-page-host"].waitForExistence(timeout: 5))
        app.buttons["launch-page-host"].tap()
        XCTAssertTrue(app.navigationBars["Host Information"].waitForExistence(timeout: 5))
    }

    func testPageVisibilityPersists() {
        let tabs = tabButtons
        tabs["Pages"].firstMatch.tap()
        app.buttons["pages-toolbar-settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        attachScreenshot("Settings")
        openPageSettings("device")
        togglePage("device")
        XCTAssertEqual(app.switches["show-page-device"].value as? String, "0")
        backToSettings()
        openPageSettings("viewSource")
        togglePage("viewSource")
        XCTAssertEqual(app.switches["show-page-viewSource"].value as? String, "1")

        XCTAssertFalse(tabs["Device"].exists)
        XCTAssertTrue(tabs["View Source"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(tabs["More"].exists)

        attachScreenshot("View Source settings")

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        XCTAssertTrue(tabs["Pages"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(tabs["View Source"].firstMatch.exists)
        XCTAssertFalse(tabs["Device"].exists)
        XCTAssertFalse(tabs["More"].exists)
    }

    func testHiddenPagesRemainReachableFromSettings() {
        let tabs = tabButtons
        tabs["Pages"].firstMatch.tap()
        app.buttons["pages-toolbar-settings"].tap()
        openPageSettings("pages")
        XCTAssertFalse(app.switches["show-page-pages"].isEnabled)
        backToSettings()
        openPageSettings("settings")
        togglePage("settings")
        XCTAssertEqual(app.switches["show-page-settings"].value as? String, "1")
        backToSettings()
        openPageSettings("pages")
        togglePage("pages")
        XCTAssertTrue(app.switches["show-page-pages"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["show-page-pages"].value as? String, "0")
        backToSettings()
        app.buttons["close-pages-settings"].tap()

        XCTAssertTrue(tabs["Settings"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(tabs["Pages"].exists)
        XCTAssertFalse(tabs["More"].exists)
        let launcher = app.buttons["settings-pages-launcher"]
        XCTAssertTrue(launcher.waitForExistence(timeout: 5))
        launcher.tap()
        app.buttons["launch-page-viewSource"].tap()
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
        tabs["Host"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Host Information"].waitForExistence(timeout: 5))

        tabs["Settings"].firstMatch.tap()
        openPageSettings("pages")
        XCTAssertTrue(app.switches["show-page-pages"].waitForExistence(timeout: 5))
        togglePage("pages")
        XCTAssertEqual(app.switches["show-page-pages"].value as? String, "1")
        backToSettings()
        openPageSettings("host")
        XCTAssertTrue(app.buttons["Section Order"].exists)
    }

    func testSettingsPageLinksAndOrderPersist() {
        tabButtons["Pages"].firstMatch.tap()
        app.buttons["pages-toolbar-settings"].tap()
        for page in ["host", "connectivity", "ping", "device", "viewSource", "pages", "settings"] {
            XCTAssertTrue(app.buttons["\(page)-settings-link"].waitForExistence(timeout: 5))
        }
        app.buttons["edit-page-order"].tap()
        XCTAssertTrue(app.staticTexts["Tab Order"].exists)
        attachScreenshot("Settings tab order")
        let host = app.cells.containing(.button, identifier: "host-settings-link").firstMatch
        let ping = app.cells.containing(.button, identifier: "ping-settings-link").firstMatch
        XCTAssertTrue(host.exists)
        XCTAssertTrue(ping.exists)
        host.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
            .press(forDuration: 0.5, thenDragTo: ping.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.95)))
        app.buttons["edit-page-order"].tap()
        XCTAssertLessThan(app.buttons["ping-settings-link"].frame.minY, app.buttons["host-settings-link"].frame.minY)
        app.buttons["close-pages-settings"].tap()
        let tabs = tabButtons
        XCTAssertLessThan(tabs["Ping"].firstMatch.frame.minX, tabs["Host"].firstMatch.frame.minX)

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        XCTAssertTrue(tabs["Host"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertLessThan(tabs["Ping"].firstMatch.frame.minX, tabs["Host"].firstMatch.frame.minX)
        tabs["Pages"].firstMatch.tap()
        app.buttons["pages-toolbar-settings"].tap()
        XCTAssertLessThan(app.buttons["ping-settings-link"].frame.minY, app.buttons["host-settings-link"].frame.minY)
    }

    func testMoreReorderingPersistsWithoutLeavingEditor() throws {
        try XCTSkipIf(app.windows.firstMatch.frame.width >= 600, "Exercises the compact More editor")
        openMoreEditor()
        let host = app.cells.containing(.staticText, identifier: "Remove, Host").firstMatch
        let ping = app.cells.containing(.staticText, identifier: "Remove, Ping").firstMatch
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        XCTAssertTrue(ping.exists)
        host.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
            .press(forDuration: 0.5, thenDragTo: ping.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.95)))
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(app.navigationBars["More"].buttons["Done"].waitForExistence(timeout: 5))
        XCTAssertLessThan(ping.frame.minY, host.frame.minY)
        attachScreenshot("More editor after reordering")
        app.navigationBars["More"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        XCTAssertTrue(tabButtons["Host"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertLessThan(tabButtons["Ping"].firstMatch.frame.minX, tabButtons["Host"].firstMatch.frame.minX)
    }

    func testRemovingOverflowKeepsEditorUntilDone() throws {
        try XCTSkipIf(app.windows.firstMatch.frame.width >= 600, "Exercises the compact More editor")
        openMoreEditor()
        let settings = app.cells.containing(.staticText, identifier: "Remove, Settings").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).tap()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(app.navigationBars["More"].buttons["Done"].waitForExistence(timeout: 5))
        XCTAssertFalse(tabButtons["More"].exists)
        attachScreenshot("More editor after removing overflow")
        app.navigationBars["More"].buttons["Done"].tap()
        XCTAssertTrue(app.buttons["launch-page-host"].waitForExistence(timeout: 5))
        XCTAssertFalse(tabButtons["More"].exists)
        XCTAssertTrue(tabButtons["Pages"].firstMatch.exists)
    }

    func testRegularNavigationPreservesOrderWithoutMore() throws {
        try XCTSkipIf(app.windows.firstMatch.frame.width < 600, "Exercises regular-width navigation")
        let sidebarPages = app.cells.containing(.button, identifier: "Pages").buttons.matching(identifier: "Pages")
        let pages = try XCTUnwrap(sidebarPages.allElementsBoundByIndex.first { $0.isHittable })
        pages.tap()
        app.buttons["pages-toolbar-settings"].tap()
        openPageSettings("viewSource")
        togglePage("viewSource")
        app.navigationBars["View Source"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["host-settings-link"].waitForExistence(timeout: 5))
        app.buttons["edit-page-order"].tap()
        XCTAssertFalse(app.staticTexts["More"].exists)
        XCTAssertTrue(app.staticTexts["Show up to 8 tabs to keep More out of the tab bar."].exists)
        attachScreenshot("iPad Settings without overflow")
        app.buttons["close-pages-settings"].tap()

        let device = app.cells.containing(.button, identifier: "Device").buttons["Device"].firstMatch
        let source = app.cells.containing(.button, identifier: "View Source").buttons["View Source"].firstMatch
        XCTAssertTrue(device.waitForExistence(timeout: 5))
        XCTAssertLessThan(device.frame.minY, source.frame.minY)
        XCTAssertLessThan(source.frame.minY, pages.frame.minY)
        attachScreenshot("iPad sidebar follows saved order")

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        XCTAssertTrue(device.waitForExistence(timeout: 5))
        XCTAssertLessThan(device.frame.minY, source.frame.minY)
        XCTAssertLessThan(source.frame.minY, pages.frame.minY)
    }

    private func openMoreEditor() {
        tabButtons["Pages"].firstMatch.tap()
        app.buttons["pages-toolbar-settings"].tap()
        openPageSettings("settings")
        togglePage("settings")
        backToSettings()
        app.buttons["close-pages-settings"].tap()
        tabButtons["More"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        app.navigationBars["More"].buttons["Edit"].tap()
    }

    private func openPageSettings(_ page: String) {
        let link = app.buttons["\(page)-settings-link"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        XCTAssertTrue(app.switches["show-page-\(page)"].waitForExistence(timeout: 5))
    }

    private func backToSettings() {
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["host-settings-link"].waitForExistence(timeout: 5))
    }

    private func attachScreenshot(_ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func togglePage(_ page: String) {
        let toggle = app.switches["show-page-\(page)"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    }

    private func openVC(_ key: String) {
        // First we try the tab bar
        let scrollViewsQuery = app.scrollViews
        let elementsQuery = scrollViewsQuery.otherElements
        let hostButton = elementsQuery.buttons[key]

        if hostButton.exists, hostButton.isHittable {
            hostButton.tap()
            return
        }

        // Hidden pages open from Pages; customized layouts can still overflow into More.
        let pagesButton = app.scrollViews.otherElements.buttons["Pages"].firstMatch
        if pagesButton.exists, pagesButton.isHittable {
            pagesButton.tap()
            let page = app.buttons[key].firstMatch
            if page.exists, page.isHittable {
                page.tap()
                return
            }
        }

        let moreButton = app.scrollViews.otherElements.buttons["More"].firstMatch
        if moreButton.exists, moreButton.isHittable {
            moreButton.tap()
        }

        let tablesQuery = app.tables
        let button = tablesQuery.buttons[key]
        if button.exists, button.isHittable {
            button.tap()
            return
        }

        // lastly we try the sidebar
        let sidebarButton = app.tables.buttons[key]
        XCTAssert(sidebarButton.exists)
        sidebarButton.tap()
    }
}

extension XCUIElement {
    /// https://stackoverflow.com/questions/32646539/scroll-until-element-is-visible-ios-ui-automation-with-xcode7
    func isVisible() -> Bool {
        if !exists || !isHittable || frame.isEmpty {
            return false
        }

        return XCUIApplication().windows.element(boundBy: 0).frame.contains(frame)
    }
}

extension XCTestCase {
    /// https://stackoverflow.com/questions/32646539/scroll-until-element-is-visible-ios-ui-automation-with-xcode7
    func scrollToElement(_ element: XCUIElement) {
        while !element.isVisible() {
            let app = XCUIApplication()
            let startCoord = app.tables.element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let endCoord = startCoord.withOffset(CGVector(dx: 0.0, dy: -262))
            startCoord.press(forDuration: 0.01, thenDragTo: endCoord)
        }
    }
}
