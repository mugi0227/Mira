import XCTest

final class AdjustmentsNextActionUITests: XCTestCase {
    func testCardsLeadWithTheNextAction() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-demo", "-ui-theme", "softMinimal",
                               "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        if app.buttons["おすすめを確認"].waitForExistence(timeout: 5) {
            app.buttons["おすすめを確認"].tap()
            XCTAssertTrue(app.buttons["余白を置いて始める"].waitForExistence(timeout: 5))
            app.buttons["余白を置いて始める"].tap()
        }
        let tab = app.tabBars.buttons["調整"]
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        XCTAssertTrue(app.staticTexts["会う日を、すっと決める"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["候補を送る → 返事待ち → 日程を確定"].exists)

        let cafe = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "カフェに行く")).firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 5))
        XCTAssertTrue(cafe.label.contains("候補を送る"))
        XCTAssertTrue(app.staticTexts["appToast"].waitForNonExistence(timeout: 8))
        capture("adjustments-draft", app: app)

        cafe.tap()
        let confirm = app.buttons["確定"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(confirm.frame.height, 44)
        XCTAssertTrue((confirm.value as? String)?.contains("10月8日") == true)
        capture("adjustment-candidates", app: app)
        let sent = app.buttons["相手へ送った・返事待ちにする"]
        for _ in 0..<4 where !sent.isHittable { app.swipeUp() }
        XCTAssertTrue(sent.isHittable)
        sent.tap()
        app.buttons["閉じる"].firstMatch.tap()

        let waiting = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            cafe.label.contains("返事待ち") && cafe.label.contains("返事が来たら日程を確定")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [waiting], timeout: 5), .completed, cafe.label)
        XCTAssertFalse(cafe.label.contains("候補を送る"))
        XCTAssertTrue(app.staticTexts["appToast"].waitForNonExistence(timeout: 8))
        capture("adjustments-waiting", app: app)
    }

    private func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
