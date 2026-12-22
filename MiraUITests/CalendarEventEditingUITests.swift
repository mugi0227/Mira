import XCTest

final class CalendarEventEditingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testImportedEventOpensEditorOnFirstTapAndSaves() {
        let title = "Mira edit test \(UUID().uuidString.prefix(8))"
        createDeviceEvent(title: title)
        let app = launchHome()

        app.openSettings()
        enable(app.switches["日常の日時を使う"])
        app.buttons["iPhoneカレンダーと接続"].tap()
        let connection = app.switches["iPhoneの予定を確認する"]
        XCTAssertTrue(connection.waitForExistence(timeout: 5))
        enable(connection)

        let calendar = app.switches.matching(NSPredicate(format: "label IN %@", ["カレンダー", "Calendar"])).firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))
        enable(calendar)

        app.openCalendar()
        openEvent(title, on: localDate(), in: app)
        let edit = app.navigationBars["詳細"].buttons["eventDetailEdit"]
        XCTAssertTrue(edit.isHittable)
        edit.tap()

        let titleField = app.textFields.matching(NSPredicate(format: "value == %@", title)).firstMatch
        // The system editor loads out of process; on a busy CI simulator one lookup alone can take several seconds.
        let hasEditor = titleField.waitForExistence(timeout: 30)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = hasEditor ? "calendar-event-editor" : "calendar-event-editor-missing"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertTrue(hasEditor, "The native editor should present the selected event on the first tap\n\(app.debugDescription)")

        titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        titleField.typeText(" updated")
        let done = app.buttons.matching(NSPredicate(format: "label IN %@", ["完了", "Done"])).firstMatch
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(app.staticTexts[title + " updated"].waitForExistence(timeout: 8))
    }

    func testMiraEventKeepsInAppDateEditing() {
        let app = launchHome()
        openEvent("美容院", on: "2026-09-07", in: app)
        let move = app.buttons["quickMove1"]
        let detail = app.scrollViews.firstMatch
        for _ in 0..<4 where !move.isHittable { detail.swipeUp() }
        XCTAssertTrue(move.isHittable)
        XCTAssertFalse(app.buttons["カレンダーで編集"].exists)
    }

    func testLocalEventEditsTitleAndTimeFromDetailToolbar() {
        let app = launchHome()
        let title = "みんなでご飯"
        let day = "2026-09-05"
        openEvent(title, on: day, in: app)
        let edit = app.navigationBars["詳細"].buttons["eventDetailEdit"]
        XCTAssertTrue(edit.isHittable)
        attachScreenshot("local-event-detail", in: app)
        edit.tap()

        let editor = app.navigationBars["予定を編集"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        attachScreenshot("local-event-editor", in: app)

        let start = app.descendants(matching: .any)["localEventStartTime"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5), app.debugDescription)
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let hour = app.pickerWheels.element(boundBy: 0)
        XCTAssertTrue(hour.waitForExistence(timeout: 5))
        hour.adjust(toPickerWheelValue: "19")
        editor.tap()

        let titleField = app.textFields["localEventTitle"]
        XCTAssertEqual(titleField.value as? String, title)
        titleField.tap()
        titleField.typeText(" Mira\n")

        editor.buttons["localEventSave"].tap()
        let review = app.alerts["予定の変更による影響を確認"]
        if review.exists { review.buttons["影響を承認して保存"].tap() }
        XCTAssertTrue(app.staticTexts[title + " Mira"].waitForExistence(timeout: 5))
        let updatedTime = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "19:00–22:00")).firstMatch
        XCTAssertTrue(updatedTime.exists)
        attachScreenshot("local-event-saved", in: app)

        app.navigationBars["詳細"].buttons["閉じる"].tap()
        openEvent(title + " Mira", on: day, in: app)
        XCTAssertTrue(updatedTime.exists)
    }

    private func attachScreenshot(_ name: String, in app: XCUIApplication) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func launchHome() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-demo", "-ui-theme", "softMinimal",
                               "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        let recommended = app.buttons["おすすめを確認"]
        if recommended.waitForExistence(timeout: 5) {
            recommended.tap()
            let start = app.buttons["余白を置いて始める"]
            XCTAssertTrue(start.waitForExistence(timeout: 5))
            start.tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["monthCalendar"].firstMatch.waitForExistence(timeout: 12))
        return app
    }

    private func createDeviceEvent(title: String) {
        let calendar = XCUIApplication(bundleIdentifier: "com.apple.mobilecal")
        calendar.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        calendar.launch()
        let notifications = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Don’t Allow"]
        if notifications.waitForExistence(timeout: 3) { notifications.tap() }
        let addEvent = calendar.buttons.matching(NSPredicate(format: "label IN %@", ["Add", "New Event"])).firstMatch
        XCTAssertTrue(addEvent.waitForExistence(timeout: 5))
        addEvent.tap()
        let titleField = calendar.textFields["Title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText(title)
        enable(calendar.switches["All-day"])
        calendar.navigationBars["EKEventEditView"].buttons["Add"].tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 5))
    }

    private func enable(_ toggle: XCUIElement) {
        if (toggle.value as? String) != "1" {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        XCTAssertEqual(toggle.value as? String, "1")
    }

    private func localDate() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: .now)
    }

    private func openEvent(_ title: String, on day: String, in app: XCUIApplication) {
        let date = app.buttons["calendar-date-\(day)"]
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        let event = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "inlineDayEvent-", title
        )).firstMatch
        if !event.exists { date.tap() }
        XCTAssertTrue(event.waitForExistence(timeout: 5))
        let home = app.scrollViews["homeScroll"]
        for _ in 0..<4 where !event.isHittable { home.swipeUp() }
        // The day's agenda scrolls on its own, so a busy day can keep the event below its visible rows.
        let agenda = app.scrollViews["selectedDayEventScroll"]
        for _ in 0..<4 where !event.isHittable && agenda.exists { agenda.swipeUp() }
        XCTAssertTrue(event.isHittable)
        event.tap()
        XCTAssertTrue(app.navigationBars["詳細"].waitForExistence(timeout: 5))
    }
}
