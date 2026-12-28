//
//  ec3730UITests.swift
//  ec3730UITests
//
//  Created by Zachary Gorak on 8/22/18.
//  Copyright © 2018 Zachary Gorak. All rights reserved.
//

import Network
import StoreKitTest
import UIKit
import XCTest

class EC3730UITests: XCTestCase {
    var app: XCUIApplication!
    private var localStoreKitSession: SKTestSession?

    private var tabButtons: XCUIElementQuery {
        app.tabBars.buttons
    }

    override func setUp() {
        super.setUp()

        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false
        // UI tests must launch the application that they test. Doing this in setup will make sure it happens for each test method.
        app = XCUIApplication.isolatedForTesting()
        app.launchArguments += ["UI-Testing"]
        setupSnapshot(app)
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.orientation = .portrait
        if name.contains("testScheduledQueryCapturesSettingsCanBePausedAndHasNotificationControl") {
            startEmptyStore()
        }
        app.launch()
        // An open Duo display can be wider than tall even in the portrait device orientation.
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDown() {
        localStoreKitSession?.resetToDefaultState()
        localStoreKitSession = nil
        super.tearDown()
    }

    private func startEmptyStore() {
        do {
            let session = try SKTestSession(configurationFileNamed: "Store")
            session.disableDialogs = true
            session.clearTransactions()
            localStoreKitSession = session
        } catch {
            XCTFail("Could not configure local StoreKit: \(error)")
        }
    }

    func testHostOnboardingGoalTailorsTheGuideAndSurvivesRelaunch() {
        launchHostWithURLParsing()
        let title = app.staticTexts["host-start-title"]
        XCTAssertEqual(title.label, "What brings you here?")
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("1 of 7"))
        XCTAssertFalse(app.buttons["host-onboarding-skip"].exists, "The first page offers Just show me around instead")
        XCTAssertFalse(app.buttons["host-onboarding-back"].exists)
        XCTAssertFalse(app.buttons["host-query-submit"].exists)
        XCTAssertFalse(app.staticTexts["host-onboarding-query-instruction"].exists)
        XCTAssertFalse(app.buttons["host-query-history"].isEnabled)
        XCTAssertFalse(app.buttons["host-tool-filter"].isEnabled)
        let next = app.buttons["host-onboarding-goal-continue"]
        XCTAssertFalse(next.isEnabled)
        attachScreenshot("Host - what brings you to NetUtils")

        app.buttons["host-onboarding-goal-troubleshoot"].tap()
        scrollHostOnboardingTo(next)
        next.tap()
        XCTAssertTrue(app.staticTexts["host-onboarding-demo-introduction"].label.contains("website issue"))
        XCTAssertTrue(app.staticTexts["host-onboarding-query-instruction"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["host-query-submit"].isHittable, "The sticker must leave Lookup tappable")
        XCTAssertFalse(app.buttons["host-companion-guide"].exists, "Answering must not run the demo")
        let back = app.buttons["host-onboarding-back"]
        XCTAssertTrue(back.isHittable, "Back stays available in the pinned header")
        XCTAssertTrue(app.buttons["host-onboarding-skip"].isHittable)
        scrollHostOnboardingTo(back)
        back.tap()
        XCTAssertTrue(app.buttons["host-onboarding-goal-troubleshoot"].isSelected)
        XCTAssertFalse(app.buttons["host-onboarding-skip"].exists)
        XCTAssertFalse(back.exists)
        XCTAssertFalse(app.staticTexts["host-onboarding-query-instruction"].exists)
        let research = app.buttons["host-onboarding-goal-research"]
        scrollHostOnboardingTo(research)
        research.tap()
        attachScreenshot("Host - selected research goal")

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        openVC("Host")
        XCTAssertTrue(research.waitForExistence(timeout: 5))
        XCTAssertTrue(research.isSelected, "Remember the answer locally across launches")
        scrollHostOnboardingTo(next)
        next.tap()
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("2 of 7"))
        XCTAssertTrue(app.staticTexts["host-onboarding-demo-introduction"].label.contains("network provider"))
        XCTAssertEqual(app.textFields["URL"].value as? String, "example.com")
        XCTAssertFalse(app.textFields["URL"].isEnabled)
        XCTAssertTrue(app.buttons["host-query-submit"].isEnabled)
        attachScreenshot("Host - demo tailored to domain research")

        advanceHostOnboarding()
        back.tap()
        let resume = app.buttons["host-onboarding-next"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertEqual(resume.label, "Continue to Infrastructure")
        XCTAssertFalse(app.staticTexts["host-onboarding-query-instruction"].exists)
        resume.tap()
        let questions = ["Who provides the infrastructure?", "What else exists under this domain?",
                         "What can HTTPS tell you?", "Would you trust an email from this domain?"]
        for (index, question) in questions.enumerated() {
            XCTAssertEqual(title.label, question)
            XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("\(index + 3) of 7"))
            if index == 0 {
                XCTAssertTrue(app.staticTexts["host-onboarding-investigation-benefit"].label.contains("network allocation"))
                attachScreenshot("Host - research starts with infrastructure")
            }
            advanceHostOnboarding()
        }
        XCTAssertEqual(title.label, "Build a fuller domain picture")
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("7 of 7"))
        XCTAssertTrue(app.staticTexts["host-onboarding-personal-message"].label.contains("Add credits or subscribe"))
        attachScreenshot("Host - research-focused paid tools offer")
    }

    func testHostOnboardingGoalSupportsLargeTextAndAnOptionalAnswer() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        launchHostWithURLParsing()
        XCTAssertEqual(app.staticTexts["host-start-title"].label, "What brings you here?")
        XCTAssertFalse(app.buttons["host-onboarding-skip"].exists)
        XCTAssertFalse(app.buttons["host-query-submit"].exists)
        let research = app.buttons["host-onboarding-goal-research"]
        scrollHostOnboardingTo(research)
        research.tap()
        XCTAssertTrue(research.isSelected)
        let skip = app.buttons["host-onboarding-goal-skip"]
        scrollHostOnboardingTo(skip)
        XCTAssertTrue(app.buttons["host-onboarding-goal-continue"].isEnabled)
        attachScreenshot("Host - goal question with accessibility text")
        skip.tap()
        XCTAssertTrue(app.staticTexts["host-onboarding-demo-introduction"].label.contains("see how Host works"))
        XCTAssertTrue(app.staticTexts["host-onboarding-query-instruction"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["host-query-submit"].isHittable)
        XCTAssertFalse(app.buttons["host-companion-guide"].exists)

        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(app.buttons["host-companion-guide"].waitForExistence(timeout: 5))
        app.buttons["host-companion-back"].tap()
        app.buttons["host-expand-onboarding"].tap()
        let resume = app.buttons["host-onboarding-next"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertEqual(resume.label, "Continue to Email")
        scrollHostOnboardingTo(resume)
        XCTAssertLessThanOrEqual(resume.frame.maxY, app.textFields["URL"].frame.minY)
        attachScreenshot("Host - continue with accessibility text")
    }

    func testHostOnboardingCompletedPersonalizeSurvivesRelaunch() {
        launchHostWithURLParsing()
        advanceHostOnboarding()
        for _ in 0 ..< 4 { advanceHostOnboarding() }
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("7 of 7"))
        let enter = app.buttons["host-onboarding-enter-domain"]
        scrollHostOnboardingTo(enter)
        enter.tap()
        XCTAssertTrue(app.textFields["URL"].isEnabled)
        XCTAssertFalse(app.buttons["host-back-to-start"].exists)
        app.textFields["URL"].clearAndEnterText("example.net")
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.net"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["host-expand-onboarding"].exists, "Completion keeps the floating guide available")
        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        openVC("Host")
        XCTAssertTrue(app.textFields["URL"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["host-start-title"].exists)
        XCTAssertTrue(app.textFields["URL"].isEnabled)
        XCTAssertFalse(app.buttons["host-back-to-start"].exists)

        openVC("Settings")
        openPageSettings("host")
        app.buttons["host-show-onboarding"].tap()
        continueHostWelcomeIfNeeded()
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("2 of 7"))
        XCTAssertFalse(app.textFields["URL"].isEnabled)
    }

    func testHostOnboardingFocusFollowsTheDisplayedDomain() {
        launchHostWithURLParsing()
        let submit = app.buttons["host-query-submit"]
        submit.tap()
        let next = app.buttons["host-companion-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        for _ in 3 ... 6 { next.tap() }
        app.textFields["URL"].clearAndEnterText("example.net/personal")
        submit.tap()
        let table = app.tables["host-results-list"]
        XCTAssertTrue(table.staticTexts["example.net"].waitForExistence(timeout: 5))
        app.buttons["host-companion-back"].tap()
        XCTAssertTrue(table.staticTexts["example.com"].waitForExistence(timeout: 5))
        attachScreenshot("Host - restored domain before Focus")
        let parser = app.otherElements["host-tool-Parse URL"]
        parser.press(forDuration: 1)
        app.buttons["Focus"].tap()
        let title = app.navigationBars["Parse URL"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        attachScreenshot("Host - focus on saved demo")
        XCTAssertFalse(app.staticTexts["example.net"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["example.com"].firstMatch.exists)
        title.buttons.firstMatch.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        XCTAssertTrue(table.staticTexts["example.net"].waitForExistence(timeout: 5))
        parser.press(forDuration: 1)
        app.buttons["Focus"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        attachScreenshot("Host - focus on personal after restoring demo")
        XCTAssertTrue(app.staticTexts["example.net"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["example.com"].firstMatch.exists)
    }

    func testHostOnboardingKeepsNestedGroupsSeparate() {
        launchHostWithURLParsing()
        app.buttons["host-onboarding-skip"].tap()
        app.sheets["Skip the guide?"].buttons["Skip Guide"].firstMatch.tap()
        let field = app.textFields["URL"]
        let submit = app.buttons["host-query-submit"]
        field.clearAndEnterText("https://example.com/")
        submit.tap()
        let group = app.buttons["Path Components"]
        let table = app.tables["host-results-list"]
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        XCTAssertEqual(group.value as? String, "Expanded")
        reopenHostGuideFromSettings(showResults: true)
        let next = app.buttons["host-companion-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        for _ in 2 ... 6 { next.tap() }
        field.clearAndEnterText("example.net/red/blue")
        submit.tap()
        XCTAssertTrue(table.staticTexts["example.net"].waitForExistence(timeout: 5))
        XCTAssertEqual(group.value as? String, "Expanded")
        group.tap()
        XCTAssertEqual(group.value as? String, "Collapsed")
        attachScreenshot("Host - personal path collapsed")
        app.buttons["host-companion-back"].tap()
        XCTAssertTrue(table.staticTexts["example.com"].waitForExistence(timeout: 5))
        attachScreenshot("Host - back to original path group")
        XCTAssertEqual(group.value as? String, "Expanded", "The personal lookup changed the restored example")
        next.tap()
        XCTAssertTrue(table.staticTexts["example.net"].waitForExistence(timeout: 5))
        XCTAssertEqual(group.value as? String, "Collapsed")
    }

    func testHostOnboardingRevealsHiddenDemoWithoutChangingFilters() {
        app.launchArguments += ["-hostviewmodel.hiddenTools", #"("Parse URL")"#]
        launchHostWithURLParsing()
        app.buttons["host-query-submit"].tap()
        let guide = app.buttons["host-companion-guide"]
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        XCTAssertTrue(guide.label.contains("Email"))
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].waitForExistence(timeout: 5))
        attachScreenshot("Host - first demo with hidden selection")
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        app.closeHostGuide()
        XCTAssertTrue(app.staticTexts["All Tools Hidden"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["host-tool-Parse URL"].exists)
    }

    private func replayHostDemo() {
        launchHostWithURLParsing()
        let submit = app.buttons["host-query-submit"]
        submit.tap()
        XCTAssertTrue(app.buttons["host-companion-guide"].waitForExistence(timeout: 5))
        submit.tap()
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["192.0.2.1"].waitForExistence(timeout: 5))
    }

    private func hideHostParser(inGuide: Bool) {
        let parser = app.otherElements["host-tool-Parse URL"]
        if !parser.isHittable { app.tables["host-results-list"].swipeDown() }
        parser.press(forDuration: 1)
        let hide = app.buttons["Hide Tool"].firstMatch
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        attachScreenshot(inGuide ? "Host - guide tool actions" : "Host - personal tool actions")
        XCTAssertEqual(app.buttons["Disable Tool"].exists, !inGuide)
        hide.tap()
        XCTAssertTrue(parser.waitForNonExistence(timeout: 5))
    }

    func testHostOnboardingFirstDemoFilterStaysInGuide() {
        launchHostWithURLParsing()
        let submit = app.buttons["host-query-submit"]
        submit.tap()
        let table = app.tables["host-results-list"]
        XCTAssertTrue(table.staticTexts["example.com"].waitForExistence(timeout: 5))
        hideHostParser(inGuide: true)
        XCTAssertTrue(app.staticTexts["All Tools Hidden"].waitForExistence(timeout: 5))
        app.closeHostGuide()
        app.textFields["URL"].clearAndEnterText("example.net")
        submit.tap()
        XCTAssertTrue(table.staticTexts["example.net"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["All Tools Hidden"].exists)
        attachScreenshot("Host - personal result after first demo filter")
    }

    func testHostOnboardingReopeningResetsReplayFilters() {
        replayHostDemo()
        let address = app.tables["host-results-list"].staticTexts["192.0.2.1"]
        app.otherElements["host-tool-Simple IP Lookup"].press(forDuration: 1)
        app.buttons["Hide Tool"].firstMatch.tap()
        XCTAssertTrue(address.waitForNonExistence(timeout: 5))
        hideHostParser(inGuide: true)
        app.closeHostGuide()
        let example = app.tables["host-results-list"].staticTexts["example.com"]
        XCTAssertTrue(example.waitForExistence(timeout: 5))
        reopenHostGuideFromSettings(showResults: true)
        XCTAssertTrue(app.buttons["host-companion-guide"].waitForExistence(timeout: 5))
        XCTAssertTrue(example.waitForExistence(timeout: 5))
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        XCTAssertFalse(app.staticTexts["All Tools Hidden"].exists)
        attachScreenshot("Host - reopened after hiding replay tools")
    }

    func testHostOnboardingFailedToolStaysVisible() {
        app.launchArguments += ["Host-Demo-DNS-Failure"]
        launchHostWithURLParsing()
        let submit = app.buttons["host-query-submit"]
        submit.tap()
        XCTAssertTrue(app.buttons["host-companion-guide"].waitForExistence(timeout: 5))
        submit.tap()
        let table = app.tables["host-results-list"]
        let failed = app.otherElements["host-tool-Simple IP Lookup"]
        let parser = app.otherElements["host-tool-Parse URL"]
        let status = table.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Lookup failed")).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        let reason = table.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "The request timed out. Try again.")).firstMatch
        XCTAssertTrue(reason.exists)
        XCTAssertFalse(app.alerts["Error"].exists)
        XCTAssertTrue(table.staticTexts["example.com"].exists)
        XCTAssertLessThan(parser.frame.minY, failed.frame.minY)
        attachScreenshot("Host - inline failure beside successful parser")
        failed.press(forDuration: 1)
        XCTAssertFalse(app.buttons["Focus"].exists)
        XCTAssertFalse(app.buttons["Copy"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["Share"].firstMatch.isEnabled)
        app.buttons["Move Up"].firstMatch.tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertLessThan(failed.frame.minY, parser.frame.minY)
        XCTAssertTrue(table.staticTexts["example.com"].exists)
        if !failed.isHittable { table.swipeDown() }
        failed.tap()
        XCTAssertTrue(status.exists, "Collapsed tools must still show the failure")
        XCTAssertFalse(reason.exists)
        failed.tap()
        XCTAssertTrue(reason.exists)
        app.buttons["host-companion-next"].tap()
        XCTAssertTrue(status.exists)
        attachScreenshot("Host - moved failed tool")
        app.buttons["host-query-history"].tap()
        XCTAssertTrue(app.staticTexts["1 failed"].waitForExistence(timeout: 5))
        app.staticTexts["https://example.com"].firstMatch.tap()
        let saved = app.scrollViews["savedLookupResults"]
        XCTAssertTrue(saved.staticTexts["example.com"].waitForExistence(timeout: 5))
        XCTAssertTrue(saved.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Lookup failed")).firstMatch.exists)
    }

    func testHostOnboardingWaitsForVisibleSuccessAfterFilteringDuringRerun() {
        app.launchArguments += ["Host-Demo-Fail-After-Hide"]
        launchHostWithURLParsing()
        let submit = app.buttons["host-query-submit"]
        let guide = app.buttons["host-companion-guide"]
        submit.tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        app.buttons["host-companion-back"].tap()
        XCTAssertTrue(guide.label.contains("A Case Study"))
        submit.tap()

        let table = app.tables["host-results-list"]
        let result = table.staticTexts["example.com"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        let next = app.buttons["host-companion-next"]
        XCTAssertFalse(next.exists)
        toggleParserUsingFilterMenu()
        XCTAssertTrue(result.waitForNonExistence(timeout: 5))
        let failure = table.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Lookup failed")).firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        XCTAssertTrue(guide.label.contains("A Case Study"))
        XCTAssertFalse(next.exists)
        attachScreenshot("Host - hidden success on rerun")

        toggleParserUsingFilterMenu()
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        next.tap()
        XCTAssertTrue(guide.label.contains("Email"))
    }

    func testHostOnboardingOfflineAlertKeepsTheFailedTool() {
        app.launchArguments += ["Host-Demo-Offline"]
        launchHostWithURLParsing(dnsOnly: true)
        app.buttons["host-query-submit"].tap()
        let alert = app.alerts["Error"]
        let message = alert.staticTexts["Check your internet connection and try again."]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        attachScreenshot("Host - offline alert")
        alert.buttons["OK"].tap()
        XCTAssertTrue(app.otherElements["host-tool-Simple IP Lookup"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts["Error"].exists)
        XCTAssertFalse(app.buttons["host-companion-next"].exists)
    }

    func testHostInvalidURLShowsAlertBeforeCheckingCredits() {
        launchHostWithURLParsing(includeReputation: true)
        let field = app.textFields["URL"]
        let submit = app.buttons["host-query-submit"]
        let alert = app.alerts["Error"]
        let message = alert.staticTexts["Enter a valid domain or URL and try again."]
        let cases = [
            ("https://", "invalid domain"), ("htps://example.com", "unsupported scheme"),
            ("https://example.com%20/", "encoded space"), ("https://example.com:99999", "invalid port"),
            ("https://[fe80::1%25en0%20]/", "malformed IPv6 scope"),
            ("192.168.1.999", "invalid IPv4"), ("https//example.com", "missing colon"),
        ]
        for (input, reason) in cases {
            if app.buttons["Clear URL"].exists { app.buttons["Clear URL"].tap() }
            field.tap()
            field.typeText(input)
            XCTAssertEqual(field.value as? String, input)
            XCTAssertTrue(submit.isEnabled)
            submit.tap()
            XCTAssertTrue(message.waitForExistence(timeout: 5))
            attachScreenshot("Host - \(reason) lookup")
            alert.buttons["OK"].tap()
            XCTAssertEqual(field.value as? String, input)
            app.buttons["host-schedule-query"].tap()
            XCTAssertTrue(message.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["save-scheduled-query"].exists)
            attachScreenshot("Host - \(reason) schedule")
            alert.buttons["OK"].tap()
        }
    }

    func testHostOnboardingEmptyResponseWaitsForDataAndAllowsRetry() {
        app.launchArguments += ["Host-Demo-Empty-DNS"]
        launchHostWithURLParsing(dnsOnly: true)
        let guide = app.buttons["host-companion-guide"]
        let retry = app.buttons["host-use-example"]
        let table = app.tables["host-results-list"]
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertTrue(guide.label.contains("A Case Study"))
        XCTAssertTrue(table.staticTexts["No records found"].exists)
        XCTAssertFalse(app.buttons["host-companion-next"].exists)
        XCTAssertFalse(app.alerts["Error"].exists)
        attachScreenshot("Host - empty response in PiP")

        app.buttons["host-expand-onboarding"].tap()
        XCTAssertTrue(app.staticTexts["host-onboarding-query-instruction"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Demo results ready"].exists)
        XCTAssertFalse(app.buttons["host-onboarding-next"].exists)
        attachScreenshot("Host - empty response in the expanded guide")
        app.buttons["host-return-to-results"].tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        retry.tap()
        XCTAssertTrue(table.staticTexts["example.com"].waitForExistence(timeout: 5))
        XCTAssertTrue(guide.label.contains("Email"))
        XCTAssertFalse(retry.exists)
        XCTAssertTrue(table.staticTexts["No records found"].exists)
    }

    func testHostOnboardingProviderMetadataKeepsTheCaseStudyOpen() {
        app.launchArguments += ["Host-Demo-Empty-Discovery"]
        launchHostWithURLParsing(discoveryOnly: true)
        app.buttons["host-query-submit"].tap()
        let guide = app.buttons["host-companion-guide"]
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        attachScreenshot("Host - empty discovery in PiP")
        XCTAssertTrue(guide.label.contains("A Case Study"))
        XCTAssertTrue(app.buttons["host-use-example"].exists)
        XCTAssertFalse(app.buttons["host-companion-next"].exists)
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["No records found"].exists)
        app.buttons["host-expand-onboarding"].tap()
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Demo results ready"].exists)
        XCTAssertFalse(app.buttons["host-onboarding-next"].exists)
        attachScreenshot("Host - empty discovery in the expanded guide")
        app.buttons["host-return-to-results"].tap()
        app.buttons["host-query-history"].tap()
        XCTAssertTrue(app.staticTexts["1 result"].waitForExistence(timeout: 5))
        app.staticTexts["https://example.com"].firstMatch.tap()
        let saved = app.scrollViews["savedLookupResults"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        attachScreenshot("Host - empty discovery in History")
        XCTAssertTrue(saved.staticTexts["No records found"].exists)
        XCTAssertFalse(saved.staticTexts["Lookup failed"].exists)
    }

    func testHostOnboardingHighlightsEmptyMatchingToolAlongsideSuccessfulParser() {
        app.launchArguments += ["Host-Demo-Empty-DNS"]
        launchHostWithURLParsing()
        let guide = app.buttons["host-companion-guide"]
        let submit = app.buttons["host-query-submit"]
        let table = app.tables["host-results-list"]
        submit.tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        app.buttons["host-companion-back"].tap()
        XCTAssertTrue(guide.label.contains("A Case Study"))
        submit.tap()
        let empty = table.staticTexts["No records found"]
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        XCTAssertTrue(guide.label.contains("Email"))
        let highlight = table.cells["host-guide-highlight"]
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            highlight.exists && empty.isHittable && highlight.frame.contains(empty.frame)
                && !guide.frame.intersects(highlight.frame)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 5), .completed)
        attachScreenshot("Host - empty matching tool highlighted in PiP")
        guide.press(forDuration: 1)
        app.buttons["Pin to Top"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            highlight.exists && empty.isHittable && !guide.frame.intersects(highlight.frame)
                && highlight.frame.minY > guide.frame.maxY
        }, object: nil)], timeout: 5), .completed)
        app.buttons["host-companion-next"].tap()
        XCTAssertTrue(guide.label.contains("Certificates"))
        app.buttons["host-companion-back"].tap()
        XCTAssertTrue(guide.label.contains("Email"))
        XCTAssertTrue(highlight.waitForExistence(timeout: 5))
    }

    func testHostOnboardingEmptyResponseInHistory() {
        app.launchArguments += ["Host-Demo-Empty-DNS"]
        launchHostWithURLParsing(dnsOnly: true)
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(app.buttons["host-companion-guide"].waitForExistence(timeout: 5))
        app.buttons["host-query-history"].tap()
        XCTAssertTrue(app.staticTexts["1 result"].waitForExistence(timeout: 5))
        app.staticTexts["https://example.com"].firstMatch.tap()
        let saved = app.scrollViews["savedLookupResults"]
        XCTAssertTrue(saved.staticTexts["No records found"].waitForExistence(timeout: 5))
        XCTAssertFalse(saved.staticTexts["Lookup failed"].exists)
        attachScreenshot("Host - empty response in History")
    }

    func testHostOnboardingAllToolsFailedInHistory() {
        app.launchArguments += ["Host-Demo-DNS-Failure"]
        launchHostWithURLParsing(dnsOnly: true)
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(app.buttons["host-companion-guide"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-companion-next"].exists)
        app.buttons["host-expand-onboarding"].tap()
        XCTAssertTrue(app.staticTexts["host-onboarding-query-instruction"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-onboarding-next"].exists)
        app.buttons["host-return-to-results"].tap()
        app.buttons["host-query-history"].tap()
        XCTAssertTrue(app.staticTexts["Lookup failed"].waitForExistence(timeout: 5))
        attachScreenshot("Host - failed lookup in history")
        app.staticTexts["https://example.com"].firstMatch.tap()
        let saved = app.scrollViews["savedLookupResults"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        for text in ["Simple IP Lookup", "Lookup failed", "The request timed out. Try again."] {
            XCTAssertTrue(saved.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists)
        }
        attachScreenshot("Host - reopened failed lookup")
    }

    private func runPersonalParserLookup(_ domain: String) {
        launchHostWithURLParsing()
        app.buttons["host-onboarding-skip"].tap()
        app.sheets["Skip the guide?"].buttons["Skip Guide"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForNonExistence(timeout: 5))
        app.textFields["URL"].clearAndEnterText(domain)
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(app.tables["host-results-list"].staticTexts[domain].waitForExistence(timeout: 5))
    }

    private func toggleParserUsingFilterMenu() {
        app.buttons["host-tool-filter"].tap()
        let parser = app.collectionViews.buttons["Parse URL"].firstMatch
        XCTAssertTrue(parser.waitForExistence(timeout: 5))
        parser.tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.55)).tap()
    }

    private func hideParserUsingFilterMenu() {
        toggleParserUsingFilterMenu()
        XCTAssertTrue(app.staticTexts["All Tools Hidden"].waitForExistence(timeout: 5))
    }

    func testHostOnboardingBrowseToolsKeepsFiltersTemporary() {
        launchHostWithURLParsing()
        browseHostTools()
        hideParserUsingFilterMenu()
        reopenHostGuideFromSettings()
        continueHostWelcomeIfNeeded()
        app.buttons["host-onboarding-skip"].tap()
        app.sheets["Skip the guide?"].buttons["Skip Guide"].firstMatch.tap()
        XCTAssertTrue(app.otherElements["host-tool-Parse URL"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["All Tools Hidden"].exists)
    }

    func testHostOnboardingManageToolsPreservesTheGuideFilter() {
        launchHostWithURLParsing()
        browseHostTools()
        hideParserUsingFilterMenu()
        app.buttons["host-tool-filter"].tap()
        app.buttons["Manage Tools"].tap()
        let toggle = app.switches["host-tool-enabled-Simple IP Lookup"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        app.buttons["close-host-tool-settings"].tap()
        XCTAssertTrue(app.otherElements["host-tool-Simple IP Lookup"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["host-tool-Parse URL"].exists)
        attachScreenshot("Host - temporary filter after enabling another tool")
    }

    func testHostOnboardingGuideFiltersBeforeDemoStayInGuide() {
        runPersonalParserLookup("example.net")
        reopenHostGuideFromSettings(showResults: true)
        XCTAssertTrue(app.buttons["host-use-example"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["URL"].isEnabled)
        hideParserUsingFilterMenu()
        app.closeHostGuide()
        XCTAssertTrue(app.textFields["URL"].isEnabled)
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.net"].waitForExistence(timeout: 5))
        attachScreenshot("Host - personal result after filtering before demo")
    }

    func testHostOnboardingRevealsHiddenPersonalExampleOnlyInGuide() {
        runPersonalParserLookup("example.com")
        hideHostParser(inGuide: false)
        let hidden = app.staticTexts["All Tools Hidden"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 5))
        reopenHostGuideFromSettings(showResults: true)
        XCTAssertTrue(app.buttons["host-companion-next"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        attachScreenshot("Host - guide reuses personally hidden example")
        app.closeHostGuide()
        XCTAssertTrue(hidden.waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["host-tool-Parse URL"].exists)
    }

    func testHostOnboardingRepeatAdoptedExampleRestoresAllTools() {
        runPersonalParserLookup("example.com")
        let submit = app.buttons["host-query-submit"]
        let results = app.tables["host-results-list"]
        reopenHostGuideFromSettings(showResults: true)
        let next = app.buttons["host-companion-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        next.tap()
        let address = results.staticTexts["192.0.2.1"]
        XCTAssertFalse(address.exists)
        submit.tap()
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        attachScreenshot("Host - first repeat of adopted example")
        app.closeHostGuide()
        XCTAssertTrue(address.waitForNonExistence(timeout: 5))
        XCTAssertTrue(results.staticTexts["example.com"].exists)
    }

    func testHostOnboardingFilterAfterClosingReplayPersistsForPersonalLookups() {
        replayHostDemo()
        app.closeHostGuide()
        XCTAssertTrue(app.textFields["URL"].isEnabled)
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["192.0.2.1"].waitForNonExistence(timeout: 5))
        hideHostParser(inGuide: false)
        XCTAssertTrue(app.staticTexts["All Tools Hidden"].waitForExistence(timeout: 5))
        app.textFields["URL"].clearAndEnterText("example.net")
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(app.buttons["Show All Tools"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["host-tool-Parse URL"].exists)
        attachScreenshot("Host - personal visibility after replay")
        app.buttons["Show All Tools"].tap()
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.net"].waitForExistence(timeout: 5))
    }

    func testHostOnboardingReopensAtCaseStudyAfterPersonalLookup() {
        launchHostWithURLParsing()
        let submit = app.buttons["host-query-submit"]
        submit.tap()
        let next = app.buttons["host-companion-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        for _ in 3 ... 6 { next.tap() }
        let field = app.textFields["URL"]
        field.clearAndEnterText("example.net")
        submit.tap()
        let personal = app.tables["host-results-list"].staticTexts["example.net"]
        XCTAssertTrue(personal.waitForExistence(timeout: 5))
        app.closeHostGuide()
        reopenHostGuideFromSettings(showResults: true)
        let example = app.buttons["host-use-example"]
        XCTAssertTrue(example.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["host-companion-guide"].label.contains("A Case Study"))
        XCTAssertFalse(field.isEnabled)
        XCTAssertFalse(next.exists)
        attachScreenshot("Host - reopened case study before a new demo")
        example.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].exists)
        app.closeHostGuide()
        XCTAssertTrue(personal.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "example.net")
    }

    func testHostOnboardingReusesLiveExampleAfterDismissal() {
        replayHostDemo()
        hideHostParser(inGuide: true)
        let submit = app.buttons["host-query-submit"]
        let field = app.textFields["URL"]
        let result = app.tables["host-results-list"].staticTexts["example.com"]
        let finish = app.buttons["host-finish-onboarding"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        app.closeHostGuide()
        XCTAssertTrue(field.isEnabled)
        field.clearAndEnterText("example.com")
        submit.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        reopenHostGuideFromSettings(showResults: true)
        XCTAssertTrue(app.buttons["host-companion-guide"].waitForExistence(timeout: 5))
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertFalse(app.tables["host-results-list"].staticTexts["192.0.2.1"].exists)
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        XCTAssertFalse(field.isEnabled)
        attachScreenshot("Host - existing example after reopening")
    }

    func testHostOnboardingReplayWithAllToolsDisabled() throws {
        launchHostWithURLParsing()
        app.terminate()
        let index = try XCTUnwrap(app.launchArguments.firstIndex(of: "-hostviewmodel.hidden"))
        app.launchArguments[index + 1] = String(app.launchArguments[index + 1].dropLast()) + ",\"Parse URL\")"
        app.launch()
        openVC("Host")
        XCTAssertFalse(app.staticTexts["host-start-title"].exists)
        reopenHostGuideFromSettings()
        continueHostWelcomeIfNeeded()
        XCTAssertTrue(app.staticTexts["host-how-it-works-title"].waitForExistence(timeout: 5))
        browseHostTools()
        XCTAssertTrue(app.staticTexts["No Enabled Tools"].waitForExistence(timeout: 5))
        openVC("Settings")
        openPageSettings("host")
        let replay = app.buttons["host-show-onboarding"]
        XCTAssertTrue(replay.waitForExistence(timeout: 5))
        replay.tap()
        continueHostWelcomeIfNeeded()
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("2 of 7"))
        app.buttons["host-query-submit"].tap()
        let expand = app.buttons["host-expand-onboarding"]
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].exists)
        expand.tap()
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("3 of 7"))
        app.buttons["host-return-to-results"].tap()
        let next = app.buttons["host-companion-next"]
        for _ in 3 ... 6 { next.tap() }
        app.textFields["URL"].clearAndEnterText("example.net")
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(app.staticTexts["No Enabled Tools"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.tables["host-results-list"].staticTexts["example.com"].exists)
        app.buttons["host-companion-back"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        attachScreenshot("Host - Back with all tools disabled")
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        hideHostParser(inGuide: true)
        XCTAssertTrue(app.buttons["Show All Tools"].waitForExistence(timeout: 5))
        attachScreenshot("Host - temporary result hidden after Back")
        app.buttons["Show All Tools"].tap()
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].waitForExistence(timeout: 5))
        next.tap()
        app.closeHostGuide()
        XCTAssertTrue(app.staticTexts["No Enabled Tools"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.tables["host-results-list"].staticTexts["example.com"].exists)
    }

    func testHostOnboardingPiPExampleAdvancesToEmail() {
        launchHostWithURLParsing()
        app.buttons["host-onboarding-skip"].tap()
        app.sheets["Skip the guide?"].buttons["Skip Guide"].firstMatch.tap()
        let field = app.textFields["URL"]
        field.clearAndEnterText("example.com/other")
        app.buttons["host-query-submit"].tap()
        let path = app.tables["host-results-list"].staticTexts["/other"]
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        reopenHostGuideFromSettings(showResults: true)
        let example = app.buttons["host-use-example"]
        XCTAssertTrue(example.waitForExistence(timeout: 5))
        XCTAssertFalse(field.isEnabled)
        XCTAssertEqual(field.value as? String, "example.com")
        XCTAssertFalse(path.exists)
        let next = app.buttons["host-companion-next"]
        XCTAssertFalse(next.exists, "A different path on example.com cannot bypass the demo")
        example.tap()
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].waitForExistence(timeout: 5))
        XCTAssertTrue(example.waitForNonExistence(timeout: 5))
        let guide = app.buttons["host-companion-guide"]
        XCTAssertTrue(guide.label.contains("Email"))
        app.buttons["host-companion-back"].tap()
        XCTAssertTrue(guide.label.contains("A Case Study"))
        XCTAssertFalse(example.exists)
        next.tap()
        XCTAssertTrue(guide.label.contains("Email"))
        next.tap()
        XCTAssertTrue(guide.label.contains("Certificates"))
        app.buttons["host-expand-onboarding"].tap()
        let step = app.staticTexts["host-onboarding-progress"]
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        XCTAssertTrue(step.label.contains("4 of 7"))
        app.buttons["host-onboarding-back"].tap()
        XCTAssertTrue(step.label.contains("3 of 7"))
        XCTAssertEqual(app.staticTexts["host-start-title"].label, "Would you trust an email from this domain?")
        app.buttons["host-onboarding-back"].tap()
        let resume = app.buttons["host-onboarding-next"]
        XCTAssertEqual(resume.label, "Continue to Email")
        XCTAssertFalse(app.staticTexts["host-onboarding-query-instruction"].exists)
        XCTAssertFalse(app.staticTexts["host-guide-run-demo"].exists)
        resume.tap()
        XCTAssertTrue(step.label.contains("3 of 7"))
        XCTAssertFalse(guide.exists, "Continuing with existing results keeps the guide full screen")
        app.buttons["host-return-to-results"].tap()
        app.closeHostGuide()
        XCTAssertEqual(field.value as? String, "example.com/other")
        XCTAssertTrue(field.isEnabled)
    }

    func testHostOnboardingPiPUnlocksOnlyTheFinalPageAndRemembersCompletion() {
        launchHostWithURLParsing()
        app.buttons["host-query-submit"].tap()
        let next = app.buttons["host-companion-next"]
        let back = app.buttons["host-companion-back"]
        let field = app.textFields["URL"]
        let results = app.tables["host-results-list"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        for _ in 3 ... 6 {
            XCTAssertFalse(field.isEnabled)
            XCTAssertEqual(field.value as? String, "example.com")
            XCTAssertFalse(app.buttons["host-query-tools"].exists)
            XCTAssertFalse(app.buttons["host-schedule-query"].exists)
            next.tap()
        }
        XCTAssertFalse(next.exists)
        XCTAssertTrue(field.isEnabled)
        // No tap. The final PiP arrow should focus the field just like Enter My Domain.
        field.typeText("example.net")
        back.tap()
        XCTAssertFalse(field.isEnabled)
        XCTAssertEqual(field.value as? String, "example.com")
        next.tap()
        XCTAssertEqual(field.value as? String, "example.net")
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(results.staticTexts["example.net"].waitForExistence(timeout: 5))
        back.tap()
        XCTAssertFalse(field.isEnabled)
        XCTAssertEqual(field.value as? String, "example.com")
        XCTAssertTrue(results.staticTexts["example.com"].waitForExistence(timeout: 5))
        XCTAssertFalse(results.staticTexts["example.net"].exists)
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        // Repeating the demo adds the disabled fixture tool only to the guide.
        let address = results.staticTexts["192.0.2.1"]
        XCTAssertFalse(address.exists)
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        attachScreenshot("Host - all sections on demo rerun")
        XCTAssertTrue(results.staticTexts["example.com"].waitForExistence(timeout: 5))
        next.tap()
        XCTAssertTrue(field.isEnabled)
        XCTAssertEqual(field.value as? String, "example.net")
        XCTAssertTrue(results.staticTexts["example.net"].waitForExistence(timeout: 5))
        XCTAssertFalse(results.staticTexts["example.com"].exists)
        XCTAssertFalse(address.exists)
        attachScreenshot("Host - personal result after repeating the demo")
        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        openVC("Host")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(field.isEnabled)
        XCTAssertFalse(app.staticTexts["host-start-title"].exists)
    }

    func testHostOnboardingLargeTextKeepsLandscapeControlsAboveKeyboard() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        launchHostWithURLParsing()
        let submit = app.buttons["host-query-submit"]
        submit.tap()
        let next = app.buttons["host-companion-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        for _ in 3 ... 6 { next.tap() }
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        let field = app.textFields["URL"]
        let details = app.buttons["host-companion-paid-tools"]
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.app.frame.width > self.app.frame.height && keyboard.exists
                && details.frame.maxY < keyboard.frame.minY && submit.frame.maxY < keyboard.frame.minY
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 8), .completed)
        XCTAssertGreaterThanOrEqual(field.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        XCTAssertGreaterThan(details.frame.minX, submit.frame.maxX)
        XCTAssertTrue(details.isHittable)
        XCTAssertTrue(submit.isHittable)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Host - landscape keyboard with accessibility text"
        shot.lifetime = .keepAlways
        add(shot)
        field.typeText("example.net")
        XCTAssertEqual(field.value as? String, "example.net")
        XCTAssertLessThan(submit.frame.maxY, keyboard.frame.minY)
        XCTAssertLessThan(details.frame.maxY, keyboard.frame.minY)
    }

    func testHostOnboardingKeepsThePinnedGuideClearOfLookupAndResults() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        launchHostWithURLParsing()
        let guide = app.buttons["host-companion-guide"]
        let back = app.buttons["host-companion-back"]
        let next = app.buttons["host-companion-next"]
        let details = app.buttons["host-companion-paid-tools"]
        let header = app.otherElements["host-tool-Parse URL"]
        let field = app.textFields["URL"]
        let submit = app.buttons["host-query-submit"]
        submit.tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        back.tap()
        guide.press(forDuration: 1)
        app.buttons["Pin to Top"].tap()
        next.tap()
        XCTAssertTrue(guide.label.contains("Email"))
        XCTAssertFalse(app.cells["host-guide-highlight"].exists)
        XCTAssertGreaterThan(header.frame.minY, details.frame.maxY)

        for _ in 3 ... 5 { next.tap() }
        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.app.frame.width > self.app.frame.height
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 5), .completed)
        next.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(guide.label.contains("Enter your domain"))
        XCTAssertTrue(details.isHittable)
        XCTAssertTrue(back.isHittable)
        XCTAssertGreaterThanOrEqual(back.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        XCTAssertGreaterThan(back.frame.minX, field.frame.maxX)
        XCTAssertGreaterThan(details.frame.minX, submit.frame.maxX)
        XCTAssertLessThan(details.frame.maxY, keyboard.frame.minY)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Host - free tools and landscape keyboard"
        shot.lifetime = .keepAlways
        add(shot)
        field.typeText("example.net")
        back.tap()
        XCTAssertFalse(field.isEnabled)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCUIDevice.shared.orientation = .portrait
        next.tap()
        XCTAssertEqual(field.value as? String, "example.net")
        submit.tap()
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.net"].waitForExistence(timeout: 5))
        XCTAssertGreaterThan(header.frame.minY, details.frame.maxY)
        attachScreenshot("Host - personal lookup below the pinned guide")
    }

    func testHostOnboardingSettingsReopensAfterDisablingTheLastTool() {
        launchHostWithURLParsing()
        browseHostTools()
        app.buttons["host-tool-filter"].tap()
        app.buttons["Manage Tools"].tap()
        let parser = app.switches["host-tool-enabled-Parse URL"].firstMatch
        XCTAssertTrue(parser.waitForExistence(timeout: 5))
        parser.tap()
        app.buttons["close-host-tool-settings"].tap()
        XCTAssertTrue(app.staticTexts["No Enabled Tools"].waitForExistence(timeout: 5))
        let field = app.textFields["URL"]
        XCTAssertFalse(field.isEnabled)
        reopenHostGuideFromSettings()
        XCTAssertTrue(app.buttons["host-onboarding-goal-skip"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("1 of 7"))
        XCTAssertFalse(field.exists)
        attachScreenshot("Host - reopening the guide without enabled tools")
        continueHostWelcomeIfNeeded()
        XCTAssertEqual(field.value as? String, "example.com")
        XCTAssertFalse(field.isEnabled)
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].waitForExistence(timeout: 5))
        app.closeHostGuide()
        XCTAssertTrue(app.staticTexts["No Enabled Tools"].waitForExistence(timeout: 5))
    }

    func testHostOnboardingSettingsReopensUsingOnlyTheFreeDemo() {
        launchHostWithURLParsing()
        app.buttons["host-onboarding-skip"].tap()
        app.sheets["Skip the guide?"].buttons["Skip Guide"].firstMatch.tap()
        let field = app.textFields["URL"]
        field.clearAndEnterText("example.net")
        XCTAssertFalse(app.buttons["host-back-to-start"].exists)
        reopenHostGuideFromSettings()
        continueHostWelcomeIfNeeded()
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "example.com")
        XCTAssertFalse(field.isEnabled)
        app.buttons["host-query-submit"].tap()
        let list = app.tables["host-results-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertTrue(list.staticTexts["example.com"].waitForExistence(timeout: 5))
        XCTAssertFalse(list.staticTexts["example.net"].exists)
        app.closeHostGuide()
        XCTAssertEqual(field.value as? String, "example.net", "The demo must preserve the user's draft")
        XCTAssertTrue(field.isEnabled)
    }

    func testHostOnboardingSkipSurvivesRelaunch() {
        launchHostWithURLParsing()
        let skip = app.buttons["host-onboarding-skip"]
        XCTAssertEqual(skip.label, "Skip Guide")
        XCTAssertTrue(skip.isHittable)
        let step = app.staticTexts["host-onboarding-progress"]
        XCTAssertLessThanOrEqual(app.buttons["host-onboarding-back"].frame.maxX, step.frame.minX)
        XCTAssertFalse(step.frame.intersects(skip.frame), "Step and Skip Guide need separate space")
        let skipFrame = skip.frame
        skip.tap()
        let message = app.staticTexts["You can reopen the full guide anytime in Settings → Host → Show Onboarding Again."]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        let confirmation = app.sheets["Skip the guide?"]
        attachScreenshot("Host - Skip Guide confirmation")
        if !app.buttons["Continue Guide"].exists {
            // Accessibility frames omit the popover arrow and the button's padded touch target.
            let frame = confirmation.frame
            XCTAssertTrue(frame.insetBy(dx: -44, dy: -44).intersects(skipFrame),
                          "The popover \(frame) must sit beside the Skip Guide button \(skipFrame)")
        } else {
            XCTAssertGreaterThan(confirmation.frame.minY, app.frame.midY,
                                 "Compact layouts should use the native bottom confirmation sheet")
        }
        if app.buttons["Continue Guide"].exists {
            app.buttons["Continue Guide"].tap()
        } else {
            // Popover confirmations cancel when tapped outside.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        }
        XCTAssertTrue(message.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("2 of 7"))
        XCTAssertFalse(app.textFields["URL"].isEnabled)
        app.buttons["host-onboarding-skip"].tap()
        app.sheets["Skip the guide?"].buttons["Skip Guide"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textFields["URL"].isEnabled)
        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        openVC("Host")
        XCTAssertTrue(app.textFields["URL"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["host-start-title"].exists)
        XCTAssertTrue(app.textFields["URL"].isEnabled)
        XCTAssertFalse(app.buttons["host-back-to-start"].exists)

        openVC("Settings")
        openPageSettings("host")
        app.buttons["host-show-onboarding"].tap()
        continueHostWelcomeIfNeeded()
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("2 of 7"))
        XCTAssertFalse(app.textFields["URL"].isEnabled)
    }

    func testHostOnboardingRestoresPersonalDefaultsAfterDemo() {
        launchHostWithURLParsing(includeReputation: true)
        browseHostTools()
        app.buttons["host-tool-filter"].tap()
        app.buttons["Manage Tools"].tap()
        app.buttons["tool-settings-reputation"].tap()
        app.buttons["tool-option-reputation-mode"].tap()
        app.buttons["Full (2,340 credits)"].tap()
        assertToolCreditCost(2340)
        app.navigationBars["Reputation"].buttons.firstMatch.tap()
        app.buttons["close-host-tool-settings"].tap()
        reopenHostGuideFromSettings()
        continueHostWelcomeIfNeeded()
        let estimate = app.buttons["host-credit-estimate"]
        XCTAssertEqual(estimate.label, "780 credits. Free now.",
                       "The demo compares standard options, while preserving the saved Full option")
        XCTAssertTrue(app.buttons["host-query-submit"].isEnabled, "The reference price must not require a credit balance")
        attachScreenshot("Host - normal demo estimate and free offer")
        estimate.tap()
        XCTAssertTrue(app.staticTexts["Normal lookup estimate"].waitForExistence(timeout: 5))
        app.buttons["close-host-credit-summary"].tap()
        app.buttons["host-query-submit"].tap()
        if app.alerts["Error"].waitForExistence(timeout: 3) { app.alerts["Error"].buttons.firstMatch.tap() }
        let finish = app.buttons["host-finish-onboarding"]
        XCTAssertTrue(finish.waitForExistence(timeout: 10))
        app.closeHostGuide()
        let field = app.textFields["URL"]
        field.clearAndEnterText("example.net")
        XCTAssertEqual(estimate.label, "2,340 credits")
    }

    private func launchHostWithURLParsing(includeReputation: Bool = false, dnsOnly: Bool = false,
                                          discoveryOnly: Bool = false, emptyPurchaseHistory: Bool = false) {
        app.terminate()
        if emptyPurchaseHistory { startEmptyStore() }
        // Most flows need only local URL parsing. The pricing test adds one hosted tool.
        var excludedTools = ["Simple IP Lookup", "Free WHOIS", "WHOIS", "DNS", "Reputation", "Contacts", "Geolocation",
                             "Website Categorization", "Google Web Risk Lookup API", "NSFW Check", "Domain Availability",
                             "Reverse IP", "Reverse MX", "Reverse NS", "Reverse DNS", "Reverse WHOIS", "Subdomains",
                             "Domains & Subdomains Discovery", "IP Netblocks", "SSL Certificates", "Threat Intelligence",
                             "Website Screenshot", "Domain Info", "VPN & Proxy Detection", "Website Technologies", "Typosquatting"]
        if includeReputation { excludedTools.removeAll { $0 == "Reputation" } }
        if dnsOnly {
            app.launchArguments.append("Host-Fixture-DNS")
            excludedTools.removeAll { $0 == "Simple IP Lookup" }
            excludedTools.append("Parse URL")
        }
        if discoveryOnly {
            excludedTools.removeAll { $0 == "Domains & Subdomains Discovery" }
            excludedTools.append("Parse URL")
        }
        let disabled = "(" + excludedTools.map { "\"" + $0 + "\"" }.joined(separator: ",") + ")"
        app.launchArguments += ["-hostviewmodel.hidden", disabled, "Host-Local-Demo"]
        app.launch()
        openVC("Host")
    }

    private func scrollHostOnboardingTo(_ element: XCUIElement, requiresFullVisibility: Bool = true) {
        let field = app.textFields["URL"]
        let fieldExists = field.exists
        let goalActions = app.otherElements["host-onboarding-goal-actions"]
        let hasGoalActions = goalActions.exists
        let header = app.otherElements["host-onboarding-header"]
        let hasHeader = header.exists
        let scrollView = app.scrollViews["host-onboarding-scroll"]
        let scrollsHeader = scrollView.otherElements["host-onboarding-header"].exists
        let top = hasHeader && !scrollsHeader ? header.frame.maxY + 16
            : app.navigationBars["Host Guide"].frame.maxY + (scrollsHeader ? 8 : 32)
        // The scroll view extends behind the guide. Start above the whole caption
        // and lookup bar so the gesture always lands in the reading area.
        let caption = app.staticTexts["host-onboarding-query-instruction"]
        let visibleBottom: CGFloat
        if fieldExists {
            let barTop = caption.exists ? caption.frame.minY - 20 : field.frame.minY - 12
            visibleBottom = min(scrollView.frame.maxY, barTop)
        } else {
            visibleBottom = hasGoalActions ? goalActions.frame.minY : app.frame.maxY - 90
        }
        let bottom = visibleBottom - (scrollsHeader ? 8 : 32)
        let maxDistance = min(240, (bottom - top) * 0.6)
        let visibleTop = top - (scrollsHeader ? 0 : 32)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0 ..< 30 {
            if hasGoalActions, element.isHittable, goalActions.frame.contains(element.frame) { return }
            if hasHeader, !scrollsHeader, element.isHittable, header.frame.contains(element.frame) { return }
            let frame = element.frame
            let fitsInViewport = frame.height <= visibleBottom - top
            // Oversized controls need their tap center clear of both pinned surfaces.
            let isVisible = fitsInViewport ? frame.minY >= visibleTop && frame.maxY < visibleBottom
                : frame.midY >= top && frame.midY < visibleBottom - 16
            if element.isHittable, !requiresFullVisibility || isVisible { return }
            let targetY = fitsInViewport ? frame.minY : frame.midY
            let scrollDown = element.exists && !frame.isEmpty && targetY < visibleTop
            // A full drag can skip past the reading area in landscape at accessibility sizes.
            let centerOffset = abs(frame.midY - (top + visibleBottom) / 2)
            let distance = scrollsHeader && fitsInViewport ? min(maxDistance, max(20, centerOffset)) : maxDistance
            // Very large text can make a single paragraph taller than the entire phone.
            let farAway = !requiresFullVisibility && frame.minY > visibleBottom + app.frame.height
            origin.withOffset(CGVector(dx: app.frame.midX, dy: scrollDown ? top : bottom))
                .press(forDuration: 0.05,
                       thenDragTo: origin.withOffset(CGVector(dx: app.frame.midX, dy: scrollDown ? top + distance : bottom - distance)),
                       withVelocity: farAway ? .fast : .slow, thenHoldForDuration: farAway ? 0 : 0.2)
        }
        XCTAssertTrue(element.isHittable, "Onboarding control frame: \(element.frame)")
    }

    private func reopenHostGuideFromSettings(showResults: Bool = false) {
        openVC("Settings")
        openPageSettings("host")
        app.buttons["host-show-onboarding"].tap()
        XCTAssertTrue(app.buttons["host-onboarding-goal-skip"].waitForExistence(timeout: 5))
        if showResults {
            continueHostWelcomeIfNeeded()
            app.buttons["host-return-to-results"].tap()
            XCTAssertTrue(app.buttons["host-companion-guide"].waitForExistence(timeout: 5))
        }
    }

    private func continueHostWelcomeIfNeeded() {
        let skip = app.buttons["host-onboarding-goal-skip"]
        guard skip.exists else { return }
        scrollHostOnboardingTo(skip)
        skip.tap()
    }

    private func browseHostTools() {
        if !app.staticTexts["host-start-title"].exists { return }
        let button = app.buttons["host-browse-tools"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    private func advanceHostOnboarding() {
        if app.staticTexts["host-onboarding-progress"].label.contains("2 of 7") {
            app.buttons["host-query-submit"].tap()
            let compare = app.buttons["host-companion-paid-tools"]
            XCTAssertTrue(compare.waitForExistence(timeout: 5))
            compare.tap()
            return
        }
        let next = app.buttons["host-onboarding-next"]
        scrollHostOnboardingTo(next)
        next.tap()
    }

    func testHostInteractiveOnboardingPreviewsPaidDataWithoutChangingFreeChoice() {
        launchHostWithURLParsing()
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("2 of 7"))
        advanceHostOnboarding()
        let questions = ["Would you trust an email from this domain?", "What can HTTPS tell you?",
                         "Who provides the infrastructure?", "What else exists under this domain?"]
        for (index, question) in questions.enumerated() {
            XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("\(index + 3) of 7"))
            XCTAssertEqual(app.staticTexts["host-start-title"].label, question)
            XCTAssertFalse(app.staticTexts["host-how-it-works-title"].exists, "The explanation belongs only on the demo page")
            XCTAssertFalse(app.staticTexts["host-onboarding-query-instruction"].exists)
            let preview = app.switches["host-onboarding-preview-paid"]
            XCTAssertTrue(preview.waitForExistence(timeout: 5))
            XCTAssertEqual(preview.value as? String, "0", "Each investigation starts with the basic result")
            XCTAssertTrue(app.staticTexts["host-onboarding-example"].label.contains("example.com"))
            XCTAssertFalse(app.buttons["host-onboarding-example"].exists, "There is only one free example")
            XCTAssertFalse(app.textFields["URL"].isEnabled, "Every demo investigation stays on example.com")
            scrollHostOnboardingTo(preview)
            preview.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            XCTAssertEqual(preview.value as? String, "1")
            XCTAssertEqual(app.staticTexts["host-onboarding-query-domain"].label, "example.com")
            XCTAssertTrue(app.buttons["host-limited-data-warning"].exists, "Revealing data must preserve the free-only selection")
            attachScreenshot("Host - investigation \(index + 1)")
            if index == 1 {
                app.buttons["host-return-to-results"].tap()
                XCTAssertTrue(app.buttons["host-expand-onboarding"].waitForExistence(timeout: 5))
                app.buttons["host-expand-onboarding"].tap()
                XCTAssertEqual(app.staticTexts["host-start-title"].label, question, "The floating guide retains the current investigation")
            }
            advanceHostOnboarding()
        }
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("7 of 7"))
        XCTAssertTrue(app.staticTexts["host-onboarding-paid-estimate"].exists)
        XCTAssertTrue(app.textFields["URL"].isEnabled)
        let back = app.buttons["host-onboarding-back"]
        scrollHostOnboardingTo(back)
        back.tap()
        XCTAssertEqual(app.staticTexts["host-start-title"].label, questions.last)
        XCTAssertEqual(app.staticTexts["host-onboarding-query-domain"].label, "example.com")
        advanceHostOnboarding()
        let free = app.buttons["host-onboarding-continue-free"]
        scrollHostOnboardingTo(free)
        free.tap()
        XCTAssertFalse(app.staticTexts["host-start-title"].exists)
        XCTAssertTrue(app.buttons["host-limited-data-warning"].exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-companion-guide"].exists, "Choosing free tools must not submit a lookup")
    }

    func testHostStartIntroducesLookupWithoutRunningIt() {
        openVC("Host")
        let start = app.staticTexts["host-start-title"]
        let field = app.textFields["URL"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertEqual(start.label, "A Case Study")
        let domain = app.staticTexts["host-onboarding-demo-domain"]
        XCTAssertEqual(domain.label, "example.com")
        XCTAssertLessThanOrEqual(start.frame.maxY, domain.frame.minY)
        XCTAssertLessThanOrEqual(domain.frame.maxY, app.staticTexts["host-onboarding-demo-introduction"].frame.minY)
        XCTAssertFalse(app.buttons["host-query-history"].isEnabled)
        XCTAssertFalse(app.buttons["host-tool-filter"].isEnabled)
        XCTAssertFalse(app.otherElements["host-tool-Simple IP Lookup"].exists)
        XCTAssertFalse(app.buttons["host-back-to-start"].exists)
        XCTAssertTrue(app.buttons["host-credit-estimate"].label.contains("credits"))
        XCTAssertFalse(app.buttons["host-credit-estimate"].label.contains("Normally"))
        XCTAssertTrue(app.buttons["host-credit-estimate"].label.contains("Free now"))
        XCTAssertFalse(app.staticTexts["Free demo"].exists, "Free pricing belongs in the query bar")
        attachScreenshot("Host - focused start page")

        XCTAssertEqual(field.value as? String, "example.com")
        XCTAssertFalse(field.isEnabled, "The initial demo uses only example.com")
        XCTAssertFalse(app.buttons["host-onboarding-next"].exists, "Lookup is the only way to reach step 3")
        XCTAssertFalse(app.buttons["host-onboarding-own-domain"].exists)
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        XCTAssertTrue(app.staticTexts["host-onboarding-query-instruction"].exists)
        XCTAssertFalse(app.buttons["host-companion-guide"].exists)
        XCTAssertTrue(start.exists, "Showing the demo must not submit a lookup")
        XCTAssertTrue(app.staticTexts["host-how-it-works-title"].exists)
        XCTAssertTrue(app.staticTexts["host-guide-run-demo"].label.contains("Enter your domain on the last page."))
        XCTAssertFalse(app.buttons["host-onboarding-more"].exists)
        XCTAssertTrue(app.navigationBars["Host Guide"].buttons["host-browse-tools"].exists)
        let prompt = app.staticTexts["host-onboarding-query-instruction"]
        XCTAssertLessThan(prompt.frame.maxY, app.buttons["host-query-submit"].frame.minY)
        XCTAssertFalse(app.scrollViews["host-onboarding-scroll"].staticTexts["host-onboarding-query-instruction"].exists,
                       "The demo prompt must float outside the scrolling explanations")
        attachScreenshot("Host - inline guide and anchored demo prompt")

        browseHostTools()
        XCTAssertTrue(app.otherElements["host-tool-Simple IP Lookup"].waitForExistence(timeout: 5))
        XCTAssertFalse(start.exists)
        XCTAssertFalse(prompt.exists)
        XCTAssertFalse(app.staticTexts["host-how-it-works-title"].exists)
        XCTAssertTrue(app.buttons["host-query-history"].isEnabled)
        XCTAssertTrue(app.buttons["host-tool-filter"].isEnabled)
        reopenHostGuideFromSettings()
        continueHostWelcomeIfNeeded()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-query-history"].isEnabled)
        XCTAssertFalse(app.buttons["host-tool-filter"].isEnabled)
        XCTAssertTrue(app.staticTexts["host-how-it-works-title"].exists)
        XCTAssertEqual(field.value as? String, "example.com")
        openVC("Ping")
        openVC("Host")
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "example.com")
    }

    func testLocalHostKeepsBasicResultsWithoutOfferingPaidChecks() {
        app.launchArguments += ["-host.onboarding.completed", "YES", "-host.onboarding.goal", "troubleshoot"]
        launchHostWithURLParsing(dnsOnly: true, emptyPurchaseHistory: true)
        let field = app.textFields["URL"]
        field.tap()
        field.typeText("localhost")
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(app.staticTexts["192.0.2.1"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["host-check-question"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["host-limited-data-warning"].exists)
    }

    func testHostMoreChecksRepeatsAfterThreeBasicLookups() {
        app.launchArguments += ["-host.onboarding.completed", "YES", "-host.onboarding.goal", "troubleshoot"]
        launchHostWithURLParsing(dnsOnly: true, emptyPurchaseHistory: true)
        let field = app.textFields["URL"]
        let query = app.buttons["host-query-submit"]
        let more = app.buttons["host-limited-data-warning"]
        let question = app.staticTexts["host-check-question"]
        let close = app.buttons["host-check-close"]
        XCTAssertEqual(more.label, "More checks")
        field.tap()
        field.typeText("example.net")
        query.tap()
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        XCTAssertTrue(question.label.contains("certificate"))
        let plans = app.buttons["host-check-plans"]
        if plans.exists {
            XCTAssertTrue(plans.isHittable)
            XCTAssertLessThanOrEqual(plans.frame.maxY, close.frame.minY)
        }
        attachScreenshot("Host - certificate offer after basic lookup")
        close.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 3))
        for _ in 0 ..< 2 {
            query.tap()
            XCTAssertFalse(question.waitForExistence(timeout: 2))
        }
        query.tap()
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        close.tap()
        more.tap()
        XCTAssertTrue(question.waitForExistence(timeout: 3))
        app.buttons["host-other-checks"].tap()
        app.buttons["host-check-dns"].tap()
        XCTAssertTrue(question.label.contains("email"))
        close.tap()
        XCTAssertTrue(query.isEnabled)
        XCTAssertEqual(field.value as? String, "example.net")
        XCTAssertTrue(more.exists)
    }

    func testHostOneTimeBasicLookupKeepsMoreChecksAndNextPaidEstimate() {
        runOneTimeBasicLookup()
        let more = app.buttons["host-limited-data-warning"]
        let question = app.staticTexts["host-check-question"]
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        app.buttons["host-check-close"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 3))
        XCTAssertEqual(app.buttons["host-credit-estimate"].label, "780 credits")
        XCTAssertTrue(more.isHittable)
        more.tap()
        XCTAssertTrue(question.waitForExistence(timeout: 3))
        app.buttons["host-check-close"].tap()
        app.textFields["URL"].clearAndEnterText("example.org")
        XCTAssertFalse(more.exists)
    }

    func testHostCreditSummaryCancelsDelayedCheckOffer() {
        app.launchArguments.append("Host-Delayed-Checks")
        runOneTimeBasicLookup()
        let estimate = app.buttons["host-credit-estimate"]
        XCTAssertTrue(estimate.waitForExistence(timeout: 4))
        estimate.tap()
        let close = app.buttons["close-host-credit-summary"]
        let question = app.staticTexts["host-check-question"]
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        XCTAssertFalse(question.waitForExistence(timeout: 9))
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertFalse(question.waitForExistence(timeout: 2))
        app.buttons["host-limited-data-warning"].tap()
        XCTAssertTrue(question.waitForExistence(timeout: 4))
    }

    private func openBasicResultMenuBeforeOffer() {
        app.launchArguments += ["-host.onboarding.completed", "YES", "-host.onboarding.goal", "troubleshoot",
                                "Host-Delayed-Checks"]
        launchHostWithURLParsing(dnsOnly: true, emptyPurchaseHistory: true)
        let field = app.textFields["URL"]
        field.tap()
        field.typeText("example.net")
        app.buttons["host-query-submit"].tap()
        app.otherElements["host-tool-Simple IP Lookup"].press(forDuration: 1)
    }

    func testHostFocusCancelsDelayedCheckOfferUntilNextLookup() {
        openBasicResultMenuBeforeOffer()
        app.buttons["Focus"].firstMatch.tap()
        let focused = app.navigationBars["Simple IP Lookup"]
        let question = app.staticTexts["host-check-question"]
        XCTAssertTrue(focused.waitForExistence(timeout: 4))
        XCTAssertFalse(question.waitForExistence(timeout: 9))
        XCTAssertTrue(focused.buttons.firstMatch.isHittable)
        focused.buttons.firstMatch.tap()
        XCTAssertFalse(question.waitForExistence(timeout: 2))

        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(question.waitForExistence(timeout: 12), "An interrupted offer should still be due")
    }

    func testHostHidingLastResultSuppressesDelayedCheckOffer() {
        openBasicResultMenuBeforeOffer()
        app.buttons["Hide Tool"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["All Tools Hidden"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["host-check-question"].waitForExistence(timeout: 9))
    }

    private func runOneTimeBasicLookup() {
        app.launchArguments += ["-host.onboarding.completed", "YES", "-host.onboarding.goal", "troubleshoot"]
        launchHostWithURLParsing(includeReputation: true, dnsOnly: true, emptyPurchaseHistory: true)
        let field = app.textFields["URL"]
        let query = app.buttons["host-query-submit"]
        let more = app.buttons["host-limited-data-warning"]
        let estimate = app.buttons["host-credit-estimate"]
        field.tap()
        field.typeText("example.net")
        XCTAssertEqual(estimate.label, "780 credits")
        app.buttons["host-query-tools"].tap()
        toggleSwitch(app.switches["host-query-tool-enabled-Reputation"])
        app.buttons["close-host-query-tools"].tap()
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        XCTAssertTrue(query.isEnabled)
        query.tap()
    }

    private func checkHostPlansEstimate() {
        XCTAssertTrue(app.navigationBars["NetUtils Credits"].waitForExistence(timeout: 5))
        let header = app.tables.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Up to 4,250 credits")
        ).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 5))
    }

    func testHostToolOnboardingExplainsCoverageAndRestoresAllTools() {
        openVC("Host")
        browseHostTools()
        app.buttons["host-tool-filter"].tap()
        XCTAssertFalse(app.buttons["Host Guide"].exists)
        let choices = app.buttons["host-choose-tool-preset"]
        XCTAssertEqual(choices.label, "Tools & Credits")
        choices.tap()
        XCTAssertTrue(app.navigationBars["Tools & Credits"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["host-tool-upgrade-offer"].exists)
        XCTAssertTrue(app.buttons["host-onboarding-plans"].isHittable, "The purchase action should be visible without scrolling")
        attachScreenshot("Host - paid tools upsell")
        let paidEstimate = app.staticTexts["host-onboarding-paid-estimate"]
        for _ in 0 ..< 6 where !paidEstimate.isHittable { app.swipeUp() }
        XCTAssertTrue(paidEstimate.exists)
        attachScreenshot("Host - paid tool coverage and estimate")
        let free = app.buttons["host-use-free-tools"]
        for _ in 0 ..< 6 where !free.isHittable { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["Free Tools"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "DNS filtering is a basic check")).firstMatch.exists)
        attachScreenshot("Host - free tool coverage and credits")
        free.tap()
        reopenHostGuideFromSettings()
        continueHostWelcomeIfNeeded()
        let warning = app.buttons["host-limited-data-warning"]
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        XCTAssertTrue((warning.value as? String)?.contains("Free now") == true)
        XCTAssertFalse(app.buttons["host-credit-estimate"].exists)
        XCTAssertTrue(app.staticTexts["host-start-title"].exists, "Selecting tools must not run a lookup")
        attachScreenshot("Host - more checks replaces credit indicator")

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        openVC("Host")
        XCTAssertTrue(warning.waitForExistence(timeout: 5), "The free selection must persist")
        warning.tap()
        XCTAssertTrue(app.navigationBars["Tools & Credits"].waitForExistence(timeout: 5))
        app.buttons["host-onboarding-plans"].tap()
        checkHostPlansEstimate()
        app.buttons["close-host-onboarding-plans"].tap()
        let all = app.buttons["host-use-all-tools"]
        XCTAssertTrue(all.isHittable)
        all.tap()
        XCTAssertTrue(warning.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["host-credit-estimate"].label.contains("Free now"),
                      "A cached lookup still includes paid services' data without a warning")
    }

    func testHostExpandedOnboardingOffersPlansAndEnablesPaidTools() {
        launchHostWithURLParsing()
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(app.buttons["host-expand-onboarding"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-minimize-onboarding"].exists)
        app.buttons["host-expand-onboarding"].tap()
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["host-limited-data-warning"].exists)
        for _ in 0 ..< 4 { advanceHostOnboarding() }
        let plans = app.buttons["host-onboarding-plans"]
        scrollHostOnboardingTo(plans)
        attachScreenshot("Host - paid data benefits and purchase action")
        plans.tap()
        checkHostPlansEstimate()
        XCTAssertTrue(app.cells["credits.tier1"].waitForExistence(timeout: 10))
        let monthly = app.cells["credits.monthly"]
        for _ in 0 ..< 4 where !monthly.isHittable { app.tables.firstMatch.swipeUp() }
        XCTAssertTrue(monthly.exists)
        attachScreenshot("Host - credit packs and subscriptions from onboarding")
        app.buttons["close-host-onboarding-plans"].tap()
        XCTAssertTrue(app.buttons["host-limited-data-warning"].exists, "Viewing plans must preserve the free choice")
        let enable = app.buttons["host-enable-paid-tools"]
        scrollHostOnboardingTo(enable)
        enable.tap()
        XCTAssertTrue(app.buttons["host-limited-data-warning"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["host-start-title"].exists, "Enabling tools must not run a lookup")
        XCTAssertTrue(app.buttons["host-credit-estimate"].label.contains("0 credits (cached)"))
        app.buttons["host-return-to-results"].tap()
        XCTAssertTrue(app.buttons["host-companion-guide"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-companion-paid-tools"].exists)
        XCTAssertFalse(app.buttons["host-use-example"].exists)
    }

    func testHostSettingsReplayFullOnboardingAfterFinishingIt() {
        launchHostWithURLParsing()
        let field = app.textFields["URL"]
        XCTAssertEqual(field.value as? String, "example.com")
        XCTAssertFalse(field.isEnabled)
        app.buttons["host-query-submit"].tap()
        let result = app.otherElements["host-tool-Parse URL"]
        let companion = app.buttons["host-companion-guide"]
        XCTAssertTrue(companion.waitForExistence(timeout: 5))
        let address = app.tables["host-results-list"].staticTexts["192.0.2.1"]
        XCTAssertFalse(address.exists)
        XCTAssertTrue(app.buttons["host-limited-data-warning"].exists)
        attachScreenshot("Host - selected sections on first demo")
        app.buttons["host-finish-onboarding"].tap()
        let message = app.staticTexts["You can reopen the full guide anytime in Settings → Host → Show Onboarding Again."]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(companion.exists)
        attachScreenshot("Host - Close Guide confirmation")
        if app.buttons["Continue Guide"].exists {
            app.buttons["Continue Guide"].tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        }
        XCTAssertTrue(message.waitForNonExistence(timeout: 5))
        XCTAssertTrue(companion.exists)
        app.closeHostGuide()
        XCTAssertFalse(companion.exists)

        openVC("Settings")
        openPageSettings("host")
        let replay = app.buttons["host-show-onboarding"]
        XCTAssertTrue(replay.waitForExistence(timeout: 5))
        attachScreenshot("Host Settings - Show Onboarding Again")
        replay.tap()
        continueHostWelcomeIfNeeded()

        let start = app.staticTexts["host-start-title"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertFalse(companion.exists)
        XCTAssertTrue(result.waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(field.value as? String, "example.com")
        XCTAssertTrue(app.staticTexts["host-onboarding-progress"].label.contains("2 of 7"))
        attachScreenshot("Host - full onboarding replayed from Settings")

        XCTAssertFalse(field.isEnabled)
        XCTAssertEqual(app.buttons["host-onboarding-next"].label, "Continue to Email")
        XCTAssertFalse(app.staticTexts["host-onboarding-query-instruction"].exists)
        XCTAssertTrue(start.exists, "Reopening the guide must not submit another lookup")
        XCTAssertTrue(app.staticTexts["host-how-it-works-title"].exists)
        app.buttons["host-query-submit"].tap()
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].waitForExistence(timeout: 5))
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        XCTAssertTrue(app.cells["host-guide-highlight"].waitForExistence(timeout: 5))
        attachScreenshot("Host - restored sections after Settings replay")
        XCTAssertFalse(start.exists)
        XCTAssertTrue(companion.exists)
        XCTAssertFalse(app.buttons["host-use-example"].exists, "Replaying onboarding must not offer the example already being viewed")

        openVC("Settings")
        openPageSettings("host")
        replay.tap()
        continueHostWelcomeIfNeeded()
        XCTAssertTrue(start.waitForExistence(timeout: 5), "The full introduction can be replayed repeatedly")
        app.buttons["host-return-to-results"].tap()
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].waitForExistence(timeout: 5))
        app.buttons["host-query-history"].tap()
        XCTAssertTrue(app.staticTexts["https://example.com"].firstMatch.waitForExistence(timeout: 5))
    }

    func testHostStartKeepsOnboardingBesideResultsAndQueriesTheFreeExample() {
        launchHostWithURLParsing()
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForExistence(timeout: 5))
        let field = app.textFields["URL"]
        XCTAssertEqual(field.value as? String, "example.com")
        XCTAssertFalse(field.isEnabled)
        browseHostTools()
        XCTAssertFalse(field.isEnabled, "Browsing tools must not unlock the demo")
        XCTAssertEqual(field.value as? String, "example.com")
        let submit = app.buttons["host-query-submit"]
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        let result = app.otherElements["host-tool-Parse URL"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["host-start-title"].exists)
        XCTAssertFalse(app.buttons["host-back-to-start"].exists)
        let guide = app.buttons["host-companion-guide"]
        XCTAssertTrue(guide.waitForExistence(timeout: 5), "Onboarding must stay available beside lookup results")
        XCTAssertTrue(guide.label.contains("Email"))
        XCTAssertEqual(field.value as? String, "example.com")
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].waitForExistence(timeout: 5))
        XCTAssertFalse(field.isEnabled)
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "host-example-")).firstMatch.exists)
        let expand = app.buttons["host-expand-onboarding"]
        var previousFrame = CGRect.null
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = expand.frame
            defer { previousFrame = frame }
            return expand.isHittable && frame == previousFrame && frame.maxY < field.frame.minY
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
        attachScreenshot("Host - free example beside onboarding")

        expand.tap()
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForExistence(timeout: 5))
        XCTAssertFalse(guide.exists)
        app.buttons["host-return-to-results"].tap()
        openVC("Ping")
        openVC("Host")
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(guide.exists)
        XCTAssertFalse(field.isEnabled)
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        XCTAssertFalse(app.buttons["host-minimize-onboarding"].exists)
        app.closeHostGuide()
        XCTAssertFalse(guide.exists)
        XCTAssertTrue(field.isEnabled)
        reopenHostGuideFromSettings(showResults: true)
        continueHostWelcomeIfNeeded()
        XCTAssertTrue(guide.exists, "The guide can be reopened after finishing onboarding")
        XCTAssertFalse(field.isEnabled)
        guide.tap()
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForExistence(timeout: 5))
        app.buttons["host-return-to-results"].tap()
        app.buttons["host-query-history"].tap()
        XCTAssertTrue(app.staticTexts["https://example.com"].firstMatch.waitForExistence(timeout: 5))
    }

    func testHostOnboardingDragsAndPinsAboveResults() {
        launchHostWithURLParsing()
        XCTAssertTrue(app.navigationBars["Host Guide"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-query-history"].isEnabled)
        XCTAssertFalse(app.buttons["host-tool-filter"].isEnabled)
        app.buttons["host-query-submit"].tap()
        let guide = app.buttons["host-companion-guide"]
        let continueGuide = app.buttons["host-companion-paid-tools"]
        let field = app.textFields["URL"]
        let result = app.otherElements["host-tool-Parse URL"]
        let navigationBar = app.navigationBars["Host Information"]
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        XCTAssertTrue(navigationBar.exists)
        XCTAssertTrue(app.buttons["host-query-history"].isEnabled)
        XCTAssertTrue(app.buttons["host-tool-filter"].isEnabled)
        XCTAssertEqual(guide.value as? String, "Pinned to Bottom")
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        XCTAssertLessThan(continueGuide.frame.maxY, field.frame.minY)
        XCTAssertGreaterThan(continueGuide.frame.maxY, field.frame.minY - 64, "The bottom pin must sit beside the lookup bar")
        let initialGuideY = guide.frame.minY
        let initialResultY = result.frame.minY

        let bottomStart = guide.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        bottomStart.press(forDuration: 0.1,
                          thenDragTo: bottomStart.withOffset(CGVector(dx: 0, dy: -64)),
                          withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertEqual(guide.value as? String, "Pinned to Bottom")
        let bottomSettled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(guide.frame.minY - initialGuideY) <= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [bottomSettled], timeout: 5), .completed)
        XCTAssertEqual(guide.frame.minY, initialGuideY, accuracy: 2, "A short drag must settle back at the same edge")
        XCTAssertFalse(app.staticTexts["host-start-title"].exists, "A short drag must not expand the guide")

        bottomStart.press(forDuration: 0.1,
                          thenDragTo: bottomStart.withOffset(CGVector(dx: 0, dy: navigationBar.frame.maxY + 40 - bottomStart.screenPoint.y)),
                          withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        XCTAssertEqual(guide.value as? String, "Pinned to Top")
        XCTAssertGreaterThanOrEqual(guide.frame.minY, navigationBar.frame.maxY)
        XCTAssertLessThan(guide.frame.minY, navigationBar.frame.maxY + 32, "The top pin must sit beside the navigation bar")
        XCTAssertLessThan(guide.frame.minY, initialGuideY - 100)
        XCTAssertGreaterThan(result.frame.minY, continueGuide.frame.maxY, "Keep the first result below the pinned guide")
        XCTAssertFalse(app.navigationBars["Host Guide"].exists, "Dragging must not open the guide")
        attachScreenshot("Host - guide pinned to top")

        XCTAssertEqual(field.value as? String, "example.com")
        XCTAssertEqual(guide.value as? String, "Pinned to Top")
        app.buttons["host-expand-onboarding"].tap()
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Host Guide"].exists)
        XCTAssertFalse(app.buttons["host-query-history"].isEnabled)
        XCTAssertFalse(app.buttons["host-tool-filter"].isEnabled)
        XCTAssertTrue(app.switches["host-onboarding-preview-paid"].exists)
        attachScreenshot("Host - full onboarding from the expand button")
        app.buttons["host-return-to-results"].tap()
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["host-query-history"].isEnabled)
        XCTAssertTrue(app.buttons["host-tool-filter"].isEnabled)
        openVC("Ping")
        openVC("Host")
        XCTAssertEqual(guide.value as? String, "Pinned to Top", "Keep the pin when returning to Host")

        let topStart = guide.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let topGuideY = guide.frame.minY
        topStart.press(forDuration: 0.1,
                       thenDragTo: topStart.withOffset(CGVector(dx: 0, dy: 64)),
                       withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertEqual(guide.value as? String, "Pinned to Top")
        let topSettled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(guide.frame.minY - topGuideY) <= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [topSettled], timeout: 5), .completed)
        XCTAssertEqual(guide.frame.minY, topGuideY, accuracy: 2, "A short drag must settle back at the same edge")

        topStart.press(forDuration: 0.1,
                       thenDragTo: topStart.withOffset(CGVector(dx: 0, dy: field.frame.minY - 44 - topStart.screenPoint.y)),
                       withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertEqual(guide.value as? String, "Pinned to Bottom")
        XCTAssertFalse(app.buttons["host-minimize-onboarding"].exists)
        XCTAssertEqual(result.frame.minY, initialResultY, accuracy: 2, "Release the space above the first result")
        XCTAssertTrue(continueGuide.isHittable)
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["example.com"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-use-example"].exists)
        XCTAssertLessThan(continueGuide.frame.maxY, field.frame.minY)
        attachScreenshot("Host - guide pinned to bottom")

        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.app.frame.width > self.app.frame.height }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 5), .completed)
        XCTAssertTrue(guide.isHittable)
        XCTAssertTrue(continueGuide.isHittable)
        XCTAssertGreaterThanOrEqual(guide.frame.minY, navigationBar.frame.maxY)
        XCTAssertLessThan(continueGuide.frame.maxY, field.frame.minY)
        XCTAssertGreaterThan(continueGuide.frame.maxY, field.frame.minY - 64)
        XCTAssertEqual(guide.value as? String, "Pinned to Bottom")
        let landscapeScreenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscapeScreenshot.name = "Host - pinned guide in landscape"
        landscapeScreenshot.lifetime = .keepAlways
        add(landscapeScreenshot)
        XCUIDevice.shared.orientation = .portrait
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in self.app.frame.height > self.app.frame.width }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 5), .completed)

        guide.press(forDuration: 1)
        app.buttons["Pin to Top"].tap()
        XCTAssertEqual(guide.value as? String, "Pinned to Top")
    }

    func testHostStartAndGuideSupportLargeText() {
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        openVC("Host")
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["host-start-title"].label, "A Case Study")
        let field = app.textFields["URL"]
        let content = app.tables["host-results-list"]
        XCTAssertTrue(app.navigationBars["Host Guide"].waitForExistence(timeout: 5))
        let back = app.buttons["host-onboarding-back"]
        XCTAssertTrue(back.isHittable)
        let skip = app.buttons["host-onboarding-skip"]
        XCTAssertEqual(skip.label, "Skip Guide")
        XCTAssertTrue(skip.isHittable, "Skip Guide remains available at the largest text size")
        let step = app.staticTexts["host-onboarding-progress"]
        XCTAssertLessThanOrEqual(back.frame.maxX, step.frame.minX)
        XCTAssertFalse(step.frame.intersects(skip.frame))
        let backY = back.frame.minY
        let lastStep = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Compare the free example")).firstMatch
        scrollHostOnboardingTo(lastStep, requiresFullVisibility: false)
        XCTAssertTrue(lastStep.isHittable)
        XCTAssertTrue(back.isHittable, "Back remains available after scrolling the guide")
        XCTAssertEqual(back.frame.minY, backY, accuracy: 2)
        XCTAssertTrue(app.staticTexts["host-onboarding-query-instruction"].exists)
        XCTAssertTrue(app.navigationBars["Host Guide"].buttons["host-browse-tools"].isHittable)
        attachScreenshot("Host - inline guide and demo arrow with accessibility text")

        // Return through welcome to reset the demo page after checking pinned navigation.
        back.tap()
        continueHostWelcomeIfNeeded()

        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.app.frame.width > self.app.frame.height
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 5), .completed)
        let instruction = app.staticTexts["host-onboarding-query-instruction"]
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertFalse(instruction.exists, "The large callout must not cover the domain field in compact landscape")
        } else {
            XCTAssertTrue(instruction.exists, "iPad has room to keep the callout in landscape")
            XCTAssertLessThanOrEqual(instruction.frame.maxY, field.frame.minY,
                                     "Keep the callout above the domain field")
        }
        XCTAssertTrue(app.buttons["host-credit-estimate"].label.contains("Free now"))
        XCTAssertTrue(app.buttons["host-query-submit"].isHittable, "The arrow must not intercept Lookup")
        var previousFrame = CGRect.null
        let landscapeSettled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = self.app.buttons["host-query-submit"].frame
            defer { previousFrame = frame }
            return frame == previousFrame && self.app.frame.contains(frame)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [landscapeSettled], timeout: 5), .completed)
        if UIDevice.current.userInterfaceIdiom == .phone {
            let domain = app.staticTexts["host-onboarding-demo-domain"]
            scrollHostOnboardingTo(domain)
            // Glass-covered text can be "hittable"; check the actual reading area too.
            XCTAssertGreaterThanOrEqual(domain.frame.minY, app.navigationBars["Host Guide"].frame.maxY)
            XCTAssertLessThanOrEqual(domain.frame.maxY, field.frame.minY - 12,
                                     "Guide text must fit above the floating query bar")
        }
        let landscapeScreenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscapeScreenshot.name = "Host - demo arrow in landscape with accessibility text"
        landscapeScreenshot.lifetime = .keepAlways
        add(landscapeScreenshot)
        XCUIDevice.shared.orientation = .portrait
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.app.frame.height > self.app.frame.width
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 5), .completed)

        launchHostWithURLParsing()
        app.buttons["host-query-submit"].tap()
        let companion = app.buttons["host-companion-guide"]
        XCTAssertTrue(companion.waitForExistence(timeout: 5))
        let example = app.buttons["host-use-example"]
        XCTAssertFalse(example.exists)
        XCTAssertLessThanOrEqual(app.buttons["host-companion-paid-tools"].frame.maxY, field.frame.minY)
        let value = app.tables["host-results-list"].staticTexts["example.com"]
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        // Drag inside the exposed results. A drag on the card itself pins it to the top.
        let top = app.navigationBars.firstMatch.frame.maxY + 12
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0 ..< 8 where value.frame.maxY >= companion.frame.minY {
            let bottom = companion.frame.minY - 24
            XCTAssertGreaterThan(bottom, top)
            let start = origin.withOffset(CGVector(dx: content.frame.midX, dy: bottom))
            start.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: content.frame.midX, dy: top)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertLessThan(value.frame.maxY, companion.frame.minY, "The floating guide must leave room to read the results")
        attachScreenshot("Host - floating guide with accessibility text")
        XCTAssertFalse(app.buttons["host-minimize-onboarding"].exists)
        app.buttons["host-expand-onboarding"].tap()
        XCTAssertTrue(app.staticTexts["host-start-title"].waitForExistence(timeout: 5))
        app.buttons["host-return-to-results"].tap()
        XCTAssertTrue(companion.isHittable)
        XCTAssertFalse(example.exists)
    }

    func testScheduledQueryCapturesSettingsCanBePausedAndHasNotificationControl() {
        openVC("Host")
        let schedule = app.buttons["host-schedule-query"]
        XCTAssertTrue(schedule.waitForExistence(timeout: 5))
        XCTAssertLessThan(schedule.frame.minX, app.buttons["host-query-submit"].frame.minX)
        attachScreenshot("Schedule button beside Send")
        schedule.tap()
        XCTAssertTrue(app.navigationBars["Schedule Query"].waitForExistence(timeout: 5))
        let newTools = app.switches["scheduled-query-new-tools"]
        XCTAssertEqual(newTools.value as? String, "0")
        newTools.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(newTools.value as? String, "1", app.debugDescription)
        attachScreenshot("Local query schedule with saved tools")
        app.buttons["save-scheduled-query"].tap()
        XCTAssertTrue(app.buttons["host-query-history"].waitForExistence(timeout: 5))
        app.buttons["host-query-history"].tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
        let historyBar = app.navigationBars["History"]
        let sections = historyBar.segmentedControls["host-history-sections"]
        XCTAssertTrue(sections.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(sections.frame.minX, historyBar.buttons["Done"].frame.maxX)
        XCTAssertLessThanOrEqual(sections.frame.maxX, historyBar.buttons["Edit"].frame.minX)
        XCTAssertLessThanOrEqual(sections.frame.maxY, historyBar.frame.maxY)
        XCTAssertTrue(sections.buttons["History"].isSelected)
        XCTAssertTrue(app.staticTexts["No Saved Lookups"].exists)
        attachScreenshot("History and schedules header")
        sections.buttons["Schedules"].tap()
        XCTAssertTrue(sections.buttons["Schedules"].isSelected)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "scheduled-query-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Edit"].isEnabled)
        row.tap()
        XCTAssertEqual(app.switches["scheduled-query-new-tools"].value as? String, "1")
        let enabled = app.switches["scheduled-query-enabled"]
        enabled.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(enabled.value as? String, "0")
        app.buttons["save-scheduled-query"].tap()
        XCTAssertTrue(app.staticTexts["Paused"].waitForExistence(timeout: 5))
        attachScreenshot("Paused scheduled query")
        app.buttons["Notifications"].tap()
        XCTAssertTrue(app.switches["scheduled-query-notifications"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["scheduled-query-notifications"].value as? String, "0")
        let creditAlerts = app.switches["scheduled-query-credit-notifications"]
        XCTAssertEqual(creditAlerts.value as? String, "0")
        let overdue = app.switches["scheduled-query-overdue-notifications"]
        XCTAssertEqual(overdue.value as? String, "0")
        overdue.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        let delay = app.buttons["scheduled-query-reminder-delay"]
        XCTAssertTrue(delay.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["5 minutes"].exists)
        delay.tap()
        app.buttons["15 minutes"].tap()
        XCTAssertTrue(app.staticTexts["15 minutes"].exists)
        creditAlerts.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(creditAlerts.value as? String, "1")
        XCTAssertEqual(app.switches["scheduled-query-notifications"].value as? String, "0")
        attachScreenshot("Scheduled query notification setting")
        app.navigationBars["Notifications"].buttons.firstMatch.tap()
        sections.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["No Saved Lookups"].waitForExistence(timeout: 5))
        sections.buttons["Schedules"].tap()
        XCTAssertTrue(app.staticTexts["Paused"].waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No Scheduled Queries"].waitForExistence(timeout: 5))
        attachScreenshot("Schedules after deletion")
        app.navigationBars["History"].buttons["Done"].tap()

        openVC("Settings")
        app.buttons["host-settings-link"].tap()
        app.buttons["host-schedules-settings"].tap()
        XCTAssertTrue(sections.buttons["Schedules"].waitForExistence(timeout: 5))
        XCTAssertTrue(sections.buttons["Schedules"].isSelected)
        XCTAssertTrue(app.staticTexts["No Scheduled Queries"].exists)
    }

    func testWhoisToolsShowProvidersInHostAndToolSettings() {
        openVC("Host")
        browseHostTools()
        XCTAssertTrue(app.buttons["WHOIS"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["WHOIS WhoisXML API"].exists)
        XCTAssertTrue(app.buttons["Web Risk Google"].exists)
        XCTAssertTrue(app.buttons["Simple IP Lookup"].exists)
        XCTAssertTrue(app.buttons["NSFW Check"].exists)
        XCTAssertFalse(app.buttons["Free WHOIS SwiftWhois"].exists)
        XCTAssertFalse(app.buttons["NSFW Check Cloudflare"].exists)
        attachScreenshot("WHOIS tool providers")

        openVC("Settings")
        app.buttons["host-settings-link"].tap()
        app.buttons["Tools"].tap()
        XCTAssertTrue(app.staticTexts["WHOIS"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["WHOIS WhoisXML API"].exists)
        XCTAssertTrue(app.staticTexts["Web Risk Google"].exists)
        XCTAssertTrue(app.staticTexts["NSFW Check"].exists)
        attachScreenshot("WHOIS providers in tool settings")
    }

    func testCreditUsageShowsChartsAndPerToolSpending() {
        app.terminate()
        app.launchArguments += ["CreditUsage-Demo"]
        app.launch()
        openVC("Settings")
        app.buttons["settings-credit-usage"].tap()
        XCTAssertTrue(app.navigationBars["Usage"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["credit-usage-chart"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls["usage-metric"].buttons["Tool Uses"].isSelected)
        attachScreenshot("Tool uses with weekly graph and free tools")
        app.segmentedControls["usage-metric"].buttons["Credits"].tap()
        for period in ["Day", "Month", "Year", "Week"] {
            app.segmentedControls["credit-usage-period"].buttons[period].tap()
            XCTAssertTrue(app.otherElements["credit-usage-chart"].exists)
        }
        attachScreenshot("Credit usage with weekly graph and tool breakdown")
        let chart = app.otherElements["credit-usage-chart"].firstMatch
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.4)).tap()
        attachScreenshot("Selected day with hourly credit spending")
        let clearSelection = app.buttons["credit-usage-clear-selection"]
        XCTAssertTrue(clearSelection.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.otherElements["credit-usage-detail-chart"].exists)
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.4))
            .press(forDuration: 0.1, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4)))
        XCTAssertTrue(clearSelection.exists, "The selection must persist after lifting a finger")
        clearSelection.tap()
        XCTAssertFalse(app.otherElements["credit-usage-detail-chart"].exists)
        let chartTop = chart.frame.minY
        chart.swipeUp()
        XCTAssertTrue(!chart.exists || chart.frame.minY < chartTop, "A vertical swipe on the graph must scroll the page")
        let whois = app.buttons["credit-usage-tool-1"]
        for _ in 0 ..< 4 where !whois.exists || !whois.isHittable {
            app.swipeUp()
        }
        whois.tap()
        XCTAssertTrue(app.navigationBars["WHOIS WhoisXML API"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["credit-usage-chart"].exists)
        attachScreenshot("WHOIS credit usage graph")
        app.buttons["Previous period"].tap()
        XCTAssertTrue(app.buttons["Next period"].isEnabled)
        app.buttons["credit-usage-current"].tap()
        XCTAssertFalse(app.buttons["Next period"].isEnabled)
    }

    func testWhoisUsageDistinguishesProvidersInChartsDetailsAndActivity() {
        app.terminate()
        app.launchArguments += ["WhoisUsage-Demo"]
        app.launch()
        openVC("Settings")
        app.buttons["settings-credit-usage"].tap()
        XCTAssertTrue(app.navigationBars["Usage"].waitForExistence(timeout: 5))

        let paidLegend = app.descendants(matching: .any).matching(identifier: "credit-usage-series-1").firstMatch
        let directLegend = app.descendants(matching: .any).matching(identifier: "credit-usage-series-directWhois").firstMatch
        XCTAssertTrue(paidLegend.waitForExistence(timeout: 5))
        XCTAssertTrue(paidLegend.label.contains("WHOIS WhoisXML API"), paidLegend.label)
        XCTAssertTrue(directLegend.label.contains("WHOIS"), directLegend.label)
        XCTAssertFalse(directLegend.label.contains("WhoisXML API"), directLegend.label)
        attachScreenshot("WHOIS providers in Usage overview")

        let paid = app.buttons["credit-usage-tool-1"]
        let direct = app.buttons["credit-usage-tool-directWhois"]
        for _ in 0 ..< 4 where !direct.isHittable { app.swipeUp() }
        XCTAssertTrue(paid.label.contains("WHOIS WhoisXML API"), paid.label)
        XCTAssertTrue(direct.label.contains("WHOIS"), direct.label)
        XCTAssertFalse(direct.label.contains("WhoisXML API"), direct.label)
        attachScreenshot("WHOIS providers in Usage tool rows")
        direct.tap()
        XCTAssertTrue(app.navigationBars["WHOIS"].waitForExistence(timeout: 5))
        XCTAssertTrue(directLegend.exists)
        XCTAssertFalse(directLegend.label.contains("WhoisXML API"), directLegend.label)
        attachScreenshot("Direct WHOIS usage details")
        app.navigationBars["WHOIS"].buttons["Usage"].tap()

        paid.tap()
        XCTAssertTrue(app.navigationBars["WHOIS WhoisXML API"].waitForExistence(timeout: 5))
        app.segmentedControls["usage-metric"].buttons["Credits"].tap()
        XCTAssertTrue(paidLegend.label.contains("WHOIS WhoisXML API"), paidLegend.label)
        attachScreenshot("Paid WHOIS credit usage details")
        let charge = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "credit-usage-charge-")).firstMatch
        for _ in 0 ..< 4 where !charge.isHittable { app.swipeUp() }
        XCTAssertTrue(charge.label.contains("WHOIS WhoisXML API"), charge.label)
        attachScreenshot("Paid WHOIS recent charges")
        app.navigationBars["WHOIS WhoisXML API"].buttons["Usage"].tap()

        let paidUse = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "tool-usage-event-use-")).firstMatch
        let directUse = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "tool-usage-event-direct-")).firstMatch
        for _ in 0 ..< 4 where !paidUse.isHittable { app.swipeUp() }
        XCTAssertTrue(paidUse.label.contains("WHOIS WhoisXML API"), paidUse.label)
        XCTAssertTrue(directUse.label.contains("WHOIS"), directUse.label)
        XCTAssertFalse(directUse.label.contains("WhoisXML API"), directUse.label)
        attachScreenshot("WHOIS providers in recent tool uses")
    }

    func testUsageDataFeedsIncludesTregKeyEditor() {
        app.terminate()
        app.launchArguments += ["CreditUsage-Demo"]
        app.launch()
        openVC("Settings")
        app.buttons["settings-credit-usage"].tap()
        XCTAssertTrue(app.navigationBars["Usage"].waitForExistence(timeout: 5))
        let treg = app.buttons["usage-api-key-treg"]
        for _ in 0 ..< 16 {
            if treg.exists, treg.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(treg.isHittable)
        XCTAssertEqual(treg.label, "Treg API Key")
        attachScreenshot("Treg in Usage Data Feeds")
        treg.tap()
        XCTAssertTrue(app.navigationBars["Treg"].waitForExistence(timeout: 5))
        let key = app.textFields["API Key"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        key.typeText("treg-ui-test-key")
        app.buttons["Save"].tap()
        XCTAssertTrue(key.waitForNonExistence(timeout: 5))

        app.buttons["Usage options"].tap()
        app.buttons["API Keys"].tap()
        // Native menu items omit identifiers; exclude the list row with the same label.
        app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Treg API Key", "usage-api-key-treg")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Treg"].waitForExistence(timeout: 5))
        XCTAssertEqual(key.value as? String, "treg-ui-test-key")
        key.clearAndEnterText("")
        app.buttons["Save"].tap()
        XCTAssertTrue(key.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Usage"].exists)
    }

    func testUsageWarnsWhenRemovingKeyForPaidSchedule() throws {
        app.terminate()
        app.launchArguments += ["CreditUsage-Demo", "-host.onboarding.completed", "YES"]
        app.launch()
        openVC("Host")
        let field = app.textFields["URL"]
        field.tap()
        field.typeText("example.net")
        app.buttons["host-schedule-query"].tap()
        let save = app.buttons["save-scheduled-query"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))

        openVC("Settings")
        app.buttons["settings-credit-usage"].tap()
        let warning = app.alerts["Scheduled queries may use credits"]
        let key = app.textFields["API Key"]
        for provider in ["WhoisXML API", "Google Web Risk API"] {
            func openEditor() {
                app.buttons["Usage options"].tap()
                app.buttons["API Keys"].tap()
                app.buttons[provider + " Key"].tap()
                XCTAssertTrue(key.waitForExistence(timeout: 5))
            }
            openEditor()
            let existing = key.value as? String ?? ""
            try XCTSkipUnless(existing.isEmpty || existing == key.placeholderValue, "Leave existing API keys untouched")
            key.tap()
            key.typeText("testkey")
            app.buttons["Save"].tap()
            XCTAssertTrue(key.waitForNonExistence(timeout: 5))
            XCTAssertFalse(warning.exists)
            openEditor()
            key.tap()
            key.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 7))
            if provider == "WhoisXML API" {
                app.buttons["Save"].tap()
            } else {
                // A short swipe on the navigation bar can snap back with the keyboard open.
                let bar = app.navigationBars[provider]
                let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.4))
                start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.9)))
                XCTAssertTrue(key.waitForNonExistence(timeout: 5))
            }
            XCTAssertTrue(warning.waitForExistence(timeout: 5))
            XCTAssertTrue(warning.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", provider)).firstMatch.exists)
            attachScreenshot("Usage warns after removing a scheduled \(provider) key")
            warning.buttons["OK"].tap()
            XCTAssertTrue(app.navigationBars["Usage"].exists)
        }
    }

    func testUnifiedUsageCountsFreeToolsAndKeepsSelectionWhenSwitchingMetrics() {
        app.terminate()
        app.launchArguments += ["CreditUsage-Demo"]
        app.launch()
        openVC("Settings")
        XCTAssertFalse(app.buttons["Data Feeds"].exists)
        app.buttons["settings-credit-usage"].tap()
        XCTAssertTrue(app.navigationBars["Usage"].waitForExistence(timeout: 5))
        let chart = app.otherElements["credit-usage-chart"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.4)).tap()
        XCTAssertTrue(app.buttons["credit-usage-clear-selection"].waitForExistence(timeout: 3))
        attachScreenshot("Selected tool uses with hourly breakdown")
        app.segmentedControls["usage-metric"].buttons["Credits"].tap()
        XCTAssertTrue(app.buttons["credit-usage-clear-selection"].exists)
        app.segmentedControls["usage-metric"].buttons["Tool Uses"].tap()
        XCTAssertTrue(app.buttons["credit-usage-clear-selection"].exists)
        app.buttons["credit-usage-clear-selection"].tap()
        let freeTool = app.buttons["credit-usage-tool-familyDNS"]
        for _ in 0 ..< 4 where !freeTool.exists || !freeTool.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(freeTool.exists)
        freeTool.tap()
        XCTAssertTrue(app.navigationBars["NSFW Check"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls["usage-metric"].buttons["Tool Uses"].isSelected)
        attachScreenshot("Free tool usage with zero credits")
        app.buttons["Usage options"].tap()
        app.buttons["API Keys"].tap()
        app.buttons["Google Web Risk API Key"].tap()
        XCTAssertTrue(app.navigationBars["Google Web Risk API"].waitForExistence(timeout: 5))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["NSFW Check"].waitForExistence(timeout: 5))
        app.buttons["Usage options"].tap()
        app.buttons["Clear Tool Use History"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "across all dates and synced devices")).firstMatch.waitForExistence(timeout: 3))
        if app.buttons["Cancel"].exists {
            app.buttons["Cancel"].tap()
        } else {
            // A popover uses an outside tap as its native cancel action.
            app.navigationBars["NSFW Check"].tap()
        }
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "across all dates and synced devices")).firstMatch.exists)
        XCTAssertTrue(app.otherElements["credit-usage-chart"].exists)
    }

    func testSharedCreditCatalogAndICloudRequirementAreVisible() {
        openVC("Settings")
        let credits = app.buttons["settings-credits"]
        XCTAssertTrue(credits.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["settings-credit-usage"].exists)
        XCTAssertFalse(app.buttons["Data Feeds"].exists)
        attachScreenshot("Credits at the top of Settings")
        credits.tap()
        XCTAssertTrue(app.navigationBars["NetUtils Credits"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.cells["credit-balance"].waitForExistence(timeout: 5))
        for id in ["credits.tier1", "credits.tier2", "credits.tier3", "credits.tier4"] {
            XCTAssertTrue(app.cells[id].waitForExistence(timeout: 10))
        }
        attachScreenshot("Shared credit packs and iCloud requirement")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "iCloud and an internet connection")).firstMatch.exists,
                      app.debugDescription)
        app.tables.firstMatch.swipeUp()
        for id in ["credits.weekly", "credits.monthly", "credits.yearly"] {
            XCTAssertTrue(app.cells[id].waitForExistence(timeout: 5))
        }
        attachScreenshot("Shared credit subscription allowances")
        XCTAssertFalse(app.staticTexts["API Key"].exists)
    }

    func testFreeCachedURLsUpdateEstimateWhileEditing() {
        openVC("Host")
        let url = app.textFields["URL"]
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        let credits = app.buttons["host-credit-estimate"]
        let send = app.buttons["host-query-submit"]
        if app.buttons["Clear URL"].exists { app.buttons["Clear URL"].tap() }
        url.tap()
        url.typeText("https://example.com")
        XCTAssertTrue(credits.label.contains("0 credits (cached)"), credits.label)
        XCTAssertTrue(send.isEnabled)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Get 500 credits")).firstMatch.exists,
                       "Free URLs must not show a purchase prompt in empty tool cards")
        attachScreenshot("Free cached lookup credit indicator")
        url.typeText("/other")
        XCTAssertFalse(credits.label.contains("(cached)"), credits.label)
        app.buttons["Clear URL"].tap()
        XCTAssertTrue(credits.label.contains("0 credits (cached)"), "The default URL is also cached")
    }

    func testHostQueryCreditIndicatorOpensSummaryBelowURL() {
        openVC("Host")
        let url = app.textFields["URL"]
        let credits = app.buttons["host-credit-estimate"]
        let send = app.buttons["host-query-submit"]
        XCTAssertTrue(credits.waitForExistence(timeout: 5))
        XCTAssertTrue(url.exists)
        XCTAssertTrue(send.exists)
        XCTAssertLessThanOrEqual(url.frame.maxY, credits.frame.minY)
        XCTAssertLessThanOrEqual(url.frame.maxY, send.frame.minY)
        if (credits.value as? String)?.contains("Balance unavailable") == true {
            XCTAssertFalse(send.isEnabled)
        }
        attachScreenshot("URL with credits and send inside glass")

        credits.tap()
        XCTAssertTrue(app.navigationBars["Lookup Credits"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Available credits"].exists)
        XCTAssertTrue(app.staticTexts["Maximum lookup cost"].exists)
        if credits.label.contains("(cached)") {
            XCTAssertTrue(app.staticTexts["Cached results use no NetUtils credits, including empty results."].exists)
        }
        attachScreenshot("Credit summary from the query indicator")
        app.buttons["Cost by tool"].tap()
        let whoisCost = app.staticTexts["WHOIS WhoisXML API"]
        for _ in 0 ..< 6 where !whoisCost.exists || !whoisCost.isHittable { app.swipeUp() }
        XCTAssertTrue(whoisCost.waitForExistence(timeout: 5))
        attachScreenshot("Credit summary with tool breakdown")
        app.buttons["close-host-credit-summary"].tap()
        XCTAssertTrue(credits.waitForExistence(timeout: 5))
        credits.tap()
        let plans = app.buttons["host-credit-plans"]
        for _ in 0 ..< 6 where !plans.exists || !plans.isHittable { app.swipeUp() }
        XCTAssertTrue(plans.waitForExistence(timeout: 5))
        plans.tap()
        XCTAssertTrue(app.navigationBars["NetUtils Credits"].waitForExistence(timeout: 5))
    }

    func testHostToolContextReorderingSkipsHiddenTools() {
        app.terminate()
        if let snapshotArgument = app.launchArguments.firstIndex(of: "-FASTLANE_SNAPSHOT") {
            app.launchArguments[snapshotArgument + 1] = "NO"
        }
        app.launchArguments += ["-hostviewmodel.hidden", #"("Free WHOIS")"#]
        app.launch()
        openVC("Host")
        browseHostTools()
        let whois = app.buttons["WHOIS WhoisXML API"]
        let dns = app.buttons["DNS WhoisXML API"]
        let reputation = app.buttons["Reputation WhoisXML API"]
        XCTAssertTrue(whois.waitForExistence(timeout: 5))
        whois.tap()
        dns.tap()
        reputation.tap()

        dns.press(forDuration: 1)
        app.buttons["Hide Tool"].tap()
        app.buttons["host-tool-filter"].tap()
        app.collectionViews.buttons["Simple IP Lookup"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        XCTAssertTrue(app.otherElements["host-tool-DNS"].waitForNonExistence(timeout: 5))

        whois.press(forDuration: 1)
        XCTAssertFalse(app.buttons["Move Up"].exists)
        app.buttons["Move Down"].tap()
        let movedDown = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in whois.frame.minY > reputation.frame.minY },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [movedDown], timeout: 5), .completed)
        attachScreenshot("Host context reorder skips hidden tools")

        whois.press(forDuration: 1)
        app.buttons["Move Up"].tap()
        let movedUp = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in whois.frame.minY < reputation.frame.minY },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [movedUp], timeout: 5), .completed)
        whois.press(forDuration: 1)
        XCTAssertFalse(app.buttons["Move Up"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
    }

    func testHostToolCardsPreserveReorderingAndVisibility() {
        // Fastlane grants WHOIS access without results; exercise the locked tool instead.
        app.terminate()
        if let snapshotArgument = app.launchArguments.firstIndex(of: "-FASTLANE_SNAPSHOT") {
            app.launchArguments[snapshotArgument + 1] = "NO"
        }
        app.launchArguments += ["-hostviewmodel.hidden", #"("Free WHOIS")"#]
        app.launch()
        openVC("Host")
        // The default example is free through shared caching; use an uncached
        // host without submitting a lookup to exercise the locked purchase row.
        let field = app.textFields["URL"]
        field.tap()
        field.typeText("example.net")
        app.buttons["host-credit-estimate"].tap()
        app.buttons["close-host-credit-summary"].tap()
        browseHostTools()
        let whois = app.buttons["WHOIS WhoisXML API"]
        let dns = app.buttons["DNS WhoisXML API"]
        let ipLookup = app.buttons["Simple IP Lookup"]
        let whoisCard = app.otherElements["host-tool-WHOIS"]
        XCTAssertTrue(whoisCard.waitForExistence(timeout: 5))
        let purchaseContent = app.otherElements["host-purchase-WHOIS"]
        XCTAssertTrue(purchaseContent.exists)

        whois.tap()
        XCTAssertTrue(purchaseContent.waitForNonExistence(timeout: 5))
        dns.tap()
        attachScreenshot("Host tool cards collapsed")

        whois.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Expand"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Hide Tool"].exists)
        XCTAssertTrue(app.buttons["Disable Tool"].exists)
        XCTAssertTrue(app.buttons["Copy"].exists)
        XCTAssertTrue(app.buttons["Share"].exists)
        app.buttons["Move Up"].tap()
        XCTAssertLessThan(whois.frame.minY, ipLookup.frame.minY)

        // Keep the drag beside the context menu's action area.
        let dragStart = whois.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        let dragEnd = dns.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        dragStart.press(forDuration: 0.5, thenDragTo: dragEnd)
        let reordered = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in whois.exists && whois.frame.minY > dns.frame.minY },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [reordered], timeout: 5), .completed)
        attachScreenshot("Host tool cards reordered by dragging")

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        openVC("Host")
        browseHostTools()
        XCTAssertTrue(whois.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(whois.frame.minY, dns.frame.minY)
        XCTAssertTrue(purchaseContent.waitForNonExistence(timeout: 5))

        whois.press(forDuration: 1)
        attachScreenshot("Host tool card visibility actions")
        app.buttons["Hide Tool"].tap()
        XCTAssertTrue(whoisCard.waitForNonExistence(timeout: 5))
        let filter = app.buttons["host-tool-filter"]
        filter.tap()
        let visibility = app.collectionViews.buttons["WHOIS WhoisXML API"]
        // Hiding keeps the tool enabled and available in the visibility filter.
        XCTAssertTrue(visibility.waitForExistence(timeout: 5))
        visibility.tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        XCTAssertTrue(whois.waitForExistence(timeout: 5))

        whois.press(forDuration: 1)
        app.buttons["Disable Tool"].tap()
        XCTAssertTrue(app.staticTexts["Disable WHOIS?"].waitForExistence(timeout: 5))
        attachScreenshot("Host tool disable confirmation")
        if app.buttons["Cancel"].exists {
            app.buttons["Cancel"].tap()
        } else {
            // Popover confirmations cancel when tapped outside.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        }
        XCTAssertTrue(app.staticTexts["Disable WHOIS?"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(whois.exists)

        whois.press(forDuration: 1)
        app.buttons["Disable Tool"].tap()
        XCTAssertTrue(app.staticTexts["Disable WHOIS?"].waitForExistence(timeout: 5))
        app.buttons["Disable Tool"].tap()
        XCTAssertTrue(whoisCard.waitForNonExistence(timeout: 5))

        filter.tap()
        XCTAssertFalse(visibility.exists)
        let manage = app.buttons["Manage Tools"]
        for _ in 0 ..< 3 where !manage.isHittable {
            app.collectionViews.firstMatch.swipeUp()
        }
        manage.tap()
        let enabled = app.switches["host-tool-enabled-WHOIS"]
        for _ in 0 ..< 12 where !enabled.exists || !enabled.isHittable {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(enabled.waitForExistence(timeout: 5))
        XCTAssertEqual(enabled.value as? String, "0")
        toggleSwitch(enabled)
        XCTAssertEqual(enabled.value as? String, "1")
        app.buttons["close-host-tool-settings"].tap()
        XCTAssertTrue(whois.waitForExistence(timeout: 5))
    }

    func testHostToolFilterStaysOpenForMultipleSelections() {
        openVC("Host")
        let filter = app.buttons["host-tool-filter"]
        let localDNS = app.otherElements["host-tool-Simple IP Lookup"]
        let whois = app.otherElements["host-tool-Free WHOIS"]
        XCTAssertTrue(localDNS.waitForExistence(timeout: 5))
        XCTAssertTrue(whois.exists)

        filter.tap()
        let localDNSOption = app.collectionViews.buttons["Simple IP Lookup"]
        let whoisOption = app.collectionViews.buttons["WHOIS"]
        XCTAssertTrue(localDNSOption.waitForExistence(timeout: 5))
        localDNSOption.tap()
        XCTAssertTrue(localDNSOption.waitForExistence(timeout: 5), "Selecting a filter must keep the menu open")
        XCTAssertTrue(whoisOption.isHittable)
        whoisOption.tap()
        XCTAssertTrue(whoisOption.waitForExistence(timeout: 5), "A second filter must also keep the menu open")
        attachScreenshot("Host filter menu - two tools hidden without reopening")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        XCTAssertTrue(localDNS.waitForNonExistence(timeout: 5))
        XCTAssertFalse(whois.exists)
        attachScreenshot("Host toolbar - filtered tools indicator")

        filter.tap()
        let showAll = app.buttons["Show All Tools"]
        for _ in 0 ..< 6 where !showAll.isHittable {
            app.collectionViews.firstMatch.swipeUp()
        }
        showAll.tap()
        XCTAssertTrue(showAll.waitForExistence(timeout: 5), "Show All Tools must keep the menu open")
        attachScreenshot("Host filter menu - Show All Tools keeps the menu open")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        XCTAssertTrue(localDNS.waitForExistence(timeout: 5))
        XCTAssertTrue(whois.exists)
        attachScreenshot("Host toolbar - all tools shown")

        filter.tap()
        app.buttons["Manage Tools"].tap()
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 5))
        app.buttons["close-host-tool-settings"].tap()
        XCTAssertTrue(localDNSOption.waitForNonExistence(timeout: 5), "Manage Tools must dismiss the filter menu")
    }

    func testHostToolFilterKeepsHiddenToolsEnabled() {
        openVC("Host")
        browseHostTools()
        let filter = app.buttons["host-tool-filter"]
        let card = app.otherElements["host-tool-Simple IP Lookup"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        filter.tap()
        let visibility = app.collectionViews.buttons["Simple IP Lookup"]
        XCTAssertTrue(visibility.waitForExistence(timeout: 5))
        visibility.tap()
        attachScreenshot("Host tool visibility filter")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        XCTAssertFalse(card.exists)

        filter.tap()
        let manage = app.buttons["Manage Tools"]
        for _ in 0 ..< 3 where !manage.isHittable {
            app.collectionViews.firstMatch.swipeUp()
        }
        manage.tap()
        let enabled = app.switches["host-tool-enabled-Simple IP Lookup"]
        XCTAssertTrue(enabled.waitForExistence(timeout: 5))
        XCTAssertEqual(enabled.value as? String, "1")
        attachScreenshot("Host tool enable and disable settings")
        app.buttons["close-host-tool-settings"].tap()

        let field = app.textFields["URL"]
        field.tap()
        field.typeText("127.0.0.1\n")
        let finished = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"),
            object: app.buttons["Lookup"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 45), .completed)
        if app.alerts["Error"].exists {
            app.alerts["Error"].buttons.firstMatch.tap()
        }
        XCTAssertFalse(card.exists)
        filter.tap()
        visibility.tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        XCTAssertTrue(app.tables["host-results-list"].staticTexts["127.0.0.1"].waitForExistence(timeout: 5))

        filter.tap()
        visibility.tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        openVC("Host")
        browseHostTools()
        XCTAssertFalse(card.exists)
        filter.tap()
        let showAll = app.buttons["Show All Tools"]
        for _ in 0 ..< 3 where !showAll.isHittable {
            app.collectionViews.firstMatch.swipeUp()
        }
        showAll.tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        app.buttons["History"].tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["127.0.0.1"].firstMatch.waitForExistence(timeout: 5))
    }

    func testHostToolCardsPreserveLookupAndResultActions() {
        openVC("Host")
        let field = app.textFields["URL"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("127.0.0.1\n")
        let finished = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"),
            object: app.buttons["Lookup"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 45), .completed)
        let lookupError = app.alerts["Error"]
        if lookupError.exists {
            lookupError.buttons.firstMatch.tap()
        }
        let ipLookup = app.buttons["Simple IP Lookup"]
        let result = app.tables["host-results-list"].staticTexts["127.0.0.1"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        attachScreenshot("Host tool cards with loopback result")

        ipLookup.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Copy"].isEnabled)
        XCTAssertTrue(app.buttons["Share"].isEnabled)
        app.buttons["Copy"].tap()
        ipLookup.press(forDuration: 1)
        app.buttons["Focus"].tap()
        let focused = app.navigationBars["Simple IP Lookup"]
        XCTAssertTrue(focused.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["127.0.0.1"].firstMatch.exists)
        focused.buttons.firstMatch.tap()

        ipLookup.press(forDuration: 1)
        app.buttons["Share"].tap()
        let closeShare = app.buttons["Close"].firstMatch
        XCTAssertTrue(closeShare.waitForExistence(timeout: 5))
        closeShare.tap()
        app.buttons["History"].tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["127.0.0.1"].firstMatch.waitForExistence(timeout: 5))
    }

    func testCompactInterfaceListDetailsFlagsAndFilters() {
        openVC("Connectivity")
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) { notNow.tap() }
        XCTAssertTrue(app.buttons["interface-display-mode"].waitForExistence(timeout: 5))
        let firstDetails = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "interface-details-")).firstMatch
        XCTAssertTrue(firstDetails.waitForExistence(timeout: 5))
        let detailsButton = firstDetails.identifier
        let interfaceName = detailsButton.replacingOccurrences(of: "interface-details-", with: "")
        let flagsButton = "interface-flags-\(interfaceName)"
        let linkSpeed = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Link Speed")).firstMatch
        XCTAssertFalse(linkSpeed.exists)
        XCTAssertFalse(app.buttons[flagsButton].exists)
        attachScreenshot("Interfaces compact after")
        app.buttons["interface-display-mode"].tap()
        app.buttons["Disabled (Down)"].tap()
        XCTAssertFalse(app.buttons[detailsButton].exists)
        app.buttons["interface-display-mode"].tap()
        app.buttons["All Interfaces"].tap()
        XCTAssertTrue(app.buttons[detailsButton].waitForExistence(timeout: 5))
        app.buttons["Reload"].tap()
        XCTAssertTrue(app.buttons[detailsButton].waitForExistence(timeout: 5))
        app.buttons[detailsButton].tap()
        XCTAssertTrue(app.navigationBars[interfaceName].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["IPv4"].exists)
        XCTAssertTrue(linkSpeed.exists)
        attachScreenshot("Interface details after")
        for _ in 0 ..< 4 where !app.buttons[flagsButton].isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(app.buttons[flagsButton].isHittable)
        app.buttons[flagsButton].tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", "Interface Flags (")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["BRC"].exists)
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["SPX"].exists)
        attachScreenshot("Interface flags after")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons[flagsButton].waitForExistence(timeout: 5))
        app.navigationBars[interfaceName].buttons.firstMatch.tap()
        if notNow.waitForExistence(timeout: 1) { notNow.tap() }
        XCTAssertTrue(app.buttons[detailsButton].waitForExistence(timeout: 5))
        XCTAssertFalse(linkSpeed.exists)
        XCTAssertFalse(app.buttons[flagsButton].exists)
    }

    func testInterfaceAddressesReturnToScrolledCard() {
        openVC("Connectivity")
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) { notNow.tap() }
        let card = app.buttons["interface-details-lo0"]
        let screen = app.windows.firstMatch
        for _ in 0 ..< 5 where !card.isHittable || card.frame.midY > screen.frame.height * 0.65 {
            let start = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(card.isHittable)
        XCTAssertTrue(card.label.contains("127.0.0.1"))
        XCTAssertTrue(card.label.contains("::1"))
        let originalFrame = card.frame
        attachScreenshot("Interface scrolled card before opening")
        card.tap()
        XCTAssertTrue(app.navigationBars["lo0"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["127.0.0.1"].exists)
        XCTAssertTrue(app.staticTexts["::1"].exists)
        attachScreenshot("Interface shared addresses detail")
        app.buttons["interface-back"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.frame.minY, originalFrame.minY, accuracy: 2)
        attachScreenshot("Interface returned to scrolled card")

        card.tap()
        XCTAssertTrue(app.buttons["interface-back"].waitForExistence(timeout: 5))
        // The metadata section repeats the address; track the primary address at the top.
        let primaryAddress = app.staticTexts["127.0.0.1"].firstMatch
        let addressFrame = primaryAddress.frame
        let edge = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.4))
        let shortDrag = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.4))
        edge.press(forDuration: 0.1, thenDragTo: shortDrag, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.navigationBars["lo0"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["interface-back"].exists)
        XCTAssertFalse(card.exists)
        XCTAssertEqual(primaryAddress.frame.minY, addressFrame.minY, accuracy: 2)
        attachScreenshot("Interface cancelled interactive return")

        let fullDrag = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.4))
        edge.press(forDuration: 0.1, thenDragTo: fullDrag, withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.frame.minY, originalFrame.minY, accuracy: 2)
    }

    func testInterfaceAddressDetailsKeepMasksWithTheirAddresses() {
        openVC("Connectivity")
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) { notNow.tap() }
        let card = app.buttons["interface-details-lo0"]
        for _ in 0 ..< 5 where !card.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(card.isHittable)
        card.tap()
        XCTAssertTrue(app.navigationBars["lo0"].waitForExistence(timeout: 5))

        let loopback = app.otherElements["interface-address-details-lo0-::1"]
        let linkLocal = app.otherElements["interface-address-details-lo0-fe80::1"]
        for _ in 0 ..< 8 where !loopback.staticTexts["::1"].isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(loopback.staticTexts["::1"].isHittable)
        XCTAssertTrue(loopback.staticTexts["IPv6"].exists)
        XCTAssertTrue(loopback.staticTexts["Netmask"].exists)
        XCTAssertTrue(loopback.staticTexts["ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"].exists)
        XCTAssertFalse(loopback.staticTexts["ffff:ffff:ffff:ffff::"].exists)
        XCTAssertTrue(linkLocal.staticTexts["fe80::1"].exists)
        XCTAssertTrue(linkLocal.staticTexts["IPv6"].exists)
        XCTAssertTrue(linkLocal.staticTexts["Netmask"].exists)
        XCTAssertTrue(linkLocal.staticTexts["ffff:ffff:ffff:ffff::"].exists)
        XCTAssertFalse(linkLocal.staticTexts["ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"].exists)
        attachScreenshot("Interface address metadata grouped by IP")
    }

    func testScannerTabAndBonjourControls() {
        openVC("Scanner")
        XCTAssertTrue(app.navigationBars["Scanner"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["scanner-host"].exists)
        XCTAssertFalse(app.buttons["scanner-scan"].isEnabled)
        attachScreenshot("Scanner ports")
        app.segmentedControls["scanner-mode"].buttons["Bonjour"].tap()
        let discover = app.buttons["bonjour-discover"]
        XCTAssertTrue(discover.waitForExistence(timeout: 5))
        discover.tap()
        XCTAssertTrue(app.otherElements["bonjour-progress"].waitForExistence(timeout: 5)
            || app.staticTexts["Browsing local services…"].exists)
        attachScreenshot("Scanner Bonjour")
        discover.tap()
        XCTAssertTrue(discover.label.contains("Discover services"))
        app.segmentedControls["scanner-mode"].buttons["Ports"].tap()
        XCTAssertTrue(app.textFields["scanner-host"].exists)
    }

    func testCachedQueriesOnlyMakeDefaultToolSettingsFree() {
        openVC("Host")
        browseHostTools()
        let estimate = app.buttons["host-credit-estimate"]
        let submit = app.buttons["host-query-submit"]
        XCTAssertTrue(estimate.waitForExistence(timeout: 5))
        XCTAssertEqual(estimate.label, "0 credits (cached)")
        XCTAssertTrue(submit.isEnabled)
        attachScreenshot("Cached query - default options are free")

        app.buttons["host-query-tools"].tap()
        app.buttons["tool-settings-reputation"].tap()
        app.buttons["tool-option-reputation-mode"].tap()
        app.buttons["Full (2,340 credits)"].tap()
        app.navigationBars["Reputation"].buttons.firstMatch.tap()
        app.buttons["close-host-query-tools"].tap()
        XCTAssertEqual(estimate.label, "2,340 credits")
        XCTAssertFalse(submit.isEnabled)
        XCTAssertTrue(app.staticTexts["This tool uses 2,340 credits per hosted lookup."].exists)
        attachScreenshot("Cached query - custom Reputation uses normal pricing")

        app.buttons["host-query-tools"].tap()
        app.buttons["tool-settings-reputation"].tap()
        app.buttons["reset-tool-reputation"].tap()
        app.navigationBars["Reputation"].buttons.firstMatch.tap()
        app.buttons["close-host-query-tools"].tap()
        XCTAssertEqual(estimate.label, "0 credits (cached)")
        XCTAssertTrue(submit.isEnabled)
    }

    func testHostToolDefaultsAndQueryOverridesStayIndependent() {
        openVC("Settings")
        openPageSettings("host")
        app.buttons["host-tools-settings"].tap()
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["host-manage-tools-settings"].exists)
        let enabled = app.switches["host-tool-enabled-Reputation"]
        XCTAssertTrue(enabled.waitForExistence(timeout: 5))
        XCTAssertEqual(enabled.value as? String, "1")
        attachScreenshot("Saved Tools - tap a tool name for options")
        app.buttons["tool-settings-reputation"].tap()
        XCTAssertTrue(app.staticTexts["Saved Defaults"].waitForExistence(timeout: 5))
        app.buttons["tool-option-reputation-mode"].tap()
        attachScreenshot("Saved tool options - Analysis picker")
        app.buttons["Full (2,340 credits)"].tap()
        assertToolCreditCost(2340)
        attachScreenshot("Host tool defaults - full reputation")
        app.navigationBars["Reputation"].buttons.firstMatch.tap()
        app.navigationBars["Tools"].buttons.firstMatch.tap()
        backToSettings()
        app.buttons["close-pages-settings"].tap()

        openVC("Host")
        browseHostTools()
        XCTAssertFalse(app.buttons["host-query-settings"].exists)
        let url = app.textFields["URL"]
        url.tap()
        url.typeText("example.com")
        let queryTools = app.buttons["host-query-tools"]
        let creditEstimate = app.buttons["host-credit-estimate"]
        XCTAssertTrue(queryTools.waitForExistence(timeout: 5))
        // Opening Tools dismisses the keyboard without submitting a lookup.
        // Wait for keyboard avoidance to update the bar's accessibility frame.
        let barAboveKeyboard = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            queryTools.frame.maxY < self.app.keyboards.firstMatch.frame.minY
        }, object: queryTools)
        XCTAssertEqual(XCTWaiter.wait(for: [barAboveKeyboard], timeout: 5), .completed)
        queryTools.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Query Tools"].waitForExistence(timeout: 5))
        app.buttons["close-host-query-tools"].tap()
        XCTAssertGreaterThanOrEqual(queryTools.frame.minX, creditEstimate.frame.maxX)
        XCTAssertEqual(queryTools.frame.midY, creditEstimate.frame.midY, accuracy: 2)
        let defaultEstimate = creditEstimate.label
        attachScreenshot("Host query bar - Tools beside credits")
        queryTools.tap()
        XCTAssertTrue(app.navigationBars["Query Tools"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Edit"].exists)
        XCTAssertTrue(app.buttons["tool-settings-freeWhois"].exists)
        attachScreenshot("Query Tools - changes apply to next lookup")
        app.buttons["tool-settings-reputation"].tap()
        XCTAssertTrue(app.staticTexts["Next Lookup"].waitForExistence(timeout: 5))
        assertToolCreditCost(2340)
        app.buttons["tool-option-reputation-mode"].tap()
        attachScreenshot("Query tool options - Analysis picker")
        app.buttons["Fast (780 credits)"].tap()
        assertToolCreditCost(780)
        attachScreenshot("Host query override - fast reputation")
        app.navigationBars["Reputation"].buttons.firstMatch.tap()
        app.buttons["close-host-query-tools"].tap()
        XCTAssertNotEqual(creditEstimate.label, defaultEstimate)
        attachScreenshot("Host query bar - updated credit estimate")
        queryTools.tap()
        app.buttons["tool-settings-reputation"].tap()
        assertToolCreditCost(780)
        app.buttons["reset-tool-reputation"].tap()
        assertToolCreditCost(2340)
        attachScreenshot("Host query inherited defaults")
        app.navigationBars["Reputation"].buttons.firstMatch.tap()
        let included = app.switches["host-query-tool-enabled-Reputation"]
        toggleSwitch(included)
        XCTAssertTrue(app.navigationBars["Query Tools"].exists)
        attachScreenshot("Query Tools - Reputation excluded for this lookup")
        app.buttons["close-host-query-tools"].tap()
        XCTAssertNotEqual(creditEstimate.label, defaultEstimate)
        queryTools.tap()
        XCTAssertEqual(included.value as? String, "0")
        app.buttons["close-host-query-tools"].tap()

        // Manage Tools keeps editing saved defaults, independently of this query.
        app.buttons["host-tool-filter"].tap()
        app.buttons["Manage Tools"].tap()
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 5))
        XCTAssertEqual(enabled.value as? String, "1")
        app.buttons["tool-settings-reputation"].tap()
        XCTAssertTrue(app.staticTexts["Saved Defaults"].waitForExistence(timeout: 5))
        assertToolCreditCost(2340)
        app.navigationBars["Reputation"].buttons.firstMatch.tap()
        app.buttons["close-host-tool-settings"].tap()

        openVC("Settings")
        openPageSettings("host")
        app.buttons["host-tools-settings"].tap()
        app.buttons["tool-settings-reputation"].tap()
        XCTAssertTrue(app.navigationBars["Reputation"].waitForExistence(timeout: 5))
        assertToolCreditCost(2340)
        app.navigationBars["Reputation"].buttons.firstMatch.tap()
        // Tapping the switch must disable the tool rather than open its options.
        enabled.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -30, dy: 0)).tap()
        XCTAssertTrue(app.navigationBars["Tools"].exists)
        XCTAssertFalse(app.navigationBars["Reputation"].exists)
        app.navigationBars["Tools"].buttons.firstMatch.tap()
        backToSettings()
        app.buttons["close-pages-settings"].tap()
        openVC("Host")
        browseHostTools()
        XCTAssertFalse(app.otherElements["host-tool-Reputation"].exists)
    }

    func testLANDiscoveryFillsPortScanner() {
        openVC("Scanner")
        app.segmentedControls["scanner-mode"].buttons["LAN"].tap()
        XCTAssertTrue(app.staticTexts["127.0.0.1–127.0.0.2"].waitForExistence(timeout: 5))
        app.buttons["lan-discover"].tap()
        XCTAssertTrue(app.staticTexts["Discovery complete"].waitForExistence(timeout: 10))
        let sort = app.buttons["lan-sort"]
        for _ in 0 ..< 3 where !sort.exists {
            app.swipeUp()
        }
        sort.tap()
        app.buttons["Reachability"].tap()
        let host = app.buttons["lan-host-127.0.0.1"]
        for _ in 0 ..< 3 where !host.exists {
            app.swipeUp()
        }
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        attachScreenshot("LAN discovery using local fixtures")
        host.tap()
        let target = app.textFields["scanner-host"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.value as? String, "127.0.0.1")
        XCTAssertFalse(app.staticTexts["Stop scan"].exists)
        XCTAssertFalse(app.staticTexts["Scan complete"].exists)
    }

    func testScannerInputValidationAndTCPResults() {
        openVC("Scanner")
        let host = app.textFields["scanner-host"]
        host.tap()
        host.typeText("127.0.0.1")
        app.buttons["scanner-preset"].tap()
        app.buttons["Custom"].tap()
        let ports = app.textFields["scanner-ports"]
        ports.tap()
        ports.press(forDuration: 1)
        if app.menuItems["Select All"].exists { app.menuItems["Select All"].tap() }
        ports.clearAndEnterText("0")
        app.buttons["scanner-scan"].tap()
        XCTAssertTrue(app.staticTexts["scanner-error"].waitForExistence(timeout: 5)
            || app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Use port numbers'")).firstMatch.exists)
        ports.tap()
        ports.clearAndEnterText("1")
        app.buttons["scanner-scan"].tap()
        XCTAssertTrue(app.staticTexts["Scan complete"].waitForExistence(timeout: 10))
        app.swipeUp()
        app.segmentedControls["scanner-result-filter"].buttons["All"].tap()
        XCTAssertTrue(app.buttons["scanner-result-tcp-1"].waitForExistence(timeout: 5)
            || app.staticTexts["1/tcp"].exists)
        XCTAssertTrue(app.buttons["scanner-export"].exists)
        attachScreenshot("Scanner TCP results")
    }

    func testScannerCancelsAFullRangeWithoutLeavingTheScreenBusy() {
        openVC("Scanner")
        let host = app.textFields["scanner-host"]
        host.tap()
        host.typeText("127.0.0.1")
        app.buttons["scanner-preset"].tap()
        app.buttons["All ports"].tap()
        app.buttons["scanner-protocol"].tap()
        app.buttons["UDP"].tap()
        let scan = app.buttons["scanner-scan"]
        scan.tap()
        XCTAssertTrue(app.staticTexts["Stop scan"].waitForExistence(timeout: 5) || scan.label.contains("Stop scan"))
        scan.tap()
        XCTAssertTrue(app.staticTexts["Scan stopped"].waitForExistence(timeout: 5))
        XCTAssertTrue(host.isEnabled)
    }

    func testBonjourServiceFillsPortScanner() throws {
        let name = "000 NetUtils Scanner-\(UUID().uuidString.prefix(8))"
        let listener = try NWListener(using: .tcp, on: .any)
        defer { listener.cancel() }
        listener.service = NWListener.Service(name: name, type: "_http._tcp")
        listener.newConnectionHandler = { $0.cancel() }
        let ready = expectation(description: "Local Bonjour fixture is listening")
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        listener.start(queue: DispatchQueue(label: "netutils.ui-tests.bonjour"))
        wait(for: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port).rawValue

        openVC("Scanner")
        app.segmentedControls["scanner-mode"].buttons["Bonjour"].tap()
        app.buttons["bonjour-discover"].tap()
        let service = app.buttons["bonjour-service-\(name)"].firstMatch
        XCTAssertTrue(service.waitForExistence(timeout: 10))
        service.tap()
        let useService = app.buttons["bonjour-use-service"]
        XCTAssertTrue(useService.waitForExistence(timeout: 10))
        useService.tap()
        let host = app.textFields["scanner-host"]
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        XCTAssertTrue((host.value as? String)?.contains(".local") == true)
        XCTAssertEqual(app.textFields["scanner-ports"].value as? String, String(port))
        XCTAssertTrue(app.buttons["scanner-scan"].isEnabled)
        XCTAssertFalse(app.staticTexts["Stop scan"].exists)
        XCTAssertFalse(app.staticTexts["Scan complete"].exists)
    }

    func testSavedLookupStorageIsIsolatedAndSurvivesRelaunch() {
        openTimeMachineWithLocalLookups()
        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        openVC("Host")
        app.buttons["host-query-history"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "queryThread-"))
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(saved.count, 1, "The same fixture must retain its saved lookup after relaunch")

        app.terminate()
        app.launchEnvironment["NETUTILS_UI_TEST_STORE_ID"] = UUID().uuidString
        app.launch()
        openVC("Host")
        app.buttons["host-query-history"].tap()
        XCTAssertTrue(app.staticTexts["No Saved Lookups"].waitForExistence(timeout: 5),
                      "A different fixture must not inherit the previous fixture's history")
    }

    func testTimeMachineFullScreenAndHistoricalComparison() throws {
        openTimeMachineWithLocalLookups()
        XCTAssertTrue(app.buttons["expandLookup"].waitForExistence(timeout: 5))
        app.buttons["queryChanges"].tap()
        let laterPicker = app.buttons["laterLookupPicker"]
        XCTAssertTrue(laterPicker.waitForExistence(timeout: 5))
        let latestDate = try XCTUnwrap(laterPicker.value as? String)
        app.navigationBars["Query Changes"].buttons.firstMatch.tap()

        app.buttons["olderLookup"].tap()
        app.buttons["olderLookup"].tap()
        let selectedDate = app.buttons["lookupTimeline"].value as? String
        let cardFrame = app.scrollViews["savedLookupResults"].frame
        app.buttons["expandLookup"].tap()
        XCTAssertTrue(app.navigationBars["Saved Lookup"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["expandedLookupDate"].exists)
        let expandedFrame = app.scrollViews["savedLookupResults"].frame
        XCTAssertGreaterThan(expandedFrame.height, cardFrame.height + 100)
        XCTAssertGreaterThan(expandedFrame.width, cardFrame.width)
        attachScreenshot("Time Machine saved lookup full screen")

        app.buttons["queryChanges"].tap()
        XCTAssertTrue(laterPicker.waitForExistence(timeout: 5))
        XCTAssertNotEqual(laterPicker.value as? String, latestDate)
        let historicalDate = try XCTUnwrap(laterPicker.value as? String)
        let earlierPicker = app.buttons["earlierLookupPicker"]
        let earlierDate = try XCTUnwrap(earlierPicker.value as? String)
        XCTAssertNotEqual(earlierPicker.value as? String, latestDate)
        XCTAssertNotEqual(earlierPicker.value as? String, historicalDate)
        attachScreenshot("Comparing two historical lookups")

        // The later side is editable, and changing it retains a valid earlier date.
        laterPicker.tap()
        app.buttons[latestDate].tap()
        XCTAssertTrue(laterPicker.waitForExistence(timeout: 5))
        XCTAssertEqual(laterPicker.value as? String, latestDate)
        XCTAssertEqual(earlierPicker.value as? String, earlierDate)
        laterPicker.tap()
        app.buttons[historicalDate].tap()
        XCTAssertTrue(laterPicker.waitForExistence(timeout: 5))
        XCTAssertEqual(laterPicker.value as? String, historicalDate)
        app.navigationBars["Query Changes"].buttons.firstMatch.tap()
        app.navigationBars["Saved Lookup"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["expandLookup"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["lookupTimeline"].value as? String, selectedDate)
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
        if app.buttons["Not Now"].waitForExistence(timeout: 2) {
            app.buttons["Not Now"].tap()
        }
        snapshot("Connectivity")

        openVC("View Source")
        sleep(2)
        snapshot("ViewSource")
    }

    func testPingCompletesAndSavesLoopbackResult() {
        openVC("Ping")
        let field = app.textFields["ping-host"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("127.0.0.1")
        app.buttons["ping"].tap()

        XCTAssertTrue(app.staticTexts["--- 127.0.0.1 ping statistics ---"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["0.0% packet loss"].exists)
        XCTAssertTrue(app.buttons["ping"].isEnabled)

        app.buttons["History"].tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
        app.cells.containing(.staticText, identifier: "127.0.0.1").firstMatch.tap()
        XCTAssertTrue(app.navigationBars["127.0.0.1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["#0"].exists)
    }

    func testDefaultPagesAndHiddenNavigation() {
        let tabs = tabButtons
        for title in ["Host", "Connectivity", "Ping", "Scanner", "Pages"] {
            XCTAssertTrue(tabs[title].firstMatch.waitForExistence(timeout: 5))
        }
        XCTAssertFalse(tabs["More"].exists)
        XCTAssertFalse(tabs["View Source"].exists)
        XCTAssertFalse(tabs["Settings"].exists)

        tabs["Pages"].firstMatch.tap()
        for page in ["host", "connectivity", "ping", "scanner", "device", "viewSource"] {
            XCTAssertTrue(app.buttons["launch-page-\(page)"].waitForExistence(timeout: 5))
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Pages"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["launch-page-viewSource"].tap()
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
        tabs["Host"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Host Guide"].waitForExistence(timeout: 5))
        tabs["Pages"].firstMatch.tap()
        // Each native tab retains its own pushed destinations.
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
        app.navigationBars["View Source"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["launch-page-host"].waitForExistence(timeout: 5))
        app.buttons["launch-page-host"].tap()
        XCTAssertTrue(app.navigationBars["Host Guide"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testBookModeReturnsFromSettingsToPagesAfterEnablingOverflow() throws {
        guard let hinge = XCUIDevice.shared.hinge else { throw XCTSkip("Requires iPhone Duo") }
        let originalAngle = hinge.angle
        defer { hinge.angle = originalAngle }
        hinge.angle = .pi
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        app.launch()
        openVC("Pages")
        app.buttons["pages-toolbar-settings"].tap()
        for page in ["viewSource", "settings"] {
            openPageSettings(page)
            togglePage(page)
            backToSettings()
        }
        app.buttons["close-pages-settings"].tap()
        hinge.angle = .pi * 2 / 3
        XCTAssertTrue(app.buttons["launch-page-host"].waitForExistence(timeout: 5))
        app.buttons["pages-toolbar-settings"].tap()
        XCTAssertTrue(app.buttons["host-settings-link"].waitForExistence(timeout: 5))
        let verticalPages = app.buttons.matching(NSPredicate(
            format: "label == %@ AND identifier BEGINSWITH %@", "Pages", "square.grid.2x2"
        )).firstMatch
        let pages = tabButtons["Pages"].exists ? tabButtons["Pages"].firstMatch : verticalPages
        XCTAssertTrue(pages.exists)
        let more = app.buttons["More"].firstMatch
        XCTAssertTrue(more.exists)
        if abs(pages.frame.midY - more.frame.midY) < 20 {
            XCTAssertLessThan(pages.frame.midX, more.frame.midX - 30)
        } else {
            XCTAssertLessThan(pages.frame.midY, more.frame.midY - 30)
        }
        pages.tap()
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Book mode Pages remains reachable after enabling overflow"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertTrue(app.buttons["launch-page-host"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["launch-page-host"].isHittable)

        hinge.angle = .pi
        let unfoldedLayout = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.app.buttons["launch-page-connectivity"].frame.minX - self.app.buttons["launch-page-host"].frame.maxX < 20
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [unfoldedLayout], timeout: 5), .completed)
        app.buttons["pages-toolbar-settings"].tap()
        XCTAssertTrue(app.buttons["edit-page-order"].waitForExistence(timeout: 5))
        app.buttons["edit-page-order"].tap()
        let host = app.cells.containing(.button, identifier: "host-settings-link").firstMatch
        let ping = app.cells.containing(.button, identifier: "ping-settings-link").firstMatch
        host.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -24, dy: 0))
            .press(forDuration: 0.5, thenDragTo: ping.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.95)).withOffset(CGVector(dx: -24, dy: 0)))
        let orderButton = app.buttons["edit-page-order"]
        XCTAssertEqual(orderButton.label, "Done")
        orderButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let finishedEditing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Edit"), object: orderButton)
        XCTAssertEqual(XCTWaiter.wait(for: [finishedEditing], timeout: 5), .completed)
        XCTAssertLessThan(app.buttons["connectivity-settings-link"].frame.minY, app.buttons["host-settings-link"].frame.minY)
        pages.tap()
        XCTAssertTrue(app.buttons["launch-page-host"].waitForExistence(timeout: 5))
        hinge.angle = .pi * 2 / 3
        let bookLayout = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let middle = self.app.windows.firstMatch.frame.midX
            return self.app.buttons["launch-page-host"].frame.maxX < middle - 10 &&
                self.app.buttons["launch-page-connectivity"].frame.minX > middle + 10
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [bookLayout], timeout: 5), .completed)

        app.buttons["pages-toolbar-settings"].tap()
        openPageSettings("settings")
        togglePage("settings")
        XCTAssertTrue(app.buttons["launch-page-host"].waitForExistence(timeout: 5))
        app.buttons["pages-toolbar-settings"].tap()
        openPageSettings("viewSource")
        togglePage("viewSource")
        backToSettings()
        app.buttons["close-pages-settings"].tap()
        XCTAssertFalse(more.exists)
        pages.tap()
        XCTAssertTrue(app.buttons["launch-page-host"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testBookModeKeepsPagesInTheirRegions() throws {
        try checkBookModePages(accessibilityText: false)
    }

    @MainActor
    func testBookModeKeepsAccessibilityPagesInTheirRegions() throws {
        try checkBookModePages(accessibilityText: true)
    }

    @MainActor
    private func checkBookModePages(accessibilityText: Bool) throws {
        guard let hinge = XCUIDevice.shared.hinge else { throw XCTSkip("Requires iPhone Duo") }
        let originalAngle = hinge.angle
        defer {
            hinge.angle = originalAngle
            XCUIDevice.shared.orientation = .portrait
        }
        hinge.angle = .pi
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        if accessibilityText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        openVC("Pages")
        let host = app.buttons["launch-page-host"]
        let connectivity = app.buttons["launch-page-connectivity"]
        XCTAssertTrue(host.waitForExistence(timeout: 5))

        hinge.angle = .pi * 2 / 3
        let bookLayout = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let middle = self.app.windows.firstMatch.frame.midX
            return host.frame.maxX < middle - 10 && connectivity.frame.minX > middle + 10
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [bookLayout], timeout: 5), .completed)
        XCTAssertTrue(host.isHittable)
        XCTAssertTrue(connectivity.isHittable)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = accessibilityText ? "Book mode Pages accessibility text" : "Book mode Pages"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        hinge.angle = .pi
        let unfoldedLayout = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            if accessibilityText {
                return host.frame.maxX > self.app.windows.firstMatch.frame.midX &&
                    connectivity.frame.minY >= host.frame.maxY
            }
            return connectivity.frame.minX - host.frame.maxX < 20
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [unfoldedLayout], timeout: 5), .completed)
        if accessibilityText {
            let collection = app.collectionViews.firstMatch
            let viewport = collection.frame
            let window = app.windows.firstMatch.frame
            XCTAssertEqual(viewport.minX, window.minX, accuracy: 1)
            XCTAssertEqual(viewport.maxX, window.maxX, accuracy: 1)
            XCTAssertEqual(viewport.minY, window.minY, accuracy: 1)
            XCTAssertEqual(viewport.maxY, window.maxY, accuracy: 1)
            attachScreenshot("Pages resting with accessibility text")
            let initialY = host.frame.minY
            collection.swipeUp(velocity: .slow)
            XCTAssertTrue(!host.exists || host.frame.minY < initialY - 50)
            attachScreenshot("Pages scrolled behind system bars")
            collection.swipeDown(velocity: .slow)
            XCTAssertTrue(host.waitForExistence(timeout: 5))
        }
        app.buttons["launch-page-host"].tap()
        XCTAssertTrue(app.navigationBars["Host Guide"].waitForExistence(timeout: 5))
    }

    func testPageVisibilityPersists() {
        let tabs = tabButtons
        tabs["Pages"].firstMatch.tap()
        app.buttons["pages-toolbar-settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        attachScreenshot("Settings")
        openPageSettings("scanner")
        togglePage("scanner")
        XCTAssertEqual(app.switches["show-page-scanner"].value as? String, "0")
        backToSettings()
        openPageSettings("viewSource")
        togglePage("viewSource")
        XCTAssertEqual(app.switches["show-page-viewSource"].value as? String, "1")

        XCTAssertFalse(tabs["Scanner"].exists)
        XCTAssertTrue(tabs["View Source"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(tabs["More"].exists)

        attachScreenshot("View Source settings")

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        XCTAssertTrue(tabs["Pages"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(tabs["View Source"].firstMatch.exists)
        XCTAssertFalse(tabs["Scanner"].exists)
        XCTAssertFalse(tabs["More"].exists)
    }

    func testGridEditOrderPersistsWithoutReorderingTabs() {
        openVC("Pages")
        func assertTabOrder() {
            let previous = app.buttons["Previous Page"].firstMatch
            if !tab("Host").exists, previous.exists { previous.tap() }
            XCTAssertTrue(tab("Host").waitForExistence(timeout: 5))
            XCTAssertLessThan(tab("Host").frame.minX, tab("Connectivity").frame.minX)
        }
        func tab(_ name: String) -> XCUIElement {
            if app.tabBars.firstMatch.exists { return tabButtons[name] }
            // The floating tab bar and the grid can both have a button with this label.
            return app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH 'launch-page-')", name)).firstMatch
        }
        let host = app.buttons["launch-page-host"]
        let connectivity = app.buttons["launch-page-connectivity"]
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        // A scroll beginning where the old handle was must not reorder cards.
        let initialOrder = app.collectionViews.cells.allElementsBoundByIndex.map(\.label)
        host.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.2))
            .press(forDuration: 0, thenDragTo: connectivity.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.2)))
        XCTAssertEqual(app.collectionViews.cells.allElementsBoundByIndex.map(\.label), initialOrder)
        host.press(forDuration: 1)
        let edit = app.buttons["Edit Pages"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Remove from Tab Bar"].exists)
        XCTAssertTrue(app.buttons["Remove from Pages Grid"].exists)
        edit.tap()
        let done = app.buttons["pages-edit-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let hostCell = app.cells["launch-page-host"]
        let connectivityCell = app.cells["launch-page-connectivity"]
        hostCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.3, thenDragTo: connectivityCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        attachScreenshot("Pages editing with minus controls")
        let pingCell = app.cells["launch-page-ping"]
        let minus = pingCell.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.06))
        minus.tap()
        let confirmation = app.alerts.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Cancel"].tap()
        XCTAssertTrue(pingCell.exists)
        minus.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Remove from Pages"].tap()
        XCTAssertTrue(pingCell.waitForNonExistence(timeout: 5))
        XCTAssertTrue(tab("Ping").exists)
        done.tap()
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        let reordered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            connectivity.frame.minX < host.frame.minX
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [reordered], timeout: 5), .completed)
        assertTabOrder()

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        openVC("Pages")
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["pages-edit-done"].exists)
        XCTAssertFalse(app.buttons["launch-page-ping"].exists)
        XCTAssertTrue(tab("Ping").exists)
        XCTAssertLessThan(connectivity.frame.minX, host.frame.minX)
        assertTabOrder()
    }

    func testGridVisibilityPersistsWithoutHidingTab() {
        openVC("Pages")
        app.buttons["pages-toolbar-settings"].tap()
        openPageSettings("host")
        let tabToggle = app.switches["show-page-host"]
        let gridToggle = app.switches["show-grid-page-host"]
        XCTAssertEqual(tabToggle.value as? String, "1")
        XCTAssertEqual(gridToggle.value as? String, "1")
        toggleSwitch(gridToggle)
        XCTAssertEqual(gridToggle.value as? String, "0")
        XCTAssertEqual(tabToggle.value as? String, "1")
        backToSettings()
        app.buttons["close-pages-settings"].tap()
        XCTAssertFalse(app.buttons["launch-page-host"].exists)
        XCTAssertTrue(tabButtons["Host"].exists)
        XCTAssertTrue(app.buttons["launch-page-connectivity"].exists)

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        openVC("Pages")
        XCTAssertFalse(app.buttons["launch-page-host"].exists)
        XCTAssertTrue(tabButtons["Host"].exists)
        app.buttons["pages-toolbar-settings"].tap()
        openPageSettings("host")
        XCTAssertEqual(app.switches["show-grid-page-host"].value as? String, "0")
        XCTAssertEqual(app.switches["show-page-host"].value as? String, "1")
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
        tabs["Settings"].firstMatch.tap()
        let launcher = app.buttons["settings-pages-launcher"]
        XCTAssertTrue(launcher.waitForExistence(timeout: 5))
        launcher.tap()
        app.buttons["launch-page-viewSource"].tap()
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
        tabs["Host"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Host Guide"].waitForExistence(timeout: 5))

        tabs["Settings"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
        app.navigationBars["View Source"].buttons.firstMatch.tap()
        app.buttons["pages-toolbar-settings"].tap()
        openPageSettings("pages")
        XCTAssertTrue(app.switches["show-page-pages"].waitForExistence(timeout: 5))
        togglePage("pages")
        XCTAssertEqual(app.switches["show-page-pages"].value as? String, "1")
        backToSettings()
        openPageSettings("host")
        XCTAssertTrue(app.buttons["Tools"].exists)
    }

    func testLaunchingTabFromSettingsSheetDismissesSheet() {
        openVC("Pages")
        app.buttons["pages-toolbar-settings"].tap()
        openPageSettings("settings")
        togglePage("settings")
        backToSettings()
        openPageSettings("pages")
        togglePage("pages")
        backToSettings()
        openSettingsPagesLauncher()

        app.buttons["launch-page-viewSource"].tap()
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
        app.navigationBars["View Source"].buttons.firstMatch.tap()
        app.buttons["launch-page-host"].tap()
        let hostVisible = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"),
            object: app.navigationBars["Host Guide"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [hostVisible], timeout: 5), .completed)
        XCTAssertFalse(app.buttons["launch-page-host"].exists)
        attachScreenshot("Host revealed after launching from Settings sheet")

        openVC("Settings")
        openSettingsPagesLauncher()
        app.buttons["launch-page-host"].tap()
        XCTAssertTrue(app.navigationBars["Host Guide"].isHittable)
    }

    func testSettingsPageLinksAndOrderPersist() {
        tabButtons["Pages"].firstMatch.tap()
        app.buttons["pages-toolbar-settings"].tap()
        for page in ["host", "connectivity", "ping", "scanner", "device", "viewSource", "pages", "settings"] {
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

    func testRemovingOverflowKeepsSettingsOpen() throws {
        try XCTSkipIf(app.windows.firstMatch.frame.width >= 600, "Exercises compact overflow")
        openVC("Settings")
        openPageSettings("settings")
        togglePage("settings")
        XCTAssertTrue(tabButtons["More"].waitForExistence(timeout: 5))
        togglePage("settings")
        XCTAssertEqual(app.switches["show-page-settings"].value as? String, "0")
        XCTAssertFalse(tabButtons["More"].exists)
        attachScreenshot("Settings after removing overflow")
        backToSettings()
        app.buttons["close-pages-settings"].tap()
        XCTAssertTrue(app.buttons["launch-page-host"].waitForExistence(timeout: 5))
    }

    func testVisibilityChangesPreserveOtherTabNavigation() {
        openVC("Settings")
        openPageSettings("scanner")
        togglePage("scanner")
        backToSettings()
        openPageSettings("settings")
        togglePage("settings")
        backToSettings()
        app.buttons["close-pages-settings"].tap()

        openVC("Host")
        let draft = app.textFields["URL"]
        draft.tap()
        // An invalid URL exercises local input without starting a network lookup.
        draft.typeText("http://[\n")

        openVC("Pages")
        app.buttons["launch-page-viewSource"].tap()
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))

        // Cross the five-tab overflow boundary in both directions while another
        // tab has a pushed destination. Rebuilding the TabView would lose it.
        for visible in [true, false] {
            openVC("Settings")
            openPageSettings("scanner")
            togglePage("scanner")
            XCTAssertEqual(app.switches["show-page-scanner"].value as? String, visible ? "1" : "0")
            XCTAssertEqual(app.buttons["More"].exists, visible)
            let stateAfterToggle = XCTAttachment(string: app.debugDescription)
            stateAfterToggle.name = "Navigation after overflow changes"
            stateAfterToggle.lifetime = .keepAlways
            add(stateAfterToggle)
            let screenAfterToggle = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenAfterToggle.name = "Navigation after overflow changes"
            screenAfterToggle.lifetime = .keepAlways
            add(screenAfterToggle)
            backToSettings()
            openVC("Host")
            XCTAssertEqual(draft.value as? String, "http://[")
            openVC("Pages")
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "Pages destination after changing overflow"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
        }
    }

    func testRegularNavigationPreservesOrderWithoutMore() throws {
        try XCTSkipIf(app.windows.firstMatch.frame.width < 600, "Exercises regular-width navigation")
        openVC("Pages")
        app.buttons["pages-toolbar-settings"].tap()
        openPageSettings("viewSource")
        togglePage("viewSource")
        backToSettings()
        app.buttons["edit-page-order"].tap()
        XCTAssertFalse(app.staticTexts["More"].exists)
        let footer = app.staticTexts["All pages fit in the tab bar."]
        for _ in 0 ..< 4 where !footer.exists {
            app.swipeUp()
        }
        XCTAssertTrue(footer.exists)
        attachScreenshot("iPad Settings without overflow")
        app.buttons["close-pages-settings"].tap()
        showSidebar()
        let sidebar = app.collectionViews.containing(.cell, identifier: "Pages").firstMatch
        let scanner = sidebar.cells["Scanner"].firstMatch
        let source = sidebar.cells["View Source"].firstMatch
        let pages = sidebar.cells["Pages"].firstMatch
        XCTAssertTrue(scanner.waitForExistence(timeout: 5))
        XCTAssertLessThan(scanner.frame.minY, source.frame.minY)
        XCTAssertLessThan(source.frame.minY, pages.frame.minY)
        attachScreenshot("iPad native sidebar follows saved order")

        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        showSidebar()
        XCTAssertTrue(scanner.waitForExistence(timeout: 5))
        XCTAssertLessThan(scanner.frame.minY, source.frame.minY)
        XCTAssertLessThan(source.frame.minY, pages.frame.minY)
    }

    func testNativeTabNavigation() {
        for (tab, title) in [
            ("Host", "Host Information"), ("Connectivity", "Interfaces"),
            ("Ping", "Ping"), ("Scanner", "Scanner"), ("Device", "Device"),
            ("View Source", "View Source"), ("Settings", "Settings"),
        ] {
            openVC(tab)
            if tab == "Connectivity", app.buttons["Not Now"].waitForExistence(timeout: 2) {
                app.buttons["Not Now"].tap()
            }
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
        }
        XCTAssertFalse(app.navigationBars["Navigation"].exists)
    }

    func testLandscapeOverflowKeepsPagesAccessible() throws {
        try XCTSkipIf(app.windows.firstMatch.frame.width >= 600, "Exercises native iPhone overflow")
        openVC("Settings")
        for page in ["viewSource", "settings"] {
            openPageSettings(page)
            togglePage(page)
            backToSettings()
        }
        app.buttons["close-pages-settings"].tap()
        XCTAssertTrue(tabButtons["Pages"].exists)

        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = self.app.windows.firstMatch.frame
            return frame.width > frame.height
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 5), .completed)
        XCTAssertTrue(tabButtons["More"].waitForExistence(timeout: 5))
        XCTAssertTrue(tabButtons["Pages"].exists)
        XCTAssertFalse(tabButtons["Scanner"].exists)

        tabButtons["More"].tap()
        let scanner = app.tables.cells.containing(.staticText, identifier: "Scanner").firstMatch
        XCTAssertTrue(scanner.waitForExistence(timeout: 5))
        scanner.tap()
        XCTAssertTrue(app.navigationBars["Scanner"].waitForExistence(timeout: 5))
        tabButtons["Pages"].tap()
        XCTAssertTrue(app.buttons["launch-page-host"].waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Landscape iPhone keeps Pages accessible"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testSettingsNavigation() {
        openVC("Settings")
        openPageSettings("host")
        app.buttons["host-tools-settings"].tap()
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 5))
        app.navigationBars["Tools"].buttons["Edit"].tap()
        XCTAssertTrue(app.navigationBars["Tools"].buttons["Done"].waitForExistence(timeout: 5))
        app.navigationBars["Tools"].buttons["Done"].tap()
        app.navigationBars["Tools"].buttons.firstMatch.tap()
        XCTAssertTrue(app.switches["show-page-host"].waitForExistence(timeout: 5))
        backToSettings()
    }

    func testRestoresSelectedTab() {
        openVC("Ping")
        app.terminate()
        app.launchArguments.removeAll { $0 == "UI-Testing" }
        app.launch()
        XCTAssertTrue(app.navigationBars["Ping"].waitForExistence(timeout: 5))
    }

    func testOverflowNavigationHasOneBar() throws {
        try XCTSkipIf(app.windows.firstMatch.frame.width >= 600, "Requires the native More tab")
        openVC("Settings")
        for page in ["viewSource", "settings"] {
            openPageSettings(page)
            togglePage(page)
            backToSettings()
        }
        app.buttons["close-pages-settings"].tap()
        openVC("Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).count, 1)
        openPageSettings("host")
        app.buttons["Tools"].tap()
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "BackButton").allElementsBoundByIndex.filter(\.isHittable).count, 1)
        attachScreenshot("Single bar native overflow navigation")
        app.navigationBars["Tools"].buttons.firstMatch.tap()
        backToSettings()
        tabButtons["More"].tap()
        let source = app.tables.cells.containing(.staticText, identifier: "View Source").firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["More"].staticTexts["More"].isHittable)
        source.tap()
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).count, 1)
    }

    func testReopensOverflowTabAfterNestedNavigation() throws {
        try XCTSkipIf(app.windows.firstMatch.frame.width >= 600, "Requires the native More tab")
        openVC("Settings")
        openPageSettings("settings")
        togglePage("settings")
        backToSettings()
        app.buttons["close-pages-settings"].tap()
        openVC("Settings")
        openPageSettings("host")
        app.buttons["Tools"].tap()
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 5))
        openVC("Host")
        XCTAssertTrue(app.navigationBars["Host Information"].waitForExistence(timeout: 5))
        openVC("Settings")
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 5))
        attachScreenshot("Native overflow Settings preserves navigation")
        openVC("View Source")
        XCTAssertTrue(app.navigationBars["View Source"].waitForExistence(timeout: 5))
    }
}

