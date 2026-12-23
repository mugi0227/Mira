import XCTest

/// Captures representative screens for visual review.
/// Every step is best-effort: a missing element skips that screen instead of
/// failing the run, so one layout change never costs the remaining captures.
final class MiraScreenshotUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    func testSoftMinimalUndoToastClearsNativeTabs() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-demo", "-ui-theme", "softMinimal", "-ui-testing-persistent-toast", "-AppleInterfaceStyle", "Light"]
        app.launch()
        let recommended = app.buttons["おすすめを確認"]
        if recommended.waitForExistence(timeout: 5) {
            recommended.tap()
            let start = app.buttons["余白を置いて始める"]
            XCTAssertTrue(start.waitForExistence(timeout: 5))
            start.tap()
        }
        let heading = app.descendants(matching: .any)["homeMonthHeading"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        XCTAssertEqual(heading.label, "2026年9月、11件の予定")
        app.tabBars.buttons["余白"].firstMatch.tap()
        let place = app.buttons["おすすめ配置を更新"]
        XCTAssertTrue(place.waitForExistence(timeout: 5))
        place.tap()
        let banner = app.descendants(matching: .any)["calendarUndoBanner"].firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        app.tabBars.buttons["調整"].firstMatch.tap()
        let tabs = app.tabBars.firstMatch
        let clearOfTabs = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            banner.exists && banner.frame.maxY <= tabs.frame.minY - 12
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [clearOfTabs], timeout: 5), .completed,
                       "Undo banner \(banner.frame) must clear native tabs \(tabs.frame)")
        for title in ["カレンダー", "調整", "余白", "Mira"] {
            XCTAssertTrue(tabs.buttons[title].firstMatch.isHittable)
        }
        let toast = app.staticTexts["appToast"]
        XCTAssertTrue(toast.exists)
        XCTAssertLessThanOrEqual(toast.frame.maxY, banner.frame.minY - 8)
        capture("toast-adjustments-soft-minimal")
        app.buttons["取り消す"].tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: banner)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed)
        XCTAssertTrue(tabs.buttons["カレンダー"].firstMatch.isHittable)
        XCTAssertLessThanOrEqual(toast.frame.maxY, tabs.frame.minY - 12)
        XCTAssertEqual(toast.frame.midX, app.frame.midX, accuracy: 1)
        capture("toast-undone-soft-minimal")
    }

    func testCaptureRepresentativeScreens() throws {
        try? FileManager.default.removeItem(atPath: "/tmp/mira-screenshots")
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-reset-demo"]
        app.launchArguments += ["-ui-theme", "softMinimal"]
        app.launchArguments += ["-AppleInterfaceStyle", "Light"]
        app.launch()

        ensureOnboarding(in: app)
        capture("01-onboarding-welcome")

        if tap(app.buttons["自分に合わせて設定する"], in: app) {
            for _ in 0..<2 { tapNext(in: app) }
            if app.staticTexts["普段、予定を入れたくない時間はある？"].waitForExistence(timeout: 4) {
                capture("02-onboarding-base-hours")
            }
            tapNext(in: app)
            tapNext(in: app)
            capture("03-onboarding-ready")
            tap(app.buttons["余白を置いて始める"], in: app)
        }

        _ = app.tabBars.buttons["カレンダー"].firstMatch.waitForExistence(timeout: 8)
        settle(1.0)
        capture("04-home-top")
        app.swipeUp()
        settle()
        capture("05-home-calendar")
        captureCalendarInteractions(in: app, prefix: "06")
        app.swipeDown()
        app.swipeDown()
        settle()

        if tap(app.buttons["friendViewToggle"], in: app) {
            settle(0.8)
            capture("08-friend-view")
            if tap(app.buttons["friendShareImage"], in: app, timeout: 3) {
                let shareSheet = app.otherElements["ActivityListView"]
                if shareSheet.waitForExistence(timeout: 6) {
                    settle(0.8)
                    capture("08b-friend-share-sheet")
                }
                dismissShareSheet(in: app)
            }
            tap(app.buttons["friendViewToggle"], in: app)
        }

        if tap(app.miraChatButton, in: app) {
            settle(0.8)
            capture("07a-chat-welcome")
            let suggestions = app.buttons.matching(identifier: "chatSuggestion")
            if suggestions.count > 1 {
                tap(suggestions.element(boundBy: 1), in: app)
                _ = app.staticTexts["chatAssistantText"].firstMatch.waitForExistence(timeout: 20)
                settle(1.0)
                capture("07b-chat-open-slots")
                let slot = app.buttons.matching(NSPredicate(format: "label CONTAINS '–'")).firstMatch
                if tap(slot, in: app, timeout: 2) {
                    settle(2.0)
                    capture("07c-chat-event-proposal")
                }
            }
            let input = app.descendants(matching: .any)["miraChatInput"]
            if input.waitForExistence(timeout: 3) {
                input.tap()
                input.typeText("来週は自分の時間を増やしたい")
                app.buttons["miraChatSend"].tap()
                let apply = app.buttons.matching(identifier: "selfTimeApply")
                if apply.firstMatch.waitForExistence(timeout: 20) {
                    settle(1.0)
                    capture("07d-chat-self-time-chips")
                    apply.element(boundBy: apply.count - 1).tap()
                    settle(1.0)
                    capture("07e-chat-self-time-applied")
                }
            }
        }

        if tap(app.tabBars.buttons["調整"].firstMatch, in: app) {
            capture("10-adjustments")
        }

        if tap(app.tabBars.buttons["余白"].firstMatch, in: app) {
            capture("11-my-margins")
            let review = app.descendants(matching: .any)["weeklyReviewCard"]
            if review.waitForExistence(timeout: 3) {
                var attempts = 0
                while attempts < 4, !review.isHittable || review.frame.maxY > app.frame.maxY - 140 {
                    app.swipeUp()
                    settle(0.4)
                    attempts += 1
                }
                capture("11b-weekly-review")
                app.swipeDown()
                app.swipeDown()
                app.swipeDown()
                settle()
            }
            let baseHours = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "普段は予定を置かない時間")).firstMatch
            if tap(baseHours, in: app, avoidingTabBar: true), app.navigationBars["基本時間"].waitForExistence(timeout: 3) {
                capture("12-base-hours-editor")
                tap(app.buttons["キャンセル"], in: app)
            }
        }

        app.openSettings()
        capture("13-settings")
        app.swipeUp()
        settle()
        capture("13b-settings-calendar-display")
        // Week start must flip the home grid too: capture it on Sunday, then restore.
        tap(app.buttons["calendarDisplaySettings"], in: app)
        app.swipeUp()
        app.swipeUp()
        let weekPicker = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "週の開始曜日")).firstMatch
        if tap(weekPicker, in: app), tap(app.buttons["日曜始まり"], in: app, timeout: 2) {
            capture("13c-settings-sunday-start")
            app.openCalendar()
            if app.buttons["homeSettingsButton"].exists {
                capture("13d-home-sunday-start")
                app.openSettings()
                tap(app.buttons["calendarDisplaySettings"], in: app)
                app.swipeUp()
                app.swipeUp()
            }
            let restore = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "週の開始曜日")).firstMatch
            if tap(restore, in: app) { tap(app.buttons["月曜始まり"], in: app, timeout: 2) }
        }
        if app.navigationBars["一般設定"].exists {
            tap(app.navigationBars["一般設定"].buttons.firstMatch, in: app)
        }
        app.swipeDown()
        settle()

        if tap(app.staticTexts["余白のおまかせ"], in: app),
           app.navigationBars["余白のおまかせ"].waitForExistence(timeout: 3) {
            capture("14-margin-comfort-settings")
            tap(app.navigationBars["余白のおまかせ"].buttons.firstMatch, in: app)
        }

        if tap(app.staticTexts["スキン"], in: app), app.navigationBars["スキン"].waitForExistence(timeout: 3) {
            capture("15-skin-picker")
            let softMinimal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Soft Minimal")).firstMatch
            if tap(softMinimal, in: app) {
                tap(app.navigationBars["スキン"].buttons.firstMatch, in: app)
                app.openCalendar()
                if app.buttons["homeSettingsButton"].exists {
                    capture("16-soft-minimal-home-top")
                    app.swipeUp()
                    settle()
                    capture("17-soft-minimal-home-calendar")
                    app.swipeDown()
                    app.swipeDown()
                }
                app.openSettings()
            } else {
                tap(app.navigationBars["スキン"].buttons.firstMatch, in: app)
            }
        }

        if tap(app.staticTexts["古いカレンダーから移行"], in: app),
           app.navigationBars["カレンダーの引っ越し"].waitForExistence(timeout: 3) {
            capture("18-legacy-import-intro")
        }
    }

    /// Day timeline, event detail and the add-event form are where the
    /// everyday "add / recolor / move" requests are judged.
    private func captureCalendarInteractions(in app: XCUIApplication, prefix: String) {
        let busyDay = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND NOT (label CONTAINS %@)", "9月", "予定なし")
        ).element(boundBy: 3)

        if busyDay.waitForExistence(timeout: 2) {
            let strip = busyDay.buttons.firstMatch
            if strip.exists, tap(strip, in: app) {
                if app.navigationBars["詳細"].waitForExistence(timeout: 3) {
                    capture("\(prefix)a-event-detail")
                    if tap(app.buttons["eventColor-greenLight"], in: app, timeout: 1) {
                        capture("\(prefix)a2-event-detail-color-picked")
                    }
                    app.swipeUp()
                    settle()
                    capture("\(prefix)b-event-detail-lower")
                }
                if tap(app.buttons["quickMove1"], in: app, timeout: 1) {
                    settle(1.2)
                    capture("\(prefix)b2-after-quick-move")
                } else {
                    dismissSheet(in: app)
                }
            }

            if tap(busyDay, in: app) {
                settle(0.8)
                capture("\(prefix)c-day-timeline")
                app.swipeUp()
                settle()
                capture("\(prefix)d-day-timeline-lower")
                tap(app.navigationBars.buttons.firstMatch, in: app)
            }
        }

        app.swipeDown()
        app.swipeDown()
        settle()
        if tap(app.buttons["追加メニュー"], in: app), tap(app.buttons["予定・余白を追加"], in: app) {
            settle(0.8)
            capture("\(prefix)e-add-event-form")
            app.swipeUp()
            settle()
            capture("\(prefix)f-add-event-form-lower")
            if tap(app.buttons["下書きを削除"], in: app, timeout: 1) {
                tap(app.alerts.buttons["削除"], in: app, timeout: 2)
            } else {
                dismissSheet(in: app)
            }
        }
    }

    /// The system share sheet labels its close button by locale.
    private func dismissShareSheet(in app: XCUIApplication) {
        for label in ["閉じる", "Close", "キャンセル", "Cancel"] {
            let button = app.otherElements["ActivityListView"].buttons[label]
            if button.exists {
                button.tap()
                settle(0.8)
                return
            }
        }
        if app.otherElements["ActivityListView"].exists {
            app.otherElements["ActivityListView"].swipeDown(velocity: .fast)
            settle(0.8)
        }
    }

    private func dismissSheet(in app: XCUIApplication) {
        for label in ["キャンセル", "閉じる", "完了"] where app.buttons[label].exists {
            tap(app.buttons[label], in: app)
            return
        }
        app.swipeDown(velocity: .fast)
        settle()
    }

    private func tapNext(in app: XCUIApplication) {
        tap(app.buttons["次へ"], in: app)
    }

    private func ensureOnboarding(in app: XCUIApplication) {
        if app.buttons["おすすめを確認"].waitForExistence(timeout: 4) { return }
        guard tap(app.buttons["設定"], in: app, timeout: 6),
              tap(app.buttons["サンプル状態へリセット"], in: app),
              tap(app.buttons["リセット"], in: app) else { return }
        _ = app.buttons["おすすめを確認"].waitForExistence(timeout: 6)
        settle()
    }

    /// Taps by coordinate so XCUITest never attempts its own scroll-to-visible,
    /// which fails for rows that sit under the floating tab bar.
    @discardableResult
    private func tap(
        _ element: XCUIElement,
        in app: XCUIApplication,
        timeout: TimeInterval = 4,
        avoidingTabBar: Bool = false
    ) -> Bool {
        guard element.waitForExistence(timeout: timeout) else { return false }
        var attempts = 0
        while attempts < 3,
              !element.isHittable || (avoidingTabBar && element.frame.midY > app.frame.maxY - 120) {
            app.swipeUp()
            settle(0.4)
            attempts += 1
        }
        guard element.exists, !element.frame.isEmpty else { return false }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        settle()
        return true
    }

    private func capture(_ name: String) {
        settle(0.35)
        let screenshot = XCUIScreen.main.screenshot()
        let directory = URL(fileURLWithPath: "/tmp/mira-screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(
            to: directory.appendingPathComponent("\(name).png"),
            options: .atomic
        )
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func settle(_ seconds: TimeInterval = 0.6) {
        Thread.sleep(forTimeInterval: seconds)
    }
}
