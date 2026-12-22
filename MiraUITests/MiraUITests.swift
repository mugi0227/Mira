import XCTest

extension XCUIApplication {
    var miraChatButton: XCUIElement {
        tabBars.buttons["Mira"].firstMatch
    }

    /// Back to the calendar itself, even when settings is open on top of it.
    func openCalendar() {
        let tab = tabBars.buttons["カレンダー"].firstMatch
        tab.tap()
        if !buttons["homeSettingsButton"].waitForExistence(timeout: 2) { tab.tap() }
    }

    /// Settings opens from the gear at the top right of the calendar.
    func openSettings() {
        let gear = buttons["homeSettingsButton"]
        if !gear.waitForExistence(timeout: 2) { openCalendar() }
        XCTAssertTrue(gear.waitForExistence(timeout: 12))
        gear.tap()
        XCTAssertTrue(navigationBars["設定"].waitForExistence(timeout: 5))
    }
}

final class MiraUITests: XCTestCase {
    func testOnboardingReachesHome() {
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-reset-demo"]
        app.launch()

        let next = app.buttons["おすすめを確認"]
        if next.waitForExistence(timeout: 4) {
            next.tap()
            let start = app.buttons["余白を置いて始める"]
            XCTAssertTrue(start.waitForExistence(timeout: 3))
            start.tap()
        }

        XCTAssertTrue(app.miraChatButton.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["調整"].exists)
        XCTAssertTrue(app.tabBars.buttons["余白"].firstMatch.exists)
    }
}
