import XCTest

/// Deterministic host scrolling and card interaction regressions.
final class HostScrollReproductionUITests: XCTestCase {
    func testResultsScrollBehindBottomBars() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UI-Testing", "Host-Scroll-Repro"]
        app.launch()
        let finishOnboarding = app.buttons["host-finish-onboarding"]
        if finishOnboarding.waitForExistence(timeout: 5) { finishOnboarding.tap() }
        let table = app.tables["host-results-list"]
        XCTAssertTrue(table.waitForExistence(timeout: 15))
        let field = app.textFields["URL"]
        XCTAssertLessThanOrEqual(table.frame.minY, app.navigationBars.firstMatch.frame.minY)
        XCTAssertGreaterThan(table.frame.maxY, field.frame.maxY)
        app.buttons["Parse URL"].tap()
        table.swipeUp(velocity: .slow)
        capture(app, name: "Results behind query and tab bars")
        let tabBar = app.tabBars.firstMatch
        if tabBar.exists {
            XCTAssertGreaterThanOrEqual(table.frame.maxY, tabBar.frame.maxY)
        } else {
            // Floating top tabs can expose nested buttons instead of an XCUI TabBar.
            let hostTab = app.buttons["Host"].firstMatch
            let nextTab = app.buttons["Connectivity"].firstMatch
            XCTAssertTrue(hostTab.exists)
            XCTAssertTrue(nextTab.exists)
            let hostFrame = hostTab.frame
            let nextFrame = nextTab.frame
            let indicator = app.otherElements.matching(NSPredicate(format: "label BEGINSWITH %@", "Vertical scroll bar")).firstMatch
            XCTAssertTrue(indicator.exists)
            XCTAssertEqual(indicator.frame.maxX, table.frame.maxX, accuracy: 6)
            let isSidebar = abs(hostFrame.midY - nextFrame.midY) > abs(hostFrame.midX - nextFrame.midX)
            if isSidebar {
                if hostFrame.midX > table.frame.midX {
                    XCTAssertGreaterThan(indicator.frame.midX, hostFrame.maxX,
                                         "The scroll indicator should be to the right of the tab sidebar")
                    XCTAssertLessThanOrEqual(field.frame.maxX, hostFrame.minX)
                } else {
                    XCTAssertGreaterThanOrEqual(field.frame.minX, hostFrame.maxX)
                }
            } else {
                XCTAssertLessThanOrEqual(table.frame.minY, hostFrame.minY)
                XCTAssertLessThanOrEqual(hostFrame.maxY, app.navigationBars.firstMatch.frame.maxY)
                XCTAssertGreaterThanOrEqual(field.frame.minY, hostFrame.maxY)
            }
        }
    }

    func testPlainResultRowCopy() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UI-Testing", "Host-Scroll-Repro"]
        app.launch()
        let finishOnboarding = app.buttons["host-finish-onboarding"]
        if finishOnboarding.waitForExistence(timeout: 5) { finishOnboarding.tap() }
        let header = app.buttons["Parse URL"]
        XCTAssertTrue(header.waitForExistence(timeout: 15))
        header.tap()
        let record = app.tables["host-results-list"].staticTexts["Record 1"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        // A short title must not reserve most of the row after cell reuse.
        XCTAssertLessThan(record.frame.width, record.frame.height * 5)
        record.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Copy"].waitForExistence(timeout: 5))
        app.buttons["Copy"].tap()
        XCTAssertTrue(record.exists)
        capture(app, name: "Native discovery rows after Copy")
    }

    func testExpandedResultsRefreshWhileEditing() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UI-Testing", "Host-Scroll-Repro", "Host-Scroll-All-Cards"]
        app.launch()
        let finishOnboarding = app.buttons["host-finish-onboarding"]
        if finishOnboarding.waitForExistence(timeout: 5) { finishOnboarding.tap() }
        let start = app.staticTexts["host-scroll-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        let field = app.textFields["URL"]
        field.tap()
        field.typeText("example.net")
        let table = app.tables["host-results-list"]
        table.swipeDown(velocity: .fast)
        table.swipeUp(velocity: .fast)
        table.swipeDown(velocity: .fast)
        XCTAssertTrue(start.isHittable)
        capture(app, name: "Expanded results - after editing next lookup")
    }

    func testToolHeaderCopyAndFocus() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UI-Testing", "Host-Scroll-Repro"]
        app.launch()
        let finishOnboarding = app.buttons["host-finish-onboarding"]
        if finishOnboarding.waitForExistence(timeout: 5) { finishOnboarding.tap() }
        let header = app.buttons["Parse URL"]
        XCTAssertTrue(header.waitForExistence(timeout: 15))

        header.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Copy"].isEnabled)
        app.buttons["Copy"].tap()
        header.press(forDuration: 1)
        app.buttons["Focus"].tap()
        let focused = app.navigationBars["Parse URL"]
        XCTAssertTrue(focused.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["google.com"].firstMatch.exists)
        focused.buttons.firstMatch.tap()
        XCTAssertTrue(app.tables["host-results-list"].exists)
    }

    func testCardAndNestedGroupExpansion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UI-Testing", "Host-Scroll-Repro"]
        app.launch()
        let finishOnboarding = app.buttons["host-finish-onboarding"]
        if finishOnboarding.waitForExistence(timeout: 5) { finishOnboarding.tap() }
        XCTAssertTrue(app.buttons["Parse URL"].waitForExistence(timeout: 15))
        app.buttons["Parse URL"].tap()
        let group = app.buttons["Domains List"]
        let firstRecord = app.tables["host-results-list"].staticTexts["Record 1"]
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        XCTAssertTrue(firstRecord.exists)
        group.tap()
        XCTAssertTrue(firstRecord.waitForNonExistence(timeout: 5))
        XCTAssertEqual(group.value as? String, "Collapsed")
        group.tap()
        XCTAssertTrue(firstRecord.waitForExistence(timeout: 5))

        let card = app.buttons["Domains & Subdomains Discovery WhoisXML API"]
        card.tap()
        XCTAssertTrue(group.waitForNonExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        XCTAssertTrue(firstRecord.exists)
    }

    func testAllExpandedCardsToBottomAndBack() {
        executionTimeAllowance = 600
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UI-Testing", "Host-Scroll-Repro", "Host-Scroll-All-Cards"]
        app.launch()
        let finishOnboarding = app.buttons["host-finish-onboarding"]
        if finishOnboarding.waitForExistence(timeout: 5) { finishOnboarding.tap() }
        let start = app.staticTexts["host-scroll-start"]
        let end = app.staticTexts["host-scroll-end"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        let scroll = app.tables["host-results-list"]
        XCTAssertTrue(scroll.exists)
        let queryBar = app.otherElements["host-query-bar"]
        XCTAssertTrue(queryBar.exists)

        for index in 1 ... 120 {
            if end.exists, end.isHittable, end.frame.maxY <= queryBar.frame.minY { break }
            scroll.swipeUp(velocity: .fast)
            XCTAssertEqual(app.state, .runningForeground, "App exited scrolling downward at flick \(index)")
            if index.isMultiple(of: 10) { capture(app, name: "All expanded - downward \(index)") }
        }
        capture(app, name: "All expanded - bottom")
        XCTAssertTrue(end.isHittable, "Did not reach the actual end of all expanded results")
        XCTAssertLessThanOrEqual(end.frame.maxY, queryBar.frame.minY, "Last result remains covered by the query bar")

        for index in 1 ... 120 {
            if start.exists, start.isHittable, start.frame.minY >= app.navigationBars.firstMatch.frame.maxY { break }
            scroll.swipeDown(velocity: .fast)
            XCTAssertEqual(app.state, .runningForeground, "App exited scrolling upward at flick \(index)")
            if index.isMultiple(of: 10) { capture(app, name: "All expanded - upward \(index)") }
        }
        capture(app, name: "All expanded - returned to top")
        XCTAssertTrue(start.isHittable, "Could not return to the start of the expanded results")
        XCTAssertGreaterThanOrEqual(start.frame.minY, app.navigationBars.firstMatch.frame.maxY)
    }

    func testDiscoveryFastScrolling() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UI-Testing", "Host-Scroll-Repro"]
        app.launch()
        let finishOnboarding = app.buttons["host-finish-onboarding"]
        if finishOnboarding.waitForExistence(timeout: 5) { finishOnboarding.tap() }
        XCTAssertTrue(app.buttons["Parse URL"].waitForExistence(timeout: 15))
        app.buttons["Parse URL"].tap()
        XCTAssertTrue(app.buttons["Domains List"].waitForExistence(timeout: 15))
        let scroll = app.tables["host-results-list"]
        XCTAssertTrue(scroll.exists)
        for index in 1 ... 16 {
            scroll.swipeUp(velocity: .fast)
            if index.isMultiple(of: 4) { capture(app, name: "Discovery - fast downward scroll \(index)") }
        }
        for index in 1 ... 8 {
            scroll.swipeDown(velocity: .fast)
            if index.isMultiple(of: 4) { capture(app, name: "Discovery - fast upward scroll \(index)") }
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
