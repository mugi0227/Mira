import XCTest

final class CalendarTentativeUITests: XCTestCase {
    func testMixedEntriesStayInsideDayCellWithLandscapeAgendaOpen() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing", "-reset-demo", "-seed-calendar-tentatives", "-ui-theme", "softMinimal",
            "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"
        ]
        app.launch()
        if app.buttons["おすすめを確認"].waitForExistence(timeout: 5) {
            app.buttons["おすすめを確認"].tap()
            app.buttons["余白を置いて始める"].tap()
        }

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        let nextWeek = app.buttons["calendar-date-2026-09-09"]
        let secondDay = app.descendants(matching: .any)["calendar-day-2026-09-02"].firstMatch
        let event = secondDay.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "仕事、")).firstMatch
        let hold = secondDay.buttons["お茶会、仮押さえ候補"]
        XCTAssertTrue(event.exists)
        XCTAssertTrue(hold.exists)
        let date = app.buttons["calendar-date-2026-09-01"]
        let firstRowY = date.frame.minY
        let nextRowY = nextWeek.frame.minY
        date.tap()
        XCTAssertTrue(app.descendants(matching: .any)["inlineDayPanel"].firstMatch.waitForExistence(timeout: 5))
        capture("landscape-mixed-entries")
        XCTAssertLessThanOrEqual(event.frame.maxY, hold.frame.minY)
        XCTAssertLessThanOrEqual(hold.frame.maxY, nextWeek.frame.minY)
        XCTAssertEqual(nextWeek.frame.minY - date.frame.minY, nextRowY - firstRowY, accuracy: 1)
    }

    func testTentativeChipsAndOverduePromptAcrossCalendarSurfaces() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing", "-reset-demo", "-seed-calendar-tentatives", "-ui-theme", "softMinimal",
            "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"
        ]
        app.launch()
        if app.buttons["おすすめを確認"].waitForExistence(timeout: 5) {
            app.buttons["おすすめを確認"].tap()
            let start = app.buttons["余白を置いて始める"]
            XCTAssertTrue(start.waitForExistence(timeout: 5))
            start.tap()
        }

        let date = app.buttons["calendar-date-2026-09-01"]
        let holdLabel = "お茶会、仮押さえ候補"
        let invitationLabel = "夕ごはん、検討中の誘い"
        let overdueLabel = invitationLabel + "、返事の期限を過ぎました"
        let firstDay = app.descendants(matching: .any)["calendar-day-2026-09-01"].firstMatch
        let monthHold = firstDay.buttons[holdLabel]
        XCTAssertTrue(monthHold.wait(for: \.isHittable, toEqual: true, timeout: 12))
        XCTAssertTrue(firstDay.buttons[invitationLabel].isHittable)
        capture("tentative-month")

        monthHold.tap()
        XCTAssertTrue(app.navigationBars["日程調整"].waitForExistence(timeout: 5))
        app.buttons["閉じる"].tap()

        date.tap()
        let panel = app.descendants(matching: .any)["inlineDayPanel"].firstMatch
        let panelHold = panel.buttons[holdLabel]
        let panelInvitation = panel.buttons[overdueLabel]
        let agenda = panel.scrollViews["selectedDayEventScroll"]
        XCTAssertTrue(panelHold.waitForExistence(timeout: 5))
        scrollAgenda(agenda, to: panelHold)
        XCTAssertTrue(panelHold.isHittable)
        XCTAssertTrue(agenda.frame.contains(panelHold.frame))
        capture("tentative-panel-hold")
        scrollAgenda(agenda, to: panelInvitation)
        XCTAssertTrue(panelInvitation.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThan(panelInvitation.frame.height, panelHold.frame.height)
        XCTAssertGreaterThan(panelInvitation.frame.minY, panelHold.frame.maxY)
        let timeBar = panel.buttons["inlineDayTimeBar"]
        let eventRows = panel.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "inlineDayEvent-"))
        XCTAssertTrue(timeBar.label.hasSuffix("予定\(eventRows.count)件"))
        capture("tentative-inline-panel")

        scrollAgenda(agenda, to: panelHold)
        panelHold.tap()
        XCTAssertTrue(app.navigationBars["日程調整"].waitForExistence(timeout: 5))
        app.navigationBars["日程調整"].buttons["閉じる"].tap()

        scrollAgenda(agenda, to: panelInvitation)
        panelInvitation.tap()
        XCTAssertTrue(app.navigationBars["検討中の誘い"].waitForExistence(timeout: 5))
        app.navigationBars["検討中の誘い"].buttons["閉じる"].tap()

        timeBar.tap()
        let timeline = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", "9月1日")).firstMatch
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        let timelineInvitation = app.buttons[overdueLabel]
        XCTAssertTrue(timelineInvitation.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons[holdLabel].isHittable)
        capture("tentative-timeline")

        timelineInvitation.tap()
        XCTAssertTrue(app.navigationBars["検討中の誘い"].waitForExistence(timeout: 5))
    }

    func testAcceptingFromSecondInvitationChipConfirmsThatDate() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing", "-reset-demo", "-seed-calendar-tentatives", "-ui-theme", "softMinimal",
            "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"
        ]
        app.launch()
        if app.buttons["おすすめを確認"].waitForExistence(timeout: 5) {
            app.buttons["おすすめを確認"].tap()
            let start = app.buttons["余白を置いて始める"]
            XCTAssertTrue(start.waitForExistence(timeout: 5))
            start.tap()
        }

        let firstDay = app.descendants(matching: .any)["calendar-day-2026-09-01"].firstMatch
        let secondDay = app.descendants(matching: .any)["calendar-day-2026-09-03"].firstMatch
        let chip = secondDay.buttons["夕ごはん、検討中の誘い"]
        XCTAssertTrue(chip.wait(for: \.isHittable, toEqual: true, timeout: 12))
        chip.tap()
        let sheet = app.navigationBars["検討中の誘い"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let accept = app.buttons["参加する"]
        for _ in 0..<3 where !accept.isHittable { app.swipeUp() }
        XCTAssertTrue(accept.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        accept.tap()
        let acceptWithReview = app.buttons.matching(NSPredicate(format: "label IN %@", ["このまま参加する", "今回は例外として参加"])).firstMatch
        if acceptWithReview.waitForExistence(timeout: 3) { acceptWithReview.tap() }
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        let eventLabel = NSPredicate(format: "label BEGINSWITH %@ AND NOT label CONTAINS %@", "夕ごはん、", "検討中の誘い")
        XCTAssertTrue(secondDay.buttons.matching(eventLabel).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(firstDay.buttons.matching(eventLabel).firstMatch.exists)
        XCTAssertFalse(firstDay.buttons["夕ごはん、検討中の誘い"].exists)
        XCTAssertFalse(chip.exists)
    }

    private func scrollAgenda(_ agenda: XCUIElement, to row: XCUIElement) {
        for _ in 0..<12 {
            guard agenda.isHittable else { return }
            let viewport = agenda.frame
            let target = row.frame
            if row.isHittable && (viewport.contains(target) || target.height > viewport.height) { return }
            let forward = target.midY > viewport.midY
            let start = agenda.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: forward ? 0.8 : 0.2))
            let distance = min(0.6, max(0.15, abs(target.midY - viewport.midY) / max(1, viewport.height)))
            let end = agenda.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: forward ? 0.8 - distance : 0.2 + distance))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
