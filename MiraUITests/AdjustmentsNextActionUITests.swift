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
        let tab = app.tabBars.buttons["調整"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        XCTAssertTrue(app.staticTexts["会う日を、すっと決める"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["日が重なっても大丈夫。先に決まった方を残します"].exists)

        let cafe = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "adjustmentRow", "カフェに行く")).firstMatch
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

    func testDecidingOnePlanPreparesReplacementForTheOther() {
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
        let tab = app.tabBars.buttons["調整"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()

        // The demo offers 10/15 afternoon to two different friends.
        XCTAssertTrue(app.staticTexts["取り合い中"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "contestedPlan").count, 2)
        capture("adjustments-contested", app: app)
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "contestedPlan", "カフェに行く")).firstMatch.tap()

        let confirm = app.buttons.matching(NSPredicate(format: "label == %@ AND value CONTAINS %@", "確定", "10月15日")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        for _ in 0..<4 where !confirm.isHittable { app.swipeUp() }
        confirm.tap()
        let approve = app.buttons.matching(NSPredicate(format: "label IN %@", ["影響を承認して、この日で確定", "この日で確定"])).firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 8))
        approve.tap()

        let museum = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "adjustmentRow", "美術館")).firstMatch
        let displaced = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            museum.exists && museum.label.contains("代わりの日を選ぶ")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [displaced], timeout: 8), .completed)
        XCTAssertFalse(app.staticTexts["取り合い中"].exists)
        capture("adjustments-displaced", app: app)

        museum.tap()
        let replace = app.buttons["この日に差し替えて文章を作る"]
        XCTAssertTrue(replace.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(app.buttons.matching(identifier: "replacementOption").count, 0)
        capture("adjustment-replacement", app: app)
        replace.tap()
        XCTAssertTrue(replace.waitForNonExistence(timeout: 5))
        capture("adjustment-replacement-applied", app: app)
    }

    private func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
