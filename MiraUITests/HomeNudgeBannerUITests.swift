import XCTest

final class HomeNudgeBannerUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    func testSoftMinimalBannerAndSettingPersistence() throws {
        launch(theme: "softMinimal")
        assertBannerPlacement()
        let initialCalendarTop = element("monthCalendar").frame.minY
        let heading = element("homeMonthHeading")
        XCTAssertLessThanOrEqual(banner.frame.maxY, heading.frame.minY)
        XCTAssertEqual(banner.frame.midX, app.frame.midX, accuracy: 12)
        capture("home-ring-soft-minimal")

        banner.tap()
        XCTAssertTrue(app.navigationBars["余白の達成状況"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["空き枠の候補"].exists)
        let suggestion = app.buttons["homeGoalSlotSuggestion"].firstMatch
        XCTAssertTrue(suggestion.isHittable)
        let day = try XCTUnwrap(suggestion.label.range(of: #"\d+月\d+日"#, options: .regularExpression))
        let dateLabel = String(suggestion.label[day])
        capture("home-ring-detail-sheet")
        suggestion.tap()
        let timeline = app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS %@", dateLabel)).firstMatch
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        timeline.buttons.firstMatch.tap()
        XCTAssertTrue(banner.waitForExistence(timeout: 5))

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
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        XCTAssertFalse(hasWarning)
        XCTAssertEqual(element("monthCalendar").frame.minY, initialCalendarTop, accuracy: 1)

        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        XCTAssertTrue(element("monthCalendar").waitForExistence(timeout: 12))
        XCTAssertTrue(banner.exists)
        XCTAssertFalse(hasWarning)
    }

    func testOneLineCatBanner() {
        launch(theme: "onelineCat")
        assertBannerPlacement()
        XCTAssertEqual(banner.frame.midY, app.buttons["friendViewToggle"].frame.midY, accuracy: 2)
        capture("home-ring-oneline-cat")
        banner.tap()
        XCTAssertTrue(app.navigationBars["余白の達成状況"].waitForExistence(timeout: 5))
    }

    private var banner: XCUIElement { app.buttons["homeWhitespaceNudgeBanner"] }

    private var hasWarning: Bool { (banner.value as? String)?.contains("残り枠に注意") == true }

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
        XCTAssertLessThanOrEqual(banner.frame.maxY, calendar.frame.minY)
        XCTAssertTrue(hasWarning)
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