extension EC3730UITests {
    private func openTimeMachineWithLocalLookups() {
        // URL parsing saves real snapshots without submitting network requests.
        let disabled = [
            "Simple IP Lookup", "Free WHOIS", "WHOIS", "DNS", "Reputation", "Contacts", "Geolocation",
            "Website Categorization", "Google Web Risk Lookup API", "NSFW Check", "Domain Availability",
            "Reverse IP", "Reverse MX", "Reverse NS", "Reverse DNS", "Reverse WHOIS", "Subdomains",
            "Domains & Subdomains Discovery", "IP Netblocks", "SSL Certificates", "Threat Intelligence",
            "Website Screenshot", "Domain Info", "VPN & Proxy Detection", "Website Technologies", "Typosquatting",
        ]
        app.terminate()
        let disabledArgument = "(" + disabled.map { "\"\($0)\"" }.joined(separator: ",") + ")"
        app.launchArguments += ["-hostviewmodel.hidden", disabledArgument]
        app.launch()
        openVC("Host")
        let address = "https://time-machine-\(UUID().uuidString.lowercased()).invalid/path?value=1"
        let input = app.textFields["URL"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(address)
        let submit = app.buttons["host-query-submit"]
        XCTAssertTrue(submit.isEnabled, app.debugDescription)
        for _ in 0 ..< 4 {
            submit.tap()
            let finished = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "isEnabled == true"), object: submit
            )
            XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 10), .completed, app.debugDescription)
        }
        app.buttons["host-query-history"].tap()
        let thread = app.buttons["queryThread-\(address)"]
        XCTAssertTrue(thread.waitForExistence(timeout: 5))
        thread.tap()
        app.buttons["queryTimeMachine"].tap()
    }

    private func openSettingsPagesLauncher() {
        let launcher = app.buttons.matching(identifier: "settings-pages-launcher")
            .allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(launcher)
        launcher?.tap()
    }

    private func assertToolCreditCost(_ credits: Int) {
        let row = app.descendants(matching: .any).matching(identifier: "tool-credit-cost").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", credits.formatted()), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed, app.debugDescription)
    }

    private func openPageSettings(_ page: String) {
        let link = app.buttons["\(page)-settings-link"]
        let list = app.collectionViews.containing(.button, identifier: "host-settings-link").firstMatch
        // A full swipe can carry the row under the sheet's navigation bar.
        for _ in 0 ..< 5 {
            if link.exists, link.isHittable { break }
            let area: XCUIElement = list.exists ? list : app
            let start = area.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -140)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        XCTAssertTrue(app.switches["show-page-\(page)"].waitForExistence(timeout: 5))
    }

    private func backToSettings() {
        let titles = ["Host", "Connectivity", "Ping", "Scanner", "Device", "View Source", "Pages", "Settings Tab"]
        let back = titles.map { app.navigationBars[$0].buttons.firstMatch }.first { $0.exists && $0.isHittable }
            ?? app.buttons.matching(identifier: "BackButton").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(back)
        back?.tap()
        XCTAssertTrue(app.buttons["host-settings-link"].waitForExistence(timeout: 5))
    }

    private func attachScreenshot(_ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func togglePage(_ page: String) {
        toggleSwitch(app.switches["show-page-\(page)"])
    }

    private func toggleSwitch(_ toggle: XCUIElement) {
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let expectedValue = toggle.value as? String == "1" ? "0" : "1"
        let control = toggle.switches.firstMatch
        if control.exists {
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -30, dy: 0)).tap()
        }
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expectedValue), object: toggle)
        let result = XCTWaiter.wait(for: [changed], timeout: 5)
        if result != .completed {
            let state = XCTAttachment(string: app.debugDescription)
            state.lifetime = .keepAlways
            add(state)
            let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screen.lifetime = .keepAlways
            add(screen)
        }
        XCTAssertEqual(result, .completed)
    }

    private func showSidebar() {
        // Host also appears in the Pages grid. Only the sidebar has its own Pages row.
        let item = app.collectionViews.cells["Pages"].firstMatch
        if !item.exists || !item.isHittable {
            let toggle = app.buttons["ToggleSideBar"]
            if toggle.exists { toggle.tap() }
        }
    }

    func testWiFiPermissionIsExplainedBeforeRequestAndAfterDenial() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let permissionAlert = springboard.alerts.firstMatch
        XCTAssertFalse(permissionAlert.waitForExistence(timeout: 2))
        XCTAssertFalse(app.staticTexts["See your Wi-Fi details"].exists)

        openVC("Connectivity")
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 5))
        attachScreenshot("Wi-Fi permission onboarding")
        XCTAssertFalse(permissionAlert.exists)
        app.buttons["Not Now"].tap()
        XCTAssertFalse(permissionAlert.exists)

        openVC("Host")
        openVC("Connectivity")
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 5))
        app.buttons["Continue"].tap()
        XCTAssertTrue(permissionAlert.waitForExistence(timeout: 5))
        permissionAlert.buttons["Don’t Allow"].tap()
        XCTAssertFalse(app.buttons["Open Settings"].exists)

        openVC("Host")
        XCTAssertFalse(app.staticTexts["See your Wi-Fi details"].exists)
        openVC("Connectivity")
        XCTAssertTrue(app.buttons["Open Settings"].waitForExistence(timeout: 5))
        attachScreenshot("Wi-Fi permission denied")
        app.buttons["Not Now"].tap()
        app.buttons["Reload"].tap()
        XCTAssertFalse(app.buttons["Open Settings"].exists)

        openVC("Host")
        openVC("Connectivity")
        XCTAssertTrue(app.buttons["Open Settings"].waitForExistence(timeout: 5))
        app.buttons["Open Settings"].tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 5))
        app.activate()
        XCTAssertFalse(app.buttons["Open Settings"].exists)
    }

    func testHiddenConnectivityExplainsPermissionOnEachVisit() {
        openVC("Pages")
        let connectivity = app.buttons["launch-page-connectivity"]
        XCTAssertTrue(connectivity.waitForExistence(timeout: 5))
        connectivity.press(forDuration: 1)
        app.buttons["Remove from Tab Bar"].tap()
        connectivity.tap()
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 5))
        app.buttons["Not Now"].tap()

        let permissionAlert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertFalse(permissionAlert.exists)
        app.navigationBars["Interfaces"].buttons["Pages"].tap()
        connectivity.tap()
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 5))
        app.buttons["Continue"].tap()
        XCTAssertTrue(permissionAlert.waitForExistence(timeout: 5))
        permissionAlert.buttons["Don’t Allow"].tap()

        app.navigationBars["Interfaces"].buttons["Pages"].tap()
        connectivity.tap()
        XCTAssertTrue(app.buttons["Open Settings"].waitForExistence(timeout: 5))
    }

    func testAllowingWiFiAccessStopsExplanations() {
        openVC("Connectivity")
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 5))
        app.buttons["Continue"].tap()

        let permissionAlert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(permissionAlert.waitForExistence(timeout: 5))
        permissionAlert.buttons["Allow While Using App"].tap()

        openVC("Host")
        openVC("Connectivity")
        XCTAssertFalse(app.staticTexts["See your Wi-Fi details"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["Reload"].isHittable)
    }

    private func openVC(_ key: String) {
        defer {
            if key == "Host", !name.contains("HostOnboardingGoal") {
                continueHostWelcomeIfNeeded()
            }
            if key == "Host", !name.contains("Onboarding"), !name.contains("HostStart") {
                let skip = app.buttons["host-onboarding-skip"]
                if skip.exists {
                    skip.tap()
                    app.sheets["Skip the guide?"].buttons["Skip Guide"].firstMatch.tap()
                    XCTAssertTrue(app.staticTexts["host-start-title"].waitForNonExistence(timeout: 5))
                }
            }
        }
        let updateAlert = app.alerts["Update Available!"]
        if updateAlert.exists { updateAlert.buttons["Okay"].tap() }
        let tab = tabButtons[key]
        if tab.exists {
            tab.tap()
            return
        }
        if !app.tabBars.firstMatch.exists {
            showSidebar()
            let item = app.collectionViews.cells[key].firstMatch
            if item.exists, item.isHittable {
                item.tap()
                return
            }
            let button = app.buttons[key].firstMatch
            for direction in ["Next Page", "Previous Page"] where !button.isHittable {
                let page = app.buttons[direction].firstMatch
                if page.exists { page.tap() }
            }
            if button.exists, button.isHittable {
                button.tap()
                return
            }
        }
        let more = tabButtons["More"].exists ? tabButtons["More"] : app.buttons["More"].firstMatch
        if more.exists {
            more.tap()
            let option = app.tables.cells.containing(.staticText, identifier: key).firstMatch
            for _ in 0 ..< 2 where !option.isHittable {
                more.tap()
            }
            if option.isHittable {
                option.tap()
                return
            }
        }
        if key == "Pages" {
            openVC("Settings")
            app.buttons["settings-pages-launcher"].tap()
            return
        }
        openVC("Pages")
        let backToPages = app.navigationBars.buttons["Pages"].firstMatch
        if !app.buttons["pages-toolbar-settings"].isHittable, backToPages.exists {
            backToPages.tap()
        }
        if key == "Settings" {
            app.buttons["pages-toolbar-settings"].tap()
        } else {
            let identifiers = ["Host": "host", "Connectivity": "connectivity", "Ping": "ping",
                               "Scanner": "scanner", "Device": "device", "View Source": "viewSource"]
            guard let page = identifiers[key] else {
                XCTFail("No navigation destination for \(key)")
                return
            }
            app.buttons["launch-page-\(page)"].tap()
        }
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

extension XCUIApplication {
    func closeHostGuide() {
        buttons["host-finish-onboarding"].tap()
        let close = sheets["Close the guide?"].buttons["Close Guide"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(buttons["host-finish-onboarding"].waitForNonExistence(timeout: 5))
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

private extension XCUIElement {
    func clearAndEnterText(_ text: String) {
        tap()
        let current = value as? String ?? ""
        if !current.isEmpty {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        typeText(text)
    }
}

extension EC3730UITests {
    func testCollapsedSourceHeaderDoesNotReceiveTaps() {
        openVC("View Source")
        let share = app.buttons["Share source"]
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        loadSourceURL("about:blank")
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: share)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 10), .completed)

        let language = app.buttons["source-language"]
        let languageX = language.frame.midX
        let handle = app.buttons["source-panel-handle"]
        handle.tap()
        waitForSourcePanel("Collapsed")

        let address = app.textFields["source-url"]
        let go = app.buttons["source-go"]
        // The clipped header used to receive these taps through the URL row.
        for x in [go.frame.midX, languageX] {
            if handle.value as? String != "Collapsed" {
                handle.tap()
                waitForSourcePanel("Collapsed")
            }
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x, dy: handle.frame.maxY + 3))
                .tap()
            XCTAssertTrue(address.isHittable)
            XCTAssertTrue(go.isHittable)
            XCTAssertFalse(app.buttons["CSS"].exists)
        }

        if app.keyboards.firstMatch.exists {
            go.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        }
        if handle.value as? String == "Collapsed" { handle.tap() }
        waitForSourcePanel("Expanded")
        XCTAssertTrue(share.isHittable)
        language.tap()
        XCTAssertTrue(app.buttons["CSS"].waitForExistence(timeout: 5))
        app.buttons["CSS"].tap()
        XCTAssertTrue(app.buttons["JSON5"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(language.label.contains("CSS"), language.debugDescription)
        attachScreenshot("SourceLanguageSelection")
    }

    func testSourcePanelAllowsTappingTheLastWebpageControl() throws {
        let ready = expectation(description: "Source fixture is listening")
        let server = try SourcePageTestServer(ready: ready)
        server.start()
        defer { server.stop() }
        wait(for: [ready], timeout: 5)

        openVC("View Source")
        let handle = app.buttons["source-panel-handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 10))
        handle.tap()
        waitForSourcePanel("Collapsed")
        loadSourceURL(server.url(path: "/bottom"))

        let web = app.webViews.firstMatch
        let top = web.buttons["Top action"]
        XCTAssertTrue(top.waitForExistence(timeout: 10))
        // The real webpage, rather than a mirrored background, extends beneath the bars.
        XCTAssertTrue(web.frame.contains(app.buttons["source-go"].frame))
        if app.tabBars.firstMatch.exists {
            let tabBar = app.tabBars.firstMatch.frame
            XCTAssertTrue(web.frame.contains(CGPoint(x: web.frame.midX, y: tabBar.midY)))
        }
        let back = app.buttons["BackButton"]
        // Duo puts this action beside the page; phones keep it in the top navigation bar.
        if back.exists, back.frame.minX > web.frame.midX {
            XCTAssertLessThanOrEqual(web.frame.maxX, back.frame.minX)
        }
        let navigationBar = app.navigationBars["View Source"]
        if navigationBar.exists {
            XCTAssertGreaterThanOrEqual(top.frame.minY, navigationBar.frame.maxY)
        }
        top.tap()
        XCTAssertTrue(web.buttons["Top action tapped"].waitForExistence(timeout: 5))

        let bottom = web.buttons["Bottom action"]
        XCTAssertTrue(bottom.waitForExistence(timeout: 10))
        for _ in 0 ..< 5 { web.swipeUp() }
        let abovePanel = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            bottom.frame.maxY <= handle.frame.minY
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [abovePanel], timeout: 5), .completed)
        bottom.tap()
        XCTAssertTrue(web.buttons["Bottom action tapped"].waitForExistence(timeout: 5))
    }

    func testSourceKeepsFixedWebpageControlsClearOfChrome() throws {
        let ready = expectation(description: "Source fixture is listening")
        let server = try SourcePageTestServer(ready: ready)
        server.start()
        defer { server.stop() }
        wait(for: [ready], timeout: 5)

        openVC("View Source")
        let handle = app.buttons["source-panel-handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 10))
        handle.tap()
        waitForSourcePanel("Collapsed")
        defer { XCUIDevice.shared.orientation = .portrait }

        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            loadSourceURL(server.url(path: "/fixed"))
            let web = app.webViews.firstMatch
            XCTAssertTrue(web.buttons["Pinned left"].waitForExistence(timeout: 10))

            for scrolled in [false, true] {
                if scrolled { web.swipeUp() }
                attachScreenshot("Fixed controls \(orientation), scrolled: \(scrolled)")
                for title in ["Pinned left", "Pinned right", "Pinned footer"] {
                    let control = web.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
                    XCTAssertTrue(control.isHittable, title)
                    // WebKit can report subpixel offsets while a scroll finishes bouncing.
                    XCTAssertGreaterThanOrEqual(control.frame.minX, web.frame.minX - 1, title)
                    XCTAssertLessThanOrEqual(control.frame.maxX, web.frame.maxX + 1, title)
                    XCTAssertGreaterThanOrEqual(control.frame.minY, web.frame.minY - 1, title)
                    XCTAssertLessThanOrEqual(control.frame.maxY, handle.frame.minY, title)
                    // Duo can retain the navigation bar's old bounds after hiding its title on scroll.
                    let chrome = app.navigationBars.buttons.allElementsBoundByIndex
                        + app.navigationBars.staticTexts.allElementsBoundByIndex
                        + app.statusBars.allElementsBoundByIndex
                    for item in chrome where item.isHittable {
                        XCTAssertFalse(control.frame.insetBy(dx: 1, dy: 1).intersects(item.frame), "\(title) overlaps \(item)")
                    }
                    for action in [app.buttons["BackButton"], app.buttons["Refresh"]] where action.exists {
                        XCTAssertFalse(control.frame.intersects(action.frame), "\(title) overlaps \(action.label)")
                    }
                    control.tap()
                    XCTAssertTrue(web.buttons["\(title) tapped"].waitForExistence(timeout: 5))
                }
            }
            attachScreenshot("Fixed webpage controls \(orientation)")
        }
    }

    func testSourceLoadCompletesAfterReopeningThePage() throws {
        let ready = expectation(description: "Source fixture is listening")
        let resourceRequested = expectation(description: "Page is waiting for its image")
        let server = try SourcePageTestServer(ready: ready, resourceRequested: resourceRequested)
        server.start()
        defer { server.stop() }
        wait(for: [ready], timeout: 5)

        openVC("View Source")
        XCTAssertTrue(app.buttons["Share source"].waitForExistence(timeout: 10))
        loadSourceURL(server.url(path: "/slow"))
        wait(for: [resourceRequested], timeout: 10)
        XCTAssertTrue(app.buttons["Stop loading"].exists)
        XCTAssertFalse(app.buttons["Share source"].isEnabled)

        let inlineBack = app.navigationBars["View Source"].buttons["Pages"]
        if inlineBack.exists {
            inlineBack.tap()
        } else {
            // Duo places navigation actions in its side toolbar.
            app.buttons["BackButton"].tap()
        }
        XCTAssertTrue(app.buttons["launch-page-viewSource"].waitForExistence(timeout: 5))
        app.buttons["launch-page-viewSource"].tap()
        XCTAssertTrue(app.buttons["Share source"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Share source"].isEnabled)
        server.finishLoading()

        let completed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true"), object: app.buttons["Share source"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 10), .completed)
        XCTAssertFalse(app.buttons["Stop loading"].exists)
    }

    private func loadSourceURL(_ url: String) {
        let address = app.textFields["source-url"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        app.buttons["Clear URL"].tap()
        address.typeText(url)
        app.buttons["source-go"].tap()
    }

    func testSourcePanelKeepsControlsUsableWhenResizing() {
        openVC("View Source")
        let handle = app.buttons["source-panel-handle"]
        let address = app.textFields["source-url"]
        XCTAssertTrue(handle.waitForExistence(timeout: 10))
        XCTAssertTrue(address.exists)
        address.tap()
        app.buttons["Clear URL"].tap()
        address.typeText("about:blank")
        app.buttons["source-go"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, "about:blank")
        let expandedY = handle.frame.minY
        let controlsBottom = app.buttons["source-go"].frame.maxY
        let originalURL = "about:blank"

        handle.tap()
        waitForSourcePanel("Collapsed")
        XCTAssertGreaterThan(handle.frame.minY, expandedY)
        XCTAssertEqual(app.buttons["source-go"].frame.maxY, controlsBottom, accuracy: 2)
        XCTAssertTrue(address.isHittable)
        attachScreenshot("SourceCollapsed")

        address.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["source-go"].isHittable)
        app.buttons["source-go"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, originalURL)
        waitForSourcePanel("Collapsed")

        handle.tap()
        waitForSourcePanel("Expanded")
        XCTAssertEqual(handle.frame.minY, expandedY, accuracy: 2)
        XCTAssertTrue(app.buttons["source-language"].isHittable)
        attachScreenshot("SourceExpanded")

        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 50 - start.screenPoint.y)))
        waitForSourcePanel("Expanded")
        XCTAssertLessThan(handle.frame.minY, expandedY - 30)
        XCTAssertEqual(app.buttons["source-go"].frame.maxY, controlsBottom, accuracy: 2)
        XCTAssertTrue(address.isHittable)
        attachScreenshot("SourceFull")

        let full = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        full.press(forDuration: 0.1, thenDragTo: full.withOffset(CGVector(dx: 0, dy: app.frame.maxY - 60 - full.screenPoint.y)))
        waitForSourcePanel("Collapsed")
        XCTAssertTrue(address.isHittable)
        XCTAssertEqual(address.value as? String, originalURL)
        XCTAssertTrue(app.buttons["source-go"].isHittable)
        XCTAssertEqual(app.buttons["source-go"].frame.maxY, controlsBottom, accuracy: 2)
    }

    private func waitForSourcePanel(_ value: String) {
        let settled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value),
            object: app.buttons["source-panel-handle"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
    }
}

