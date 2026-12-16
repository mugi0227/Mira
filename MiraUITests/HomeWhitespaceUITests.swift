import XCTest

final class HomeWhitespaceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testHomeConceptsKeepAgendaFixedDuringDateSelection() throws {
        for concept in ["standard", "journal", "lake"] {
            app.launchArguments = ["-ui-testing", "-reset-demo", "-seed-home-nudge",
                                   "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
            if concept != "standard" { app.launchArguments += ["-homeConcept", concept] }
            app.launch()
            let panel = element("inlineDayPanel")
            XCTAssertTrue(panel.waitForExistence(timeout: 12))
            let grid = element("monthCalendar")
            let initialGrid = grid.frame
            let initialPanel = panel.frame
            XCTAssertGreaterThan(initialGrid.height, app.frame.height * 0.45)
            XCTAssertEqual(initialPanel.width, app.frame.width, accuracy: 1)
            XCTAssertLessThanOrEqual(initialPanel.maxY, app.tabBars.firstMatch.frame.minY + 1)
            XCTAssertTrue(app.buttons["calendar-date-2026-09-01"].isSelected)
            let timelineButton = app.buttons["inlineDayTimeBar"]
            let value = try XCTUnwrap(timelineButton.value as? String)
            XCTAssertEqual(value.contains("最長の空き"), concept == "lake")
            if concept == "lake" { XCTAssertTrue(value.contains("18:00–23:00")) }
            capture("\(concept)-today")

            let date = app.buttons["calendar-date-2026-09-19"]
            date.tap()
            XCTAssertTrue(date.isSelected)
            XCTAssertTrue(panel.staticTexts["9月19日(土)"].waitForExistence(timeout: 4))
            XCTAssertTrue(panel.buttons.matching(NSPredicate(format: "label CONTAINS %@", "ライブ")).firstMatch.isHittable)
            XCTAssertEqual(grid.frame, initialGrid)
            XCTAssertEqual(panel.frame, initialPanel)
            assertRingClearsCellEdges("2026-09-19")
            capture("\(concept)-live")

            date.tap()
            XCTAssertTrue(panel.exists)
            XCTAssertEqual(panel.frame, initialPanel)
            XCTAssertEqual(grid.frame, initialGrid)
            timelineButton.tap()
            let timeline = app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS %@", "9月19日"))
            XCTAssertTrue(timeline.firstMatch.waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    func testHomeMenuComparesBothConceptsWithoutChangingDefault() throws {
        launchHome(theme: "softMinimal")
        let panel = element("inlineDayPanel")
        XCTAssertTrue(panel.exists)
        let previous = app.buttons["calendar-date-2026-09-02"]
        previous.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 4))
        app.buttons["追加メニュー"].tap()
        app.buttons["A　月の手帳"].tap()
        app.buttons["calendar-date-2026-09-19"].tap()
        XCTAssertTrue(panel.staticTexts["9月19日(土)"].waitForExistence(timeout: 4))
        app.buttons["ホームメニュー"].tap()
        app.buttons["B　余白の湖"].tap()
        let slot = try XCTUnwrap(app.buttons["inlineDayTimeBar"].value as? String)
        XCTAssertTrue(slot.contains("最長の空き"))
        XCTAssertTrue(panel.staticTexts["9月19日(土)"].exists)
        app.buttons["ホームメニュー"].tap()
        app.buttons["現在のホーム"].tap()
        XCTAssertTrue(app.buttons["追加メニュー"].waitForExistence(timeout: 4))
        XCTAssertTrue(panel.staticTexts["9月19日(土)"].exists)
        XCTAssertTrue(app.buttons["calendar-date-2026-09-19"].isSelected)
        XCTAssertFalse(previous.isSelected)

        app.buttons["追加メニュー"].tap()
        app.buttons["B　余白の湖"].tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 4))
        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        XCTAssertTrue(app.buttons["追加メニュー"].waitForExistence(timeout: 12))
        XCTAssertTrue(panel.exists)
        XCTAssertFalse((app.buttons["inlineDayTimeBar"].value as? String ?? "").contains("最長の空き"))

