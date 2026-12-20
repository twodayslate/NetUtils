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
        app.buttons["pages-settings-link"].tap()
        togglePage("device")
        XCTAssertEqual(app.switches["show-page-device"].value as? String, "0")
        togglePage("viewSource")
        XCTAssertEqual(app.switches["show-page-viewSource"].value as? String, "1")

        XCTAssertFalse(tabs["Device"].exists)
        XCTAssertTrue(tabs["View Source"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(tabs["More"].exists)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Tab visibility"
        screenshot.lifetime = .keepAlways
        add(screenshot)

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
        app.buttons["pages-settings-link"].tap()
        togglePage("settings")
        XCTAssertEqual(app.switches["show-page-settings"].value as? String, "1")
        XCTAssertTrue(app.switches["show-page-pages"].waitForExistence(timeout: 5))
        togglePage("pages")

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
        app.buttons["pages-settings-link"].tap()
        XCTAssertTrue(app.switches["show-page-pages"].waitForExistence(timeout: 5))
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
