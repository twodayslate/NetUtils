import XCTest

extension XCUIApplication {
    static func isolatedForTesting() -> XCUIApplication {
        let application = XCUIApplication()
        // The environment survives relaunches even when UI-Testing is removed
        // to preserve preferences. A new app fixture always gets fresh history.
        application.launchEnvironment["NETUTILS_UI_TEST_STORE_ID"] = UUID().uuidString
        return application
    }
}
