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

        let locationPermission = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            .alerts.buttons["Allow While Using App"]
        if locationPermission.waitForExistence(timeout: 5) {
            locationPermission.tap()
        }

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

    func testNativeTabNavigation() {
        XCTAssertTrue(app.buttons["Host"].firstMatch.waitForExistence(timeout: 5))

        let sidebarToggle = app.buttons["ToggleSideBar"]
        if sidebarToggle.exists {
            sidebarToggle.tap()
        }

        let screens = [
            ("Host", "Host Information"),
            ("Connectivity", "Interfaces"),
            ("Ping", "Ping"),
            ("Device", "Device"),
            ("View Source", "View Source"),
            ("Settings", "Settings"),
        ]
        for (tab, title) in screens {
            openVC(tab)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
        }
        XCTAssertFalse(app.navigationBars["Navigation"].exists)
    }

    func testSettingsNavigation() {
        openVC("Settings")
        app.cells.containing(.staticText, identifier: "Section Order").firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Section Order"].waitForExistence(timeout: 5))
        app.navigationBars["Section Order"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    func testRestoresSelectedTab() {
        openVC("Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()

        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    func testOverflowNavigationHasOneBar() throws {
        guard app.tabBars.buttons["More"].exists else {
            throw XCTSkip("This test requires the native More tab.")
        }

        openVC("Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).count, 1)

        app.cells.containing(.staticText, identifier: "Section Order").firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Section Order"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).count, 1)
        let backButtons = app.buttons.matching(identifier: "BackButton").allElementsBoundByIndex
        XCTAssertEqual(backButtons.filter(\.isHittable).count, 1)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Single bar overflow navigation"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.navigationBars["Section Order"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))

        app.tabBars.buttons["More"].tap()
        let source = app.tables.cells.containing(.staticText, identifier: "View Source").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertTrue(source.isHittable)
        XCTAssertTrue(app.navigationBars["More"].staticTexts["More"].isHittable)
        source.tap()
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).count, 1)
    }

    func testReopensOverflowTabAfterNestedNavigation() throws {
        guard app.tabBars.buttons["More"].exists else {
            throw XCTSkip("This test requires the native More tab.")
        }

        openVC("Settings")
        app.cells.containing(.staticText, identifier: "Section Order").firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Section Order"].waitForExistence(timeout: 5))

        openVC("Host")
        XCTAssertTrue(app.navigationBars["Host Information"].waitForExistence(timeout: 5))

        openVC("Settings")
        XCTAssertTrue(app.navigationBars["Section Order"].waitForExistence(timeout: 5))

        openVC("View Source")
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
    }

    private func openVC(_ key: String) {
        let updateAlert = app.alerts["Update Available!"]
        if updateAlert.exists {
            updateAlert.buttons["Okay"].tap()
        }

        let tab = app.tabBars.buttons[key]
        if tab.exists {
            tab.tap()
            return
        }

        if !app.tabBars.firstMatch.exists {
            let sidebarToggle = app.buttons["ToggleSideBar"]
            if sidebarToggle.exists {
                sidebarToggle.tap()
            }
            let sidebarItem = app.collectionViews.cells[key].firstMatch
            if sidebarItem.exists {
                sidebarItem.tap()
                return
            }

            let button = app.buttons[key].firstMatch
            for direction in ["Next Page", "Previous Page"] where !button.isHittable {
                let page = app.buttons[direction].firstMatch
                if page.exists {
                    page.tap()
                }
            }
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
            return
        }

        let more = app.tabBars.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()

        let option = app.tables.cells.containing(.staticText, identifier: key).firstMatch
        // More can restore a nested destination instead of its list.
        for _ in 0 ..< 2 where !option.isHittable {
            more.tap()
        }
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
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
