import StoreKitTest
import XCTest

/// Opt in with NETUTILS_LIVE_GATEWAY=1 in the test runner environment; consumes API credits.
final class GatewayUITests: XCTestCase {
    @MainActor
    func testLiveGatewayHostTools() async throws {
        try XCTSkipIf(isSimulator && developerKey == nil, "Inject the simulator developer credential to run live lookups.")
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NETUTILS_LIVE_GATEWAY"] == "1")
        continueAfterFailure = false
        let configuration = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Store", withExtension: "storekit"))
        let purchases = try SKTestSession(contentsOf: configuration)
        purchases.resetToDefaultState()
        purchases.clearTransactions()
        purchases.disableDialogs = true
        defer { purchases.clearTransactions() }
        try await purchases.buyProduct(identifier: "whois.onetime")
        try await purchases.buyProduct(identifier: "googlewebrisk.onetime")

        let app = XCUIApplication.isolatedForTesting()
        configureDeveloperKey(for: app)
        app.launchArguments = ["UI-Testing"]
        app.launch()
        let update = app.alerts.buttons["Okay"]
        if update.waitForExistence(timeout: 3) { update.tap() }
        XCTAssertTrue(app.navigationBars["Host Guide"].waitForExistence(timeout: 10))
        let welcome = app.buttons["host-onboarding-goal-skip"]
        if welcome.exists { welcome.tap() }
        let skip = app.buttons["host-onboarding-skip"]
        if skip.exists {
            skip.tap()
            app.sheets["Skip the guide?"].buttons["Skip Guide"].firstMatch.tap()
        }
        let field = app.textFields["URL"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("example.net\n")
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: app.buttons["Lookup"])
        await fulfillment(of: [finished], timeout: 120)
        XCTAssertFalse(app.alerts["Error"].exists, app.alerts["Error"].debugDescription)

        // Collapse preceding cards to bring each live result into view and retain screenshots.
        let tools = ["Simple IP Lookup", "Free WHOIS", "WHOIS", "DNS", "Reputation", "Contacts", "Geolocation",
                     "Website Categorization", "Google Web Risk Lookup API", "NSFW Check", "Parse URL"]
        for tool in tools {
            let card = app.otherElements["host-tool-" + tool]
            let header = card.buttons.firstMatch
            reveal(header, in: app)
            XCTAssertTrue(header.isHittable, tool)
            // Successful tools expose Copy in their context menu; previews and empty/error results do not.
            header.press(forDuration: 1)
            XCTAssertTrue(app.buttons["Copy"].isEnabled, "Missing live result for " + tool)
            app.buttons["Copy"].tap()
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "Live gateway - " + tool
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertTrue(card.exists)
            header.tap()
        }
        app.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["example.net"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testLiveWebRiskDetectsKnownMalware() async throws {
        try XCTSkipIf(isSimulator && developerKey == nil, "Inject the simulator developer credential to run live lookups.")
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NETUTILS_LIVE_GATEWAY"] == "1")
        continueAfterFailure = false
        let configuration = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Store", withExtension: "storekit"))
        let purchases = try SKTestSession(contentsOf: configuration)
        purchases.resetToDefaultState()
        purchases.clearTransactions()
        purchases.disableDialogs = true
        defer { purchases.clearTransactions() }
        try await purchases.buyProduct(identifier: "googlewebrisk.onetime")

        let app = XCUIApplication.isolatedForTesting()
        configureDeveloperKey(for: app)
        app.launchArguments = ["UI-Testing", "-hostviewmodel.hidden",
                               #"("Simple IP Lookup", "WHOIS", "DNS", "Reputation", "Contacts", "Geolocation", "Website Categorization", "NSFW Check", "Parse URL")"#]
        app.launch()
        let update = app.alerts.buttons["Okay"]
        if update.waitForExistence(timeout: 3) { update.tap() }
        let welcome = app.buttons["host-onboarding-goal-skip"]
        if welcome.exists { welcome.tap() }
        let skip = app.buttons["host-onboarding-skip"]
        if skip.exists {
            skip.tap()
            app.sheets["Skip the guide?"].buttons["Skip Guide"].firstMatch.tap()
        }
        let field = app.textFields["URL"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("http://testsafebrowsing.appspot.com/s/malware.html\n")
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: app.buttons["Lookup"])
        await fulfillment(of: [finished], timeout: 60)
        XCTAssertFalse(app.alerts["Error"].exists, app.alerts["Error"].debugDescription)
        XCTAssertTrue(app.staticTexts["Malware targeting any platform"].firstMatch.waitForExistence(timeout: 5))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Live gateway - Google malware test URL"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testSimulatorRequiresAppVerification() async throws {
        try XCTSkipUnless(isSimulator, "Checks unsupported simulator behavior.")
        continueAfterFailure = false
        let configuration = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Store", withExtension: "storekit"))
        let purchases = try SKTestSession(contentsOf: configuration)
        purchases.resetToDefaultState()
        purchases.clearTransactions()
        purchases.disableDialogs = true
        defer { purchases.clearTransactions() }
        try await purchases.buyProduct(identifier: "googlewebrisk.onetime")
        let app = XCUIApplication.isolatedForTesting()
        app.launchEnvironment["NETUTILS_GATEWAY_DEVELOPER_KEY"] = ""
        app.launchArguments = ["UI-Testing", "-hostviewmodel.hidden",
                               #"("Simple IP Lookup", "WHOIS", "DNS", "Reputation", "Contacts", "Geolocation", "Website Categorization", "NSFW Check", "Parse URL")"#]
        app.launch()
        let update = app.alerts.buttons["Okay"]
        if update.waitForExistence(timeout: 3) { update.tap() }
        let welcome = app.buttons["host-onboarding-goal-skip"]
        if welcome.exists { welcome.tap() }
        let skip = app.buttons["host-onboarding-skip"]
        if skip.exists {
            skip.tap()
            app.sheets["Skip the guide?"].buttons["Skip Guide"].firstMatch.tap()
        }
        let field = app.textFields["URL"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("example.net\n")
        XCTAssertTrue(app.alerts["Error"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.alerts.staticTexts["App verification is unavailable on this device."].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "App Attest required on simulator"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private var isSimulator: Bool {
        #if targetEnvironment(simulator)
            true
        #else
            false
        #endif
    }

    private var developerKey: String? {
        guard let key = ProcessInfo.processInfo.environment["NETUTILS_GATEWAY_DEVELOPER_KEY"], !key.isEmpty else { return nil }
        return key
    }

    private func configureDeveloperKey(for app: XCUIApplication) {
        if isSimulator { app.launchEnvironment["NETUTILS_GATEWAY_DEVELOPER_KEY"] = developerKey ?? "" }
    }

    @MainActor
    private func reveal(_ header: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews.firstMatch
        for _ in 0 ..< 12 {
            let position = header.frame.midY / app.frame.height
            if header.isHittable, (0.2 ... 0.7).contains(position) { return }
            let upward = position > 0.7
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: upward ? 0.65 : 0.35))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: upward ? 0.45 : 0.55))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
    }
}
