import XCTest

/// Exercises the public Cloudflare endpoint through the actual Host tab.
final class CloudflareFamilyDNSUITests: XCTestCase {
    func testLiveHostChecksAndSavedResult() {
        continueAfterFailure = false
        let app = XCUIApplication.isolatedForTesting()
        app.launchArguments += ["UI-Testing"]

        addUIInterruptionMonitor(withDescription: "Optional location permission") { alert in
            for label in ["Don't Allow", "Don’t Allow"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        app.launch()

        let updateNotice = app.alerts.buttons["Okay"]
        if updateNotice.waitForExistence(timeout: 3) {
            updateNotice.tap()
        }

        XCTAssertTrue(app.navigationBars["Host Guide"].waitForExistence(timeout: 10))
        app.buttons["host-onboarding-goal-skip"].tap()
        app.buttons["host-onboarding-skip"].tap()
        app.sheets["Skip the guide?"].buttons["Skip Guide"].firstMatch.tap()
        // Keep the free check visible without the subscription previews above it.
        for title in ["WHOIS WhoisXML API", "DNS", "Reputation", "Contacts", "Geolocation", "Website Categorization", "Web Risk Google"] {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch.tap()
        }
        let cases = [
            ("redgifs.com", "Blocked (adult content or malware)"),
            ("example.com", "Not blocked"),
            ("0.0.0.0.nip.io", "Unknown (DNS lookup inconclusive)"),
            ("nudity.testcategory.com", "Blocked (adult content or malware)"),
            ("malware.testcategory.com", "Blocked (adult content or malware)"),
        ]

        for (host, expectedStatus) in cases {
            XCTContext.runActivity(named: "Live Host lookup: \(host)") { _ in
                let field = app.textFields["URL"]
                XCTAssertTrue(field.waitForExistence(timeout: 5))
                let clear = app.buttons["Close"].firstMatch
                if clear.exists {
                    clear.tap()
                }
                field.tap()
                field.typeText(host + "\n")

                let lookup = app.buttons["Lookup"]
                let finished = NSPredicate(format: "isEnabled == true")
                expectation(for: finished, evaluatedWith: lookup)
                waitForExpectations(timeout: 35)
                if host == cases.first?.0 {
                    app.buttons["Simple IP Lookup"].tap()
                }
                let result = app.staticTexts[expectedStatus].firstMatch
                XCTAssertTrue(result.waitForExistence(timeout: 30), "Missing result for \(host): \(app.debugDescription)")
                if !result.isHittable {
                    app.tables["host-results-list"].swipeUp()
                }
                XCTAssertTrue(result.isHittable, "Result should be visible for \(host)")
                XCTAssertEqual(field.value as? String, host)
                attachScreenshot(app, name: "Host - \(host)")
            }
        }

        app.buttons["History"].tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
        let savedHost = app.staticTexts["redgifs.com"].firstMatch
        XCTAssertTrue(savedHost.waitForExistence(timeout: 5))
        savedHost.tap()
        let savedStatus = app.staticTexts["Blocked (adult content or malware)"].firstMatch
        XCTAssertTrue(savedStatus.waitForExistence(timeout: 5))
        XCTAssertTrue(savedStatus.isHittable)
        attachScreenshot(app, name: "History - redgifs.com")
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