/// Local HTTP responses keep the page loading until the test has reopened it.
private final class SourcePageTestServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "netutils.ui-tests.source")
    private var pendingImages: [NWConnection] = []
    private var finishedLoading = false
    private let resourceRequested: XCTestExpectation?
    private let image = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j2ioAAAAASUVORK5CYII=")!

    init(ready: XCTestExpectation, resourceRequested: XCTestExpectation? = nil) throws {
        listener = try NWListener(using: .tcp, on: .any)
        self.resourceRequested = resourceRequested
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: queue)
            receiveRequest(connection)
        }
    }

    func start() {
        listener.start(queue: queue)
    }

    func stop() {
        listener.cancel()
        queue.async { [self] in
            pendingImages.forEach { $0.cancel() }
            pendingImages.removeAll()
        }
    }

    func url(path: String) -> String {
        "http://127.0.0.1:\(listener.port!.rawValue)\(path)"
    }

    func finishLoading() {
        queue.async { [self] in
            finishedLoading = true
            pendingImages.forEach { respond($0, body: image, type: "image/png") }
            pendingImages.removeAll()
        }
    }

    private func receiveRequest(_ connection: NWConnection, buffered: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self else { return }
            let request = buffered + (data ?? Data())
            guard let text = String(data: request, encoding: .utf8), text.contains("\r\n\r\n") else {
                if complete || error != nil { connection.cancel() } else { receiveRequest(connection, buffered: request) }
                return
            }
            let path = text.split(separator: " ").dropFirst().first
            if path == "/delayed-image" {
                resourceRequested?.fulfill()
                if finishedLoading { respond(connection, body: image, type: "image/png") } else { pendingImages.append(connection) }
            } else {
                let content: String
                if path == "/slow" {
                    content = "<h1>Loading source fixture</h1><img src='/delayed-image'>"
                } else if path == "/fixed" {
                    content = """
                    <style>
                    body { background:#b9e3ff; }
                    button { height:44px; width:120px; }
                    header { position:fixed; top:0; left:0; right:0; display:flex;
                             justify-content:space-between; background:#b9e3ff; }
                    footer { position:fixed; bottom:0; left:0; right:0; text-align:center; }
                    </style>
                    <header>
                      <button onclick="this.innerText='Pinned left tapped'">Pinned left</button>
                      <button onclick="this.innerText='Pinned right tapped'">Pinned right</button>
                    </header>
                    <div style='height:1500px;padding-top:60px'>Scroll with fixed controls</div>
                    <footer><button onclick="this.innerText='Pinned footer tapped'">Pinned footer</button></footer>
                    """
                } else {
                    content = """
                    <button style='display:block;height:44px;width:180px;margin:0 auto'
                        onclick="this.innerText='Top action tapped'">Top action</button>
                    <div style='height:1500px'>Scroll down</div>
                    <button style='display:block;height:44px;width:180px;margin:0 auto'
                        onclick="this.innerText='Bottom action tapped'">Bottom action</button>
                    """
                }
                let html = """
                <html><head><meta name='viewport' content='width=device-width,initial-scale=1,viewport-fit=cover'></head>
                <body style='margin:0'>\(content)</body></html>
                """
                respond(connection, body: Data(html.utf8), type: "text/html")
            }
        }
    }

    private func respond(_ connection: NWConnection, body: Data, type: String) {
        let header = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}
