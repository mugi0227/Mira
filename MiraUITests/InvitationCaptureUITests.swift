import XCTest

final class InvitationCaptureUITests: XCTestCase {
    func testPastedInvitationOpensPendingCardWithImpactAndDeclineDraft() {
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
        app.buttons["検討中"].firstMatch.tap()

        XCTAssertTrue(app.descendants(matching: .any)["invitationCaptureHeader"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["appToast"].waitForNonExistence(timeout: 8))
        capture("invitation-capture-empty", app: app)

        let input = app.textViews["miraQuickInput"].exists ? app.textViews["miraQuickInput"] : app.textFields["miraQuickInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("9/12(土) 19時から渋谷で焼肉やるよ。来れる？")
        app.staticTexts["届いた誘いを貼って、検討中に置く"].tap()
        capture("invitation-capture-filled", app: app)

        let send = app.buttons["miraSendButton"]
        XCTAssertTrue(send.isEnabled)
        send.tap()

        XCTAssertTrue(app.navigationBars["検討中の誘い"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["invitationSourceMessage"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["まだ候補日はありません。日程を調整する段階へ移してから探せます。"].exists)
        let join = app.buttons["参加する"]
        XCTAssertTrue(join.waitForExistence(timeout: 5))
        let analyzed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: join)
        XCTAssertEqual(XCTWaiter.wait(for: [analyzed], timeout: 10), .completed)
        capture("invitation-detail", app: app)

        let decline = app.buttons["断り文を作る"]
        for _ in 0..<4 where !decline.isHittable { app.swipeUp() }
        decline.tap()
        XCTAssertTrue(app.descendants(matching: .any)["declineDraftEditor"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["これをコピー"].waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertTrue(app.descendants(matching: .any)["declineDraftEditor"].exists, "Decline draft must stay open")
        capture("invitation-decline-draft", app: app)
        app.navigationBars["渋谷で焼肉"].buttons["閉じる"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["declineDraftEditor"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["検討中の誘い"].exists, "Detail stays open under the draft")
        app.navigationBars["検討中の誘い"].buttons["閉じる"].tap()
        XCTAssertTrue(app.navigationBars["検討中の誘い"].waitForNonExistence(timeout: 5))

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "渋谷で焼肉")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["appToast"].waitForNonExistence(timeout: 8))
        capture("invitation-pending-list", app: app)
    }

    private func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
