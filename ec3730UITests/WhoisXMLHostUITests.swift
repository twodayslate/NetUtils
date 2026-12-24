import XCTest

final class WhoisXMLHostUITests: XCTestCase {
    func testAdditionalHostServicesAreEnabledByDefault() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["UI-Testing"]
        app.launch()
        if app.alerts.buttons["Okay"].waitForExistence(timeout: 3) {
            app.alerts.buttons["Okay"].tap()
        }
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
