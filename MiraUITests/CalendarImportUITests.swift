import XCTest

final class CalendarImportUITests: XCTestCase {
    func testImportReviewShowsClassificationsAllowsOverrideAndCommits() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing", "-reset-demo", "-ui-theme", "softMinimal",
            "-ui-import-review", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"
        ]
        app.launch()
        if app.buttons["おすすめを確認"].waitForExistence(timeout: 5) {
            app.buttons["おすすめを確認"].tap()
            XCTAssertTrue(app.buttons["余白を置いて始める"].waitForExistence(timeout: 5))
            app.buttons["余白を置いて始める"].tap()
        }

        let settingsTab = app.buttons["設定"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 12))
        settingsTab.tap()

        let importRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "古いカレンダーから移行")).firstMatch
        for _ in 0..<6 where !importRow.isHittable { app.swipeUp() }
        XCTAssertTrue(importRow.waitForExistence(timeout: 5))
        importRow.tap()

        let commitButton = app.buttons["importCommit"]
        XCTAssertTrue(commitButton.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["予定 1・メモ 2・余白 1・誕生日 1"].waitForExistence(timeout: 5))
        capture("import-review", app: app)

        let dentistKind = app.buttons["importKind-歯医者"]
        XCTAssertTrue(dentistKind.waitForExistence(timeout: 5))
        dentistKind.tap()

        let memoOption = app.buttons["メモ（時間を取らない）"]
        XCTAssertTrue(memoOption.waitForExistence(timeout: 5))
        memoOption.tap()

        XCTAssertTrue(app.staticTexts["メモ 3・余白 1・誕生日 1"].waitForExistence(timeout: 5))
        capture("import-review-edited", app: app)

        commitButton.tap()
        let finishedTitle = app.staticTexts["5件を引っ越しました"]
        _ = finishedTitle.waitForExistence(timeout: 5)
        capture("import-finished", app: app)
        XCTAssertTrue(finishedTitle.exists)
    }

    private func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
