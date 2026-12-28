import XCTest

final class WhoisXMLHostUITests: XCTestCase {
    func testTregToolsAreEnabledAndPricedInHost() {
        continueAfterFailure = false
        let app = XCUIApplication.isolatedForTesting()
        app.launchArguments = ["UI-Testing"]
        app.launch()
        if app.alerts.buttons["Okay"].waitForExistence(timeout: 3) { app.alerts.buttons["Okay"].tap() }
        let browse = app.buttons["host-browse-tools"]
        XCTAssertTrue(browse.waitForExistence(timeout: 10))
        browse.tap()
        let filter = app.buttons["host-tool-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        filter.tap()
        let manage = app.buttons["Manage Tools"]
        for _ in 0 ..< 5 where !manage.isHittable { app.collectionViews.firstMatch.swipeUp() }
        manage.tap()
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 5))
        for (name, tool, cost) in [("Mail Security", "tregMailSecurity", "10"), ("Domain Authority", "tregDomainAuthority", "20"), ("Backlink Summary", "tregBacklinks", "50"), ("Search Traffic", "tregSearchTraffic", "10")] {
            let toggle = app.switches["host-tool-enabled-" + name]
            for _ in 0 ..< 16 {
                if toggle.exists, toggle.isHittable, toggle.frame.maxY <= app.windows.firstMatch.frame.maxY - 40 { break }
                app.swipeUp()
            }
            XCTAssertTrue(toggle.isHittable, name)
            XCTAssertEqual(toggle.value as? String, "1", name)
            app.buttons["tool-settings-" + tool].tap()
            let price = app.descendants(matching: .any).matching(identifier: "tool-credit-cost").firstMatch
            XCTAssertTrue(price.waitForExistence(timeout: 5), name)
            XCTAssertEqual(price.value as? String, cost, name)
            app.navigationBars.buttons["Tools"].tap()
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Treg Host tools and credit prices"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testPlaceholderLookupWithAllTools() {
        continueAfterFailure = false
        let app = XCUIApplication.isolatedForTesting()
        app.launchArguments = ["UI-Testing"]
        app.launchEnvironment["NETUTILS_GATEWAY_DEVELOPER_KEY"] = ""
        app.launch()
        if app.alerts.buttons["Okay"].waitForExistence(timeout: 3) {
            app.alerts.buttons["Okay"].tap()
        }
        XCTAssertTrue(app.navigationBars["Host Guide"].waitForExistence(timeout: 10))
        let continueGuide = app.buttons["host-onboarding-goal-skip"]
        XCTAssertTrue(continueGuide.waitForExistence(timeout: 5))
        continueGuide.tap()
        let lookup = app.buttons["Lookup"]
        XCTAssertTrue(lookup.waitForExistence(timeout: 5))
        lookup.tap()
        let finished = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"), object: lookup
        )
        wait(for: [finished], timeout: 60)
        // Unsupported simulator app verification may fail the hosted tools. The
        // local tools must still finish, and the error must remain dismissible.
        if app.alerts["Error"].exists {
            app.alerts["Error"].buttons.firstMatch.tap()
        }
        XCTAssertEqual(app.state, .runningForeground)
        app.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["example.com"].firstMatch.waitForExistence(timeout: 5))
        app.staticTexts["example.com"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Parse URL"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["example.com"].firstMatch.exists)
    }

    func testAdditionalHostServicesAreEnabledByDefault() {
        continueAfterFailure = false
        let app = XCUIApplication.isolatedForTesting()
        app.launchArguments = ["UI-Testing"]
        app.launch()
        if app.alerts.buttons["Okay"].waitForExistence(timeout: 3) {
            app.alerts.buttons["Okay"].tap()
        }
        let browse = app.buttons["host-browse-tools"]
        XCTAssertTrue(browse.waitForExistence(timeout: 10))
        browse.tap()
        let filter = app.buttons["host-tool-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        filter.tap()
        let manage = app.buttons["Manage Tools"]
        for _ in 0 ..< 5 where !manage.isHittable { app.collectionViews.firstMatch.swipeUp() }
        manage.tap()
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 5))

        let enable = app.switches["host-tool-enabled-Domain Availability"]
        for _ in 0 ..< 8 where !enable.isHittable || enable.frame.maxY > app.windows.firstMatch.frame.maxY - 40 {
            app.swipeUp()
        }
        XCTAssertTrue(enable.isHittable)
        XCTAssertEqual(enable.value as? String, "1")
        let services = XCTAttachment(screenshot: app.screenshot())
        services.name = "WhoisXML services enabled by default"
        services.lifetime = .keepAlways
        add(services)
        app.buttons["close-host-tool-settings"].tap()
        let section = app.otherElements["host-tool-Domain Availability"]
        for _ in 0 ..< 16 where !section.isHittable { app.swipeUp() }
        XCTAssertTrue(section.isHittable)
        let enabled = XCTAttachment(screenshot: app.screenshot())
        enabled.name = "Enabled WhoisXML host service"
        enabled.lifetime = .keepAlways
        add(enabled)
    }
}