        app.buttons["friendViewToggle"].tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 4))
        app.buttons["追加メニュー"].tap()
        XCTAssertTrue(app.buttons["日程を探す"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["A　月の手帳"].exists)
        XCTAssertFalse(app.buttons["B　余白の湖"].exists)
    }

    func testSoftMinimalRingSurroundsDateWithoutSeparateMeterRow() {
        launchHome(theme: "softMinimal")
        let ring = element("whitespace-2026-09-01")
        let date = app.buttons["calendar-date-2026-09-01"]
        XCTAssertTrue(ring.waitForExistence(timeout: 5))
        XCTAssertTrue(ring.label.contains("余白"))
        XCTAssertTrue(ring.label.contains("7時間"))
        XCTAssertTrue(ring.label.contains("パーセント"))
        XCTAssertEqual(ring.frame.midX, date.frame.midX, accuracy: 1)
        XCTAssertEqual(ring.frame.midY, date.frame.midY, accuracy: 1)
        XCTAssertGreaterThan(ring.frame.height, 26)
        capture("soft-minimal-date-ring")
    }

    func testSoftMinimalTimedAndAllDayMonthChipsRemainAccessible() {
        launchHome(theme: "softMinimal")
        let month = element("monthCalendar")
        let timed = month.buttons["仕事、9:00–18:00"]
        let allDay = month.buttons["美容院、終日"]
        XCTAssertTrue(timed.waitForExistence(timeout: 5))
        XCTAssertTrue(allDay.isHittable)
        XCTAssertTrue(timed.isHittable)
        capture("soft-minimal-month-event-start-times")

        timed.tap()
        XCTAssertTrue(app.navigationBars["詳細"].waitForExistence(timeout: 5))
    }

    func testWhitespaceMeterDirectionChangesRingAndPersists() {
        launchHome(theme: "softMinimal")
        let ring = element("whitespace-2026-09-01")
        XCTAssertEqual(ring.label, "余白 7時間、44パーセント")
        XCTAssertEqual(element("whitespace-2026-09-06").label, "余白 16時間、100パーセント")
        capture("whitespace-meter-remaining")

        let tabs = app.tabBars.firstMatch
        tabs.buttons["設定"].tap()
        let picker = app.buttons["whitespaceMeterDirection"]
        for _ in 0..<5 where !picker.isHittable { app.swipeUp() }
        XCTAssertTrue(picker.isHittable)
        let menuControl = picker.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        let occupiedOption = app.buttons["たまる（埋まった時間）"]
        menuControl.tap()
        if !occupiedOption.waitForExistence(timeout: 3) { menuControl.tap() }
        XCTAssertTrue(occupiedOption.waitForExistence(timeout: 5))
        occupiedOption.tap()
        capture("whitespace-meter-settings")

        tabs.buttons["ホーム"].tap()
        XCTAssertEqual(ring.label, "埋まった時間 9時間、56パーセント")
        XCTAssertEqual(element("whitespace-2026-09-06").label, "埋まった時間 0時間、0パーセント")
        capture("whitespace-meter-occupied")

        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        XCTAssertTrue(ring.waitForExistence(timeout: 12))
        XCTAssertEqual(ring.label, "埋まった時間 9時間、56パーセント")
    }

    func testSleepScheduleUpdatesTheRingAndPersists() {
        launchHome(theme: "softMinimal")
        let ring = element("whitespace-2026-09-01")
        XCTAssertEqual(ring.label, "余白 7時間、44パーセント")
        let tabs = app.tabBars.firstMatch
        tabs.buttons["設定"].tap()
        let rules = app.buttons["baseRulesSettings"]
        for _ in 0..<3 where !rules.isHittable { app.swipeUp() }
        rules.tap()
        let editor = app.navigationBars["基本時間"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        app.datePickers["sleepBedtime"].tap()
        let hour = app.pickerWheels.firstMatch
        XCTAssertTrue(hour.waitForExistence(timeout: 5))
        hour.adjust(toPickerWheelValue: "19")
        editor.tap()
        capture("soft-minimal-sleep-rule")
        editor.buttons["保存"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        tabs.buttons["ホーム"].tap()
        XCTAssertEqual(ring.label, "余白 3時間、25パーセント")

        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        XCTAssertTrue(ring.waitForExistence(timeout: 12))
        XCTAssertEqual(ring.label, "余白 3時間、25パーセント")
    }

    func testFutureCopiedMonthIsTentativeUntilConfirmed() {
        launchHome(theme: "softMinimal")
        let next = app.buttons["次の月"]
        let heading = element("homeMonthHeading")
        for _ in 0..<2 { next.tap() }
        XCTAssertFalse(heading.label.contains("仮の余白"))
        next.tap()
        XCTAssertTrue(heading.label.hasPrefix("2026年12月"))
        XCTAssertTrue(heading.label.contains("仮の余白"))

        let tabs = app.tabBars.firstMatch
        tabs.buttons["マイ余白"].tap()
        let tentative = app.staticTexts["仮の余白"]
        let confirm = app.buttons["この月の目標を確定"]
        XCTAssertTrue(tentative.waitForExistence(timeout: 5))
        let toast = app.staticTexts["appToast"]
        XCTAssertTrue(toast.waitForNonExistence(timeout: 6))
        capture("soft-minimal-tentative-goals")
        confirm.tap()
        XCTAssertTrue(tentative.waitForNonExistence(timeout: 5))
        tabs.buttons["ホーム"].tap()
        XCTAssertFalse(heading.label.contains("仮の余白"))

        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        XCTAssertTrue(heading.waitForExistence(timeout: 12))
        for _ in 0..<3 { next.tap() }
        XCTAssertTrue(heading.label.hasPrefix("2026年12月"))
        XCTAssertFalse(heading.label.contains("仮の余白"))
    }

    func testDailyMetersNavigateWithMonthAndKeepDayNavigation() {
        launchHome(theme: "silhouetteCat")
        let first = element("whitespace-2026-09-01")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.contains("7時間"))
        XCTAssertTrue(element("whitespace-2026-09-06").label.contains("16時間"))
        app.buttons["次の月"].tap()
        XCTAssertTrue(element("whitespace-2026-10-01").waitForExistence(timeout: 5))
        app.buttons["前の月"].tap()
        let day = element("calendar-day-2026-09-06")
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        app.buttons["calendar-date-2026-09-06"].tap()
        Thread.sleep(forTimeInterval: 1)
        app.buttons["inlineDayTimeBar"].tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS %@", "9月6日")).firstMatch.waitForExistence(timeout: 5))
        capture("whitespace-day-navigation")
    }

    func testTodayAndOpenedDayHaveIndependentHighlights() {
        launchHome(theme: "softMinimal")
        let today = app.buttons["calendar-date-2026-09-01"]
        let otherDay = app.buttons["calendar-date-2026-09-02"]
        let panel = element("inlineDayPanel")

        XCTAssertTrue(today.label.contains("今日"))
        XCTAssertTrue(today.isSelected)
        XCTAssertTrue(today.label.contains("仕事の日"))
        XCTAssertTrue(otherDay.label.contains("仕事の日"))
        assertRingClearsCellEdges("2026-09-01")
        capture("soft-minimal-today-normal-grid")

        otherDay.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertTrue(otherDay.isSelected)
        XCTAssertFalse(otherDay.label.contains("今日"))
        XCTAssertFalse(today.isSelected)
        XCTAssertTrue(today.label.contains("今日"))
        assertRingClearsCellEdges("2026-09-01")
        assertRingClearsCellEdges("2026-09-02")
        capture("soft-minimal-today-and-opened-day")

        today.tap()
        XCTAssertTrue(today.isSelected)
        XCTAssertTrue(today.label.contains("今日"))
        XCTAssertFalse(otherDay.isSelected)
        assertRingClearsCellEdges("2026-09-01")
        capture("soft-minimal-today-selected")

        today.tap()
        XCTAssertTrue(panel.exists)
        XCTAssertTrue(today.isSelected)
        XCTAssertTrue(today.label.contains("今日"))

        app.buttons["前の月"].tap()
        XCTAssertTrue(element("homeMonthHeading").label.hasPrefix("2026年8月"))
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        XCTAssertTrue(today.label.contains("今日"))

        let scroll = app.scrollViews["homeScroll"]
        for _ in 0..<3 where !today.isHittable || today.frame.maxY > app.tabBars.firstMatch.frame.minY {
            scroll.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(today.isHittable)
        capture("soft-minimal-today-in-neighbor-month")
    }

    func testAllDayEventStaysAboveTheScrollingTimeline() {
        launchHome(theme: "softMinimal")
        app.buttons["calendar-date-2026-09-07"].tap()
        let work = element("workDayToggle")
        XCTAssertTrue(work.waitForExistence(timeout: 5))
        let inlineEvent = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "inlineDayEvent-")).firstMatch
        XCTAssertTrue(inlineEvent.exists)
        XCTAssertLessThanOrEqual(work.frame.maxY, inlineEvent.frame.minY)
        XCTAssertTrue(inlineEvent.isHittable)
        Thread.sleep(forTimeInterval: 1)
        app.buttons["inlineDayTimeBar"].tap()
        let allDayEvent = app.buttons["美容院、終日"]
        XCTAssertTrue(allDayEvent.waitForExistence(timeout: 5))
        XCTAssertTrue(allDayEvent.isHittable)

        let timeline = app.scrollViews.firstMatch
        let lastHour = app.staticTexts["23:00"]
        let initialEventY = allDayEvent.frame.minY
        let initialLastHourY = lastHour.frame.minY
        XCTAssertGreaterThan(initialLastHourY, timeline.frame.maxY)
        capture("all-day-timeline-initial")

        for _ in 0..<4 { timeline.swipeUp(velocity: .fast) }
        XCTAssertTrue(lastHour.isHittable)
        XCTAssertLessThan(lastHour.frame.minY, initialLastHourY)
        XCTAssertTrue(allDayEvent.isHittable)
        XCTAssertEqual(allDayEvent.frame.minY, initialEventY, accuracy: 1)
        XCTAssertLessThan(allDayEvent.frame.maxY, lastHour.frame.minY)
        capture("all-day-timeline-scrolled")

        allDayEvent.tap()
        XCTAssertTrue(app.navigationBars["詳細"].waitForExistence(timeout: 5))
    }

    func testNonOccupyingEventUpdatesRingAndPersistsAcrossLaunch() {
        launchHome(theme: "onelineCat")
        let ring = element("whitespace-2026-09-05")
        XCTAssertTrue(ring.waitForExistence(timeout: 5))
        XCTAssertTrue(ring.label.contains("12時間"))
        let dinner = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "みんなでご飯、")).firstMatch
        XCTAssertTrue(dinner.waitForExistence(timeout: 5))
        dinner.tap()
        let toggle = app.buttons["eventOccupiesTime"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        app.buttons["閉じる"].tap()
        XCTAssertTrue(ring.label.contains("16時間"))
        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset-demo" }
        app.launch()
        XCTAssertTrue(element("whitespace-2026-09-05").waitForExistence(timeout: 10))
        XCTAssertTrue(element("whitespace-2026-09-05").label.contains("16時間"))
        capture("whitespace-memo-persisted")
    }

    func testSummaryExplainsMeaningAndFriendViewHidesPersonalMeters() {
        launchHome(theme: "pixelCat")
        let summary = app.buttons["monthWhitespaceSummary"]
        for _ in 0..<3 where !summary.isHittable { app.swipeUp() }
        XCTAssertTrue(summary.isHittable)
        summary.tap()
        XCTAssertTrue(app.navigationBars["余白メーターについて"].waitForExistence(timeout: 5))
        capture("whitespace-explanation")
        app.buttons["閉じる"].tap()
        app.swipeDown()
        app.swipeDown()
        app.buttons["friendViewToggle"].tap()
        XCTAssertFalse(element("whitespace-2026-09-01").exists)
        XCTAssertFalse(app.buttons["monthWhitespaceSummary"].exists)
        XCTAssertFalse(element("workDayMark-2026-09-01").exists)
        XCTAssertFalse(app.buttons["calendar-date-2026-09-01"].label.contains("仕事の日"))
        capture("whitespace-friend-privacy")
    }

    func testInlinePanelPlacementToggleEmptyAndEventDetail() {
        launchHome(theme: "softMinimal")
        let day = app.buttons["calendar-date-2026-09-02"]
        let monthFrame = element("monthCalendar").frame
        let expandedRowHeight = app.buttons["calendar-date-2026-09-09"].frame.minY - day.frame.minY
        day.tap()
        let panel = element("inlineDayPanel")
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(panel.frame.minY, day.frame.maxY)
        assertPanelPinned(panel)
        XCTAssertEqual(element("monthCalendar").frame.height, monthFrame.height, accuracy: 1)
        XCTAssertEqual(element("monthCalendar").frame.minY, monthFrame.minY, accuracy: 1)
        XCTAssertEqual(app.buttons["calendar-date-2026-09-09"].frame.minY - day.frame.minY, expandedRowHeight, accuracy: 1)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "inlineDayEvent-")).count, 1)
        capture("panel-busy")
        let event = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "inlineDayEvent-")).firstMatch
        XCTAssertTrue(event.exists)
        event.tap()
        XCTAssertTrue(app.navigationBars["詳細"].waitForExistence(timeout: 5))
        app.navigationBars["詳細"].buttons["閉じる"].tap()
        day.tap()
        XCTAssertTrue(panel.exists)
        XCTAssertTrue(day.isSelected)
        XCTAssertEqual(app.buttons["calendar-date-2026-09-09"].frame.minY - day.frame.minY, expandedRowHeight, accuracy: 2)
        app.buttons["calendar-date-2026-09-03"].tap()
        let toggle = element("workDayToggle")
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(toggle.value as? String, "オン")
        toggle.tap()
        let switchedOff = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            toggle.value as? String == "オフ"
        }, object: nil)
        if XCTWaiter.wait(for: [switchedOff], timeout: 2) == .timedOut, toggle.value as? String == "オン" {
            XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 5))
            if toggle.value as? String == "オン" { toggle.tap() }
        }
        XCTAssertTrue(element("inlineDayEmpty").waitForExistence(timeout: 5))
        XCTAssertEqual(element("workDayToggle").value as? String, "オフ")
        capture("panel-empty")
        app.buttons["inlineDayTimeBar"].tap()
        XCTAssertTrue(app.buttons["この日に予定を追加"].waitForExistence(timeout: 5))
    }

    func testLandscapeSelectedDayScrollsToEventDetails() {
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        launchHome(theme: "softMinimal")
        app.buttons["calendar-date-2026-09-02"].tap()
        XCTAssertTrue(element("inlineDayPanel").waitForExistence(timeout: 5))
        let add = app.buttons["inlineDayAdd"]
        addPanelEvent("打ち合わせ", using: add)
        XCTAssertTrue(app.staticTexts["appToast"].waitForNonExistence(timeout: 6))

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        app.buttons["calendar-date-2026-09-02"].tap()
        capture("panel-landscape-selected", screenshot: XCUIScreen.main.screenshot())
        let panelScroll = app.scrollViews["inlineDayPanel"]
        XCTAssertTrue(panelScroll.waitForExistence(timeout: 5))
        XCTAssertFalse(app.scrollViews["selectedDayEventScroll"].exists)

        let events = panelScroll.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "inlineDayEvent-"))
        XCTAssertEqual(events.count, 2)
        let event = events.element(boundBy: 1)
        let timeBar = app.buttons["inlineDayTimeBar"]
        let headerY = add.frame.minY
        XCTAssertGreaterThan(timeBar.frame.maxY, panelScroll.frame.maxY)
        for _ in 0..<3 where !panelScroll.frame.contains(timeBar.frame) { panelScroll.swipeUp() }
        XCTAssertLessThan(add.frame.minY, headerY)
        XCTAssertTrue(timeBar.isHittable)
        XCTAssertTrue(event.isHittable)
        XCTAssertTrue(panelScroll.frame.contains(event.frame), "Event \(event.frame), panel \(panelScroll.frame)")
        capture("panel-landscape-event", screenshot: XCUIScreen.main.screenshot())
        event.tap()
        let detail = app.navigationBars["詳細"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        detail.buttons["閉じる"].tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 5))
        XCTAssertLessThan(add.frame.minY, headerY)

        let nextDate = app.buttons["calendar-date-2026-09-01"]
        let calendar = app.scrollViews["homeScroll"]
        let navigationBar = app.navigationBars.firstMatch
        for _ in 0..<4 {
            let date = nextDate.frame
            let top = navigationBar.frame.maxY
            let bottom = panelScroll.frame.minY
            if date.minY >= top && date.maxY <= bottom { break }
            let middle = (top + bottom) / 2
            let maximumDistance = (bottom - top) * 0.4
            let distance = min(max(middle - date.midY, -maximumDistance), maximumDistance)
            let start = calendar.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: (middle - calendar.frame.minY) / calendar.frame.height))
            let end = start.withOffset(CGVector(dx: 0, dy: distance))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(nextDate.isHittable, "Date \(nextDate.frame), calendar \(calendar.frame), panel \(panelScroll.frame)")
        XCTAssertGreaterThanOrEqual(nextDate.frame.minY, navigationBar.frame.maxY)
        XCTAssertLessThanOrEqual(nextDate.frame.maxY, panelScroll.frame.minY)
        nextDate.tap()
        let nextHeading = panelScroll.staticTexts["2026年9月1日(火)"]
        XCTAssertTrue(nextHeading.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testInlinePanelLastWeekScreenshot() {
        launchHome(theme: "softMinimal")
        let day = app.buttons["calendar-date-2026-09-30"]
        for _ in 0..<4 where !day.isHittable { app.swipeUp() }
        let monthFrame = element("monthCalendar").frame
        day.tap()
        let panel = element("inlineDayPanel")
        let scroll = app.scrollViews["homeScroll"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        assertPanelPinned(panel)
        XCTAssertEqual(element("monthCalendar").frame.height, monthFrame.height, accuracy: 1)
        XCTAssertEqual(element("monthCalendar").frame.minY, monthFrame.minY, accuracy: 1)
        let panelFrame = panel.frame
        let work = element("workDayToggle")
        XCTAssertTrue(work.exists)
        XCTAssertEqual(work.label, "仕事の日")
        let event = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "inlineDayEvent-")).firstMatch
        XCTAssertTrue(event.exists)
        XCTAssertLessThanOrEqual(work.frame.maxY, event.frame.minY)
        XCTAssertFalse(element("inlineDayEmpty").exists)
        let ring = element("whitespace-2026-09-30")
        XCTAssertGreaterThan(ring.frame.width, 18)
        XCTAssertEqual(ring.frame.midX, day.frame.midX, accuracy: 1)
        XCTAssertEqual(ring.frame.midY, day.frame.midY, accuracy: 1)
        assertRingClearsCellEdges("2026-09-30")
        let cell = element("calendar-day-2026-09-30")
        let chip = cell.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "歯医者")).firstMatch
        XCTAssertGreaterThanOrEqual(chip.frame.minY, ring.frame.maxY)
        XCTAssertLessThanOrEqual(chip.frame.maxY, cell.frame.maxY)
        capture("panel-last-week")
        for _ in 0..<4 where !chip.isHittable || chip.frame.maxY > panel.frame.minY {
            scrollCalendarAbove(panel)
        }
        XCTAssertTrue(chip.isHittable)
        XCTAssertLessThanOrEqual(chip.frame.maxY, panel.frame.minY)
        capture("panel-last-week-revealed")
        let goals = element("homeGoalSummary")
        for _ in 0..<6 where goals.frame.maxY > panel.frame.minY || !goals.isHittable {
            scrollCalendarAbove(panel)
        }
        XCTAssertTrue(goals.isHittable)
        XCTAssertGreaterThanOrEqual(goals.frame.minY, scroll.frame.minY)
        XCTAssertLessThanOrEqual(goals.frame.maxY, panel.frame.minY)
        XCTAssertEqual(panel.frame.minY, panelFrame.minY, accuracy: 2)
        XCTAssertEqual(panel.frame.maxY, panelFrame.maxY, accuracy: 2)
        assertPanelPinned(panel)
        capture("panel-last-week-max-scroll")
    }

    func testInlinePanelOpensNeighborMonthDay() {
        launchHome(theme: "softMinimal")
        let date = app.buttons["calendar-date-2026-08-31"]
        let scroll = app.scrollViews["homeScroll"]
        let month = element("homeMonthHeading")
        let panel = element("inlineDayPanel")
        XCTAssertTrue(date.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["appToast"].waitForNonExistence(timeout: 10))

        XCTAssertTrue(date.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let visible = scroll.frame
        XCTAssertTrue(visible.contains(date.frame), "Date \(date.frame), visible calendar \(visible)")
        date.tap()

        XCTAssertTrue(panel.staticTexts["8月31日(月)"].waitForExistence(timeout: 5))
        XCTAssertTrue(month.label.hasPrefix("2026年8月"))
        assertPanelPinned(panel)
        XCTAssertTrue(app.buttons["inlineDayTimeBar"].isHittable)
        XCTAssertGreaterThan(panel.frame.height, 100)
        capture("panel-neighbor-new-week")
    }

    func testInlinePanelMotionOpenMoveAndClose() {
        launchHome(theme: "softMinimal")
        selectTapToShow()
        let panel = element("inlineDayPanel")
        app.buttons["calendar-date-2026-09-03"].tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        app.buttons["calendar-date-2026-09-09"].tap()
        XCTAssertTrue(panel.exists)
        XCTAssertTrue(panel.staticTexts["2026年9月9日(水)"].exists)
        assertOverlayPlacement(panel)
        app.buttons["calendar-date-2026-09-09"].tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
    }

    func testInlinePanelWorkDayIconUpdatesMonthAndExplains() {
        launchHome(theme: "softMinimal")
        let workDate = app.buttons["calendar-date-2026-09-03"]
        workDate.tap()
        let toggle = element("workDayToggle")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let workLabel = workDate.label
        XCTAssertTrue(workLabel.hasSuffix("、仕事の日"))
        XCTAssertEqual(toggle.value as? String, "オン")
        XCTAssertEqual(app.buttons["inlineDayTimeBar"].value as? String, "仕事 9:00–18:00")
        XCTAssertEqual(toggle.label, "仕事の日")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "workDayToggle").count, 1)
        XCTAssertFalse(app.descendants(matching: .any)["inlineDayWork-0"].exists)
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
        XCTAssertEqual(toggle.frame.width, 44, accuracy: 1)
        XCTAssertEqual(toggle.frame.midY, app.buttons["inlineDayAdd"].frame.midY, accuracy: 1)
        XCTAssertLessThan(toggle.frame.maxY, app.buttons["inlineDayTimeBar"].frame.minY)
        XCTAssertFalse(element("inlineDayEmpty").exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "inlineDayEvent-")).count, 0)
        capture("panel-work-no-events")
        toggle.tap()
        XCTAssertTrue(workDate.wait(for: \.label, toEqual: String(workLabel.dropLast("、仕事の日".count)), timeout: 5))
        XCTAssertEqual(toggle.value as? String, "オフ")
        XCTAssertFalse((app.buttons["inlineDayTimeBar"].value as? String ?? "").contains("仕事"))
        XCTAssertEqual(toggle.label, "仕事の日")
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
        XCTAssertTrue(element("inlineDayEmpty").exists)
        capture("panel-nonwork-no-events")
        toggle.tap()
        XCTAssertTrue(workDate.wait(for: \.label, toEqual: workLabel, timeout: 5))
        XCTAssertEqual(app.buttons["inlineDayTimeBar"].value as? String, "仕事 9:00–18:00")
        capture("panel-work-day")
        toggle.press(forDuration: 1)
        let info = app.buttons["仕事の日について"]
        XCTAssertTrue(info.waitForExistence(timeout: 5))
        info.tap()
        XCTAssertTrue(element("workDayExplanation").waitForExistence(timeout: 5))
        capture("panel-work-day-explanation")
    }

    func testSaturdayCanSwitchFromOffDayToWorkDay() {
        launchHome(theme: "softMinimal")
        let today = app.buttons["calendar-date-2026-09-01"]
        let saturday = app.buttons["calendar-date-2026-09-05"]
        let offLabel = saturday.label
        XCTAssertFalse(offLabel.contains("仕事の日"))
        saturday.tap()

        let toggle = element("workDayToggle")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "オフ")
        XCTAssertTrue(today.label.contains("今日"))
        XCTAssertTrue(saturday.isSelected)
        capture("soft-minimal-saturday-off")

        toggle.tap()
        XCTAssertTrue(saturday.wait(for: \.label, toEqual: offLabel + "、仕事の日", timeout: 5))
        XCTAssertEqual(toggle.value as? String, "オン")
        XCTAssertTrue(saturday.isSelected)
        capture("soft-minimal-saturday-work")
    }

    func testInlinePanelSeveralEventsScreenshotAndAdd() {
        launchHome(theme: "softMinimal")
        app.buttons["calendar-date-2026-09-02"].tap()
        let add = app.buttons["inlineDayAdd"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "inlineDayEvent-"))
        for (index, title) in ["打ち合わせ", "カフェでひと息", "資料の確認", "本を買う", "友達に電話"].enumerated() {
            addPanelEvent(title, using: add)
            if index == 0 {
                XCTAssertFalse(app.buttons["calendar-overflow-2026-09-02"].exists)
            }
            if index == 1 {
                XCTAssertEqual(rows.count, 3)
                XCTAssertTrue(app.staticTexts["appToast"].waitForNonExistence(timeout: 6))
                capture("panel-several-events")
            }
        }
        XCTAssertEqual(rows.count, 6)
        XCTAssertTrue(app.staticTexts["appToast"].waitForNonExistence(timeout: 6))
        let timeBar = app.buttons["inlineDayTimeBar"]
        let headerFrame = add.frame
        let timeBarFrame = timeBar.frame
        capture("panel-many-events-top")
        XCTAssertLessThan(timeBarFrame.maxY, app.tabBars.firstMatch.frame.minY)
        let eventScroll = app.scrollViews["selectedDayEventScroll"]
        XCTAssertTrue(eventScroll.exists)
        let lastRow = rows.element(boundBy: 5)
        XCTAssertFalse(lastRow.isHittable)
        for _ in 0..<4 where !eventScroll.frame.contains(lastRow.frame) { eventScroll.swipeUp() }
        XCTAssertTrue(lastRow.isHittable)
        XCTAssertTrue(eventScroll.frame.contains(lastRow.frame))
        XCTAssertEqual(add.frame.minY, headerFrame.minY, accuracy: 2)
        XCTAssertEqual(timeBar.frame.maxY, timeBarFrame.maxY, accuracy: 2)
        capture("panel-many-events-scrolled")
        lastRow.tap()
        XCTAssertTrue(app.navigationBars["詳細"].waitForExistence(timeout: 5))
    }

    private func addPanelEvent(_ title: String, using add: XCUIElement) {
        add.tap()
        let field = app.textFields["例：友達とご飯"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(title)
        app.navigationBars["予定を追加"].buttons["追加"].tap()
        let approve = app.buttons["このまま追加する"]
        if approve.waitForExistence(timeout: 3) { approve.tap() }
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        let dismissUndo = app.buttons["取り消しの案内を閉じる"]
        if dismissUndo.exists { dismissUndo.tap() }
    }

    func testAgendaHeightSettingResizesPanelAndAlwaysVisiblePanelCannotClose() {
        launchHome(theme: "softMinimal")
        selectTapToShow()
        let date = app.buttons["calendar-date-2026-09-02"]
        date.tap()
        let panel = element("inlineDayPanel")
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let heightForFourRows = panel.frame.height
        let close = app.buttons["inlineDayClose"]
        let minimumTouchDimension = 44.0 - 0.000_001
        XCTAssertGreaterThanOrEqual(close.frame.width, minimumTouchDimension)
        XCTAssertGreaterThanOrEqual(close.frame.height, minimumTouchDimension)
        close.tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))

        let tabs = app.tabBars.firstMatch
        tabs.buttons["設定"].tap()
        let heightPicker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "リストの高さ")).firstMatch
        for _ in 0..<6 where !heightPicker.isHittable { app.swipeUp() }
        XCTAssertTrue(heightPicker.isHittable)
        heightPicker.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let oneRow = app.buttons["予定1件分"]
        XCTAssertTrue(oneRow.waitForExistence(timeout: 5))
        oneRow.tap()
        tabs.buttons["ホーム"].tap()
        date.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertLessThan(panel.frame.height, heightForFourRows - 44)
        assertOverlayPlacement(panel)
        capture("panel-height-one-row")

        tabs.buttons["設定"].tap()
        app.buttons["常に表示"].tap()
        tabs.buttons["ホーム"].tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertFalse(close.exists)
    }

    private func selectTapToShow() {
        app.tabBars.buttons["設定"].tap()
        let settings = element("calendarDisplaySettings")
        for _ in 0..<5 where !settings.isHittable { app.swipeUp() }
        settings.tap()
        let onTap = app.buttons["タップ時に表示"]
        for _ in 0..<5 where !onTap.isHittable { app.swipeUp() }
        onTap.tap()
        app.tabBars.buttons["ホーム"].tap()
        XCTAssertTrue(element("inlineDayPanel").waitForNonExistence(timeout: 5))
    }

    private func assertPanelPinned(_ panel: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(panel.frame.width, app.frame.width, accuracy: 1, file: file, line: line)
        XCTAssertEqual(panel.frame.minY, app.scrollViews["homeScroll"].frame.maxY, accuracy: 1, file: file, line: line)
        XCTAssertLessThanOrEqual(panel.frame.maxY, app.tabBars.firstMatch.frame.minY + 1, file: file, line: line)
    }

    private func assertOverlayPlacement(_ panel: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let gap = app.tabBars.firstMatch.frame.minY - panel.frame.maxY
        XCTAssertGreaterThanOrEqual(gap, 6, file: file, line: line)
        XCTAssertLessThanOrEqual(gap, 32, file: file, line: line)
        let scroll = app.scrollViews["homeScroll"]
        XCTAssertTrue(scroll.frame.contains(panel.frame), file: file, line: line)
    }

    private func scrollCalendarAbove(_ panel: XCUIElement) {
        let scroll = app.scrollViews["homeScroll"]
        let exposedHeight = panel.frame.minY - scroll.frame.minY
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: exposedHeight * 0.9 / scroll.frame.height))
        let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: exposedHeight * 0.3 / scroll.frame.height))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    private func launchHome(theme: String) {
        app.launchArguments = ["-ui-testing", "-reset-demo", "-ui-theme", theme,
                               "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        let recommended = app.buttons["おすすめを確認"]
        if recommended.waitForExistence(timeout: 5) {
            recommended.tap()
            let start = app.buttons["余白を置いて始める"]
            XCTAssertTrue(start.waitForExistence(timeout: 5))
            start.tap()
        }
        XCTAssertTrue(element("monthCalendar").waitForExistence(timeout: 12))
        // The onboarding success toast otherwise temporarily covers the header.
        Thread.sleep(forTimeInterval: 3)
    }

    func testAllNovemberWeeksRemainReachableAfterRotation() {
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        for theme in ["softMinimal", "pixelCat", "silhouetteCat", "onelineCat"] {
            assertAllNovemberWeeksRemainReachable(theme: theme)
            app.terminate()
        }
    }

    private func assertAllNovemberWeeksRemainReachable(theme: String) {
        launchHome(theme: theme)

        let panel = element("inlineDayPanel")
        app.buttons["calendar-date-2026-09-02"].tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertGreaterThan(app.frame.height, app.frame.width)
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        assertPanelPinned(panel)

        let nextMonth = app.buttons["次の月"]
        nextMonth.tap()
        XCTAssertTrue(app.buttons["calendar-date-2026-10-08"].waitForExistence(timeout: 5))
        nextMonth.tap()

        for day in ["01", "02", "09", "16", "23", "30"] {
            let date = app.buttons["calendar-date-2026-11-\(day)"]
            if !date.isHittable { scrollCalendarAbove(panel) }
            XCTAssertTrue(date.wait(for: \.isHittable, toEqual: true, timeout: 5), "\(theme): November \(day) must be reachable")
            XCTAssertLessThanOrEqual(date.frame.maxY, app.tabBars.firstMatch.frame.minY)
        }
        capture("\(theme)-november-all-weeks")
        app.buttons["calendar-date-2026-11-30"].tap()
        XCTAssertTrue(panel.staticTexts["11月30日(月)"].waitForExistence(timeout: 5))
    }

    func testSoftMinimalHomeReachesBottomCard() {
        launchHome(theme: "softMinimal")
        capture("home-initial")
        let scroll = app.scrollViews["homeScroll"]
        assertPanelPinned(element("inlineDayPanel"))
        for _ in 0..<6 { scroll.swipeUp(velocity: .fast) }
        capture("home-bottom")
        let goals = element("homeGoalSummary")
        XCTAssertTrue(goals.isHittable)
        XCTAssertGreaterThanOrEqual(goals.frame.minY, scroll.frame.minY)
        XCTAssertLessThanOrEqual(goals.frame.maxY, scroll.frame.maxY)
        app.buttons["今日"].tap()
        XCTAssertTrue(app.buttons["calendar-date-2026-09-01"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    private func assertRingClearsCellEdges(_ date: String, file: StaticString = #filePath, line: UInt = #line) {
        let cell = element("calendar-day-\(date)").frame
        let ring = element("whitespace-\(date)").frame
        XCTAssertFalse(ring.isEmpty, file: file, line: line)
        XCTAssertTrue(cell.insetBy(dx: 2.25, dy: 2.25).contains(ring), "Ring \(ring) must clear cell edges \(cell)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(ring.minY - cell.minY, 4.25, "Ring must leave visible space below the selection outline", file: file, line: line)
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func capture(_ name: String, screenshot: XCUIScreenshot? = nil) {
        let attachment = XCTAttachment(screenshot: screenshot ?? app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
