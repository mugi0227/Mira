import XCTest

final class HomeNudgeBannerUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    func testSoftMinimalBannerAndSettingPersistence() {
        launch(theme: "softMinimal")
        assertBannerPlacement()
        capture("home-nudge-soft-minimal")

        let friendMode = app.buttons["friendViewToggle"]
        friendMode.tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5))
        friendMode.tap()
        XCTAssertTrue(banner.waitForExistence(timeout: 5))

        app.buttons["設定"].firstMatch.tap()
        let picker = app.buttons["marginNudgeThresholdPicker"]
        for _ in 0..<5 where !picker.isHittable { app.swipeUp() }
        XCTAssertTrue(picker.isHittable)
        XCTAssertTrue(picker.label.contains("2.0倍") || (picker.value as? String)?.contains("2.0倍") == true)
        capture("home-nudge-settings")
        picker.tap()
        let off = app.buttons["オフ"]
        XCTAssertTrue(off.waitForExistence(timeout: 5))
        off.tap()
        app.buttons["ホーム"].firstMatch.tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5))

        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        XCTAssertTrue(element("monthCalendar").waitForExistence(timeout: 12))
        XCTAssertFalse(banner.exists)
    }

    func testOneLineCatBanner() {
        launch(theme: "onelineCat")
        assertBannerPlacement()
        capture("home-nudge-oneline-cat")
    }

    private var banner: XCUIElement { element("homeWhitespaceNudgeBanner") }

    private func launch(theme: String) {
        app.launchArguments = ["-ui-testing", "-reset-demo", "-seed-home-nudge", "-ui-theme", theme,
                               "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
    }

    private func assertBannerPlacement() {
        XCTAssertTrue(banner.waitForExistence(timeout: 12))
        let heading = element("homeMonthHeading")
        let calendar = element("monthCalendar")
        XCTAssertTrue(heading.exists)
        XCTAssertTrue(calendar.exists)
        XCTAssertGreaterThanOrEqual(banner.frame.minY, heading.frame.maxY)
        XCTAssertLessThanOrEqual(banner.frame.maxY, calendar.frame.minY)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
