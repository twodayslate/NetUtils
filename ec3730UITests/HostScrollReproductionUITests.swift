import UIKit
import XCTest

/// Deterministic host scrolling and card interaction regressions.
final class HostScrollReproductionUITests: XCTestCase {
    func testFloatingGuideFollowsResultsInPersonalizedOrder() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication.isolatedForTesting()
        app.launchArguments = ["UI-Testing", "Host-Scroll-Repro", "Host-Scroll-All-Cards", "-host.onboarding.goal", "research"]
        app.launch()
        let guide = app.buttons["host-companion-guide"]
        let next = app.buttons["host-companion-next"]
        let back = app.buttons["host-companion-back"]
        let highlight = app.tables["host-results-list"].cells["host-guide-highlight"]
        XCTAssertTrue(guide.waitForExistence(timeout: 10))
        XCTAssertFalse(back.exists)
        next.tap()
        XCTAssertFalse(app.buttons["host-use-example"].exists)

        func checkResult(_ tool: String, file: StaticString = #filePath, line: UInt = #line) {
            let header = app.otherElements["host-tool-" + tool]
            let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard highlight.exists, header.exists else { return false }
                let frame = header.frame
                return !frame.isEmpty && highlight.frame.intersects(frame)
                    && !guide.frame.intersects(frame) && header.buttons.firstMatch.isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 6), .completed, tool, file: file, line: line)
        }

        checkResult("Parse URL")
        next.tap()
        checkResult("IP Netblocks")
        capture(app, name: "Host - infrastructure in the floating guide")
        guide.press(forDuration: 1)
        app.buttons["Pin to Top"].tap()
        XCTAssertGreaterThan(highlight.frame.minY, app.buttons["host-companion-paid-tools"].frame.maxY)
        next.tap()
        checkResult("Domains & Subdomains Discovery")
        XCTAssertGreaterThan(highlight.frame.minY, guide.frame.maxY)
        capture(app, name: "Host - subdomains below the pinned guide")
        next.tap()
        checkResult("SSL Certificates")
        next.tap()
        checkResult("DNS")
        next.tap()
        XCTAssertTrue(guide.label.contains("Enter your domain"))
        XCTAssertFalse(next.exists)
        XCTAssertFalse(highlight.exists)
        let field = app.textFields["URL"]
        XCTAssertTrue(field.isEnabled)
        XCTAssertTrue(guide.label.contains("Enter your domain"))
        XCTAssertTrue(back.isHittable)
        XCTAssertLessThan(guide.frame.maxY, field.frame.minY)
        capture(app, name: "Host - enter your domain with the keyboard open")
        back.tap()
        XCTAssertFalse(field.isEnabled)
        checkResult("DNS")
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCUIDevice.shared.orientation = .landscapeLeft
            let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.frame.width > app.frame.height }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 5), .completed)
            guide.press(forDuration: 1)
            app.buttons["Pin to Bottom"].tap()
            next.tap()
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(back.frame.minY, app.navigationBars.firstMatch.frame.maxY)
            XCTAssertGreaterThan(back.frame.minX, field.frame.maxX)
            XCTAssertGreaterThan(back.frame.minX, app.buttons["host-query-submit"].frame.maxX)
            XCTAssertLessThan(guide.frame.maxY, keyboard.frame.minY)
            XCTAssertTrue(app.buttons["host-expand-onboarding"].isHittable)
            XCTAssertTrue(app.buttons["host-finish-onboarding"].isHittable)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Host - landscape keyboard and bottom pin"
            shot.lifetime = .keepAlways
            add(shot)
            back.tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
            back.tap()
            checkResult("SSL Certificates")
            XCTAssertGreaterThanOrEqual(highlight.frame.minY, app.navigationBars.firstMatch.frame.maxY - 1)
            XCTAssertLessThan(highlight.frame.maxY, field.frame.minY)
            capture(app, name: "Host - certificates after rotating the results")
        }
        app.buttons["host-finish-onboarding"].tap()
        XCTAssertFalse(highlight.exists)
    }

    func testExpandingTheSameGuidePagePreservesManualScroll() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.isolatedForTesting()
        app.launchArguments = ["UI-Testing", "Host-Scroll-Repro", "Host-Scroll-All-Cards", "-host.onboarding.goal", "research"]
        app.launch()
        let guide = app.buttons["host-companion-guide"]
        let next = app.buttons["host-companion-next"]
        let table = app.tables["host-results-list"]
        XCTAssertTrue(guide.waitForExistence(timeout: 10))
        next.tap()
        let header = app.otherElements["host-tool-Parse URL"]
        XCTAssertTrue(header.waitForExistence(timeout: 8))
        XCTAssertTrue(header.isHittable)
        let origin = table.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.47))
        let target = table.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.18))
        origin.press(forDuration: 0.1, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertFalse(header.isHittable)
        let marker = app.otherElements["host-tool-Domain Availability"]
        XCTAssertTrue(marker.isHittable)
        let position = marker.frame.minY
        app.buttons["host-expand-onboarding"].tap()
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].waitForExistence(timeout: 5))
        app.buttons["host-return-to-results"].tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        XCTAssertFalse(header.isHittable)
        XCTAssertEqual(marker.frame.minY, position, accuracy: 3)
        guide.press(forDuration: 1)
        app.buttons["Pin to Top"].tap()
        XCTAssertEqual(guide.value as? String, "Pinned to Top")
        XCTAssertFalse(header.isHittable, "Pinning should not jump back to the section heading")
        XCTAssertEqual(marker.frame.minY, position, accuracy: 3)
        guide.press(forDuration: 1)
        app.buttons["Pin to Bottom"].tap()
        XCTAssertEqual(marker.frame.minY, position, accuracy: 3)
        next.tap()
        XCTAssertTrue(app.otherElements["host-tool-IP Netblocks"].isHittable)
    }

    func testRotationKeepsManualScrollUntilTheGuideChangesPage() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication.isolatedForTesting()
        app.launchArguments = ["UI-Testing", "Host-Scroll-Repro", "Host-Scroll-All-Cards", "-host.onboarding.goal", "research"]
        app.launch()
        let next = app.buttons["host-companion-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        for _ in 0 ..< 3 { next.tap() }
        let heading = app.otherElements["host-tool-Domains & Subdomains Discovery"]
        XCTAssertTrue(heading.waitForExistence(timeout: 8))
        XCTAssertTrue(heading.isHittable)
        let table = app.tables["host-results-list"]
        let start = table.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.46))
        let end = table.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.18))
        for _ in 0 ..< 3 {
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertFalse(heading.isHittable)
        // The exact record depends on screen size. Keep a visible marker from
        // the middle of the list so drifting several rows also fails the test.
        let marker = try XCTUnwrap([20, 16, 24, 12, 28, 8, 32].map { table.staticTexts["Record \($0)"] }.first { $0.isHittable })
        capture(app, name: "Host - subdomains before rotating")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (app.frame.width > app.frame.height) == orientation.isLandscape
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 5), .completed)
            XCTAssertFalse(heading.isHittable)
            XCTAssertFalse(table.staticTexts["Record 1"].isHittable)
        }
        XCTAssertTrue(marker.isHittable)
        capture(app, name: "Host - subdomains after rotating back to portrait")
        next.tap()
        let certificates = app.otherElements["host-tool-SSL Certificates"]
        let arrived = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            certificates.exists && certificates.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [arrived], timeout: 8), .completed)
        capture(app, name: "Host - following the guide again after rotating")
    }

    func testResultsScrollBehindBottomBars() {
        continueAfterFailure = false
        let app = XCUIApplication.isolatedForTesting()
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
        let app = XCUIApplication.isolatedForTesting()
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
        let app = XCUIApplication.isolatedForTesting()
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
        let app = XCUIApplication.isolatedForTesting()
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
        let app = XCUIApplication.isolatedForTesting()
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
        let app = XCUIApplication.isolatedForTesting()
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
        let app = XCUIApplication.isolatedForTesting()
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
