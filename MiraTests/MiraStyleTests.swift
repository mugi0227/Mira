import SwiftUI
import SwiftData
import UIKit
import XCTest
@testable import Mira

@MainActor
final class MiraStyleTests: XCTestCase {
    func testReduceMotionDisablesSelectionSpring() {
        XCTAssertNil(MiraMotion.selection(reduceMotion: true))
        XCTAssertNotNil(MiraMotion.selection(reduceMotion: false))
    }

    func testMonthDateColorDistinguishesOffDaysFromWorkDaysRegardlessOfWeekday() throws {
        let wednesday = try XCTUnwrap(Calendar.mira.date(from: DateComponents(year: 2026, month: 9, day: 2)))
        let saturday = wednesday.addingDays(3)
        let sunday = wednesday.addingDays(4)
        let neighbor = wednesday.addingDays(-2)
        let palette = MiraThemePalette(kind: .softMinimal, colorScheme: .light)
        let grid = MonthCalendarGrid(month: wednesday, selectedDate: .constant(wednesday), items: [], palette: palette,
                                     displayOptions: CalendarDisplayOptions(), referenceDate: wednesday)
        let holidayRed = palette.critical.opacity(0.88)

        for date in [wednesday, saturday, sunday] {
            XCTAssertEqual(grid.dateForeground(for: date, workDay: true, isHoliday: false), palette.primaryText)
            XCTAssertEqual(grid.dateForeground(for: date, workDay: false, isHoliday: false), holidayRed)
            XCTAssertEqual(grid.dateForeground(for: date, workDay: true, isHoliday: true), holidayRed)
        }
        XCTAssertEqual(grid.dateForeground(for: neighbor, workDay: false, isHoliday: false), palette.secondaryText.opacity(0.48))
        XCTAssertEqual(grid.dateForeground(for: saturday, workDay: nil, isHoliday: false), palette.accent)
        XCTAssertEqual(grid.dateForeground(for: wednesday, workDay: nil, isHoliday: false), palette.primaryText)
    }

    func testOneLineCatIsASelectableCatSkin() {
        XCTAssertTrue(AppThemeKind.allCases.contains(.onelineCat))
        XCTAssertEqual(AppThemeKind(rawValue: AppThemeKind.onelineCat.rawValue), .onelineCat)
        XCTAssertTrue(AppThemeKind.onelineCat.isCat)
        XCTAssertFalse(AppThemeKind.softMinimal.isCat)
        for scheme in [ColorScheme.light, .dark] {
            XCTAssertTrue(MiraThemePalette(kind: .onelineCat, colorScheme: scheme).isCatSkin)
        }
    }

    func testUntaggedMonthSpansHaveVisibleFillInEverySkin() {
        for theme in AppThemeKind.allCases {
            for scheme in [ColorScheme.light, .dark] {
                for color in AppColorStyle.allCases {
                    let palette = MiraThemePalette(kind: theme, colorScheme: scheme, colorStyle: color)
                    var options = CalendarDisplayOptions()
                    options.distinguishesTimedEvents = true

                    for isTimed in [false, true] {
                        let bar = CalendarLabelAppearance(options: options, palette: palette, tag: nil,
                                                          isTimed: isTimed, isSpanning: true)
                        let context = "\(theme) \(scheme) \(color)"
                        XCTAssertGreaterThanOrEqual(contrast(bar.background, palette.accentSoft), 1.12, context)
                        XCTAssertGreaterThanOrEqual(contrast(bar.background, palette.surface), 1.12, context)
                        XCTAssertGreaterThanOrEqual(contrast(bar.foreground, bar.background), 4.5)
                    }

                    let event = CalendarLabelAppearance(options: options, palette: palette, tag: nil, isTimed: true)
                    XCTAssertEqual(event.background, .clear)
                    let memo = CalendarLabelAppearance(options: options, palette: palette, tag: nil, isTimed: false)
                    XCTAssertEqual(memo.background, palette.elevatedSurface)
                }
            }
        }
    }

    func testTaggedMonthSpansKeepTheirEventColorWhenTimedLabelsAreTextOnly() {
        let palette = MiraThemePalette(kind: .pixelCat, colorScheme: .light)
        var options = CalendarDisplayOptions()
        options.distinguishesTimedEvents = true
        let bar = CalendarLabelAppearance(options: options, palette: palette, tag: .sky, isTimed: true, isSpanning: true)
        let memo = CalendarLabelAppearance(options: options, palette: palette, tag: .sky, isTimed: false, isSpanning: true)

        XCTAssertEqual(bar.background, palette.swatch(for: .sky).opacity(0.14))
        XCTAssertEqual(memo.background, palette.swatch(for: .sky))
    }

    func testOneLineCatHasLightAndDarkArtworkForEveryMood() {
        let moods: [CatMood] = [.idle, .relaxed, .sleeping, .thinking, .tired, .warning, .happy, .celebrating, .inviting]
        XCTAssertEqual(Set(moods.map { OneLineCatPose(mood: $0) }), Set(OneLineCatPose.allCases))
        for pose in OneLineCatPose.allCases {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let image = UIImage(named: pose.assetName, in: .main, compatibleWith: UITraitCollection(userInterfaceStyle: style))
                XCTAssertNotNil(image, "\(pose) \(style.rawValue)")
                XCTAssertGreaterThan(image?.size.width ?? 0, 80, "\(pose) should show the whole body")
            }
        }
    }

    func testAccentLabelsHaveReadableContrastInBothThemes() {
        for theme in AppThemeKind.allCases {
            for scheme in [ColorScheme.light, .dark] {
                for style in AppColorStyle.allCases {
                    let palette = MiraThemePalette(kind: theme, colorScheme: scheme, colorStyle: style)
                    let foreground = luminance(palette.onAccent)
                    let background = luminance(palette.accent)
                    let contrast = (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
                    XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(theme) \(scheme) \(style)")
                }
            }
        }
    }

    func testGoalRingPaletteStaysDistinctAndReadableAcrossSkinsAndAppColors() {
        for scheme in [ColorScheme.light, .dark] {
            let reference = MiraThemePalette(kind: .softMinimal, colorScheme: scheme)
            for theme in AppThemeKind.allCases {
                for style in AppColorStyle.allCases {
                    let palette = MiraThemePalette(kind: theme, colorScheme: scheme, colorStyle: style)
                    let variant = "\(theme) \(scheme) \(style)"
                    XCTAssertEqual(palette.goalRingProgress, reference.goalRingProgress, variant)
                    XCTAssertEqual(palette.goalRingTrack, reference.goalRingTrack, variant)
                    XCTAssertNotEqual(palette.goalRingProgress, palette.accent, variant)
                    XCTAssertGreaterThanOrEqual(contrast(palette.goalRingProgress, palette.background), 4.5, variant)
                    XCTAssertGreaterThanOrEqual(contrast(palette.goalRingProgress, palette.goalRingTrack), 2, variant)
                    XCTAssertGreaterThanOrEqual(contrast(palette.onWarning, palette.warning), 4.5, variant)
                }
            }
        }
    }

    func testAssistantSkinDoesNotForceCatVoice() {
        for theme in AppThemeKind.allCases {
            let message = AssistantEngine().message(theme: theme, month: .now, goals: [], items: [])
            XCTAssertFalse(message.title.contains("にゃ"))
            XCTAssertFalse(message.body.contains("にゃ"))
        }
    }

    func testColorChoiceSurvivesRelaunchAndSkinChanges() async throws {
        let container = try makeContainer()
        let store = makeStore(container)
        await store.bootstrap()
        XCTAssertEqual(store.colorStyle, .blue)

        store.setColorStyle(.sage)
        for theme in AppThemeKind.allCases {
            store.setTheme(theme)
            XCTAssertEqual(store.colorStyle, .sage)
        }

        let relaunched = makeStore(container)
        await relaunched.bootstrap()
        XCTAssertEqual(relaunched.colorStyle, .sage)
    }

    func testVividBlueIsDistinctAndCodable() throws {
        let style = AppColorStyle.vividBlue
        XCTAssertTrue(AppColorStyle.allCases.contains(style))
        let encoded = try JSONEncoder().encode(style)
        XCTAssertEqual(String(decoding: encoded, as: UTF8.self), "\"vividBlue\"")
        XCTAssertEqual(try JSONDecoder().decode(AppColorStyle.self, from: encoded), style)

        for scheme in [ColorScheme.light, .dark] {
            let vivid = MiraThemePalette(kind: .softMinimal, colorScheme: scheme, colorStyle: style)
            let standard = MiraThemePalette(kind: .softMinimal, colorScheme: scheme, colorStyle: .blue)
            XCTAssertNotEqual(vivid.accent, standard.accent)
            XCTAssertNotEqual(vivid.accentSoft, standard.accentSoft)
        }
    }

    func testVividBlueLightUsesWhiteAndHighContrastCalendarAccents() {
        let vivid = MiraThemePalette(kind: .softMinimal, colorScheme: .light, colorStyle: .vividBlue)
        let standard = MiraThemePalette(kind: .softMinimal, colorScheme: .light)
        XCTAssertEqual(luminance(vivid.background), 1, accuracy: 0.001)
        XCTAssertEqual(luminance(vivid.surface), 1, accuracy: 0.001)
        XCTAssertEqual(luminance(vivid.elevatedSurface), 1, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual((luminance(vivid.onAccent) + 0.05) / (luminance(vivid.accent) + 0.05), 7)
        XCTAssertGreaterThanOrEqual((luminance(vivid.accentSoft) + 0.05) / (luminance(vivid.calendarRingStroke) + 0.05), 4.5)
        XCTAssertEqual(vivid.calendarRingStroke, vivid.accent)
        XCTAssertEqual(standard.calendarRingStroke, standard.accent.opacity(0.75))
    }

    func testOnlyVividBlueHasAHomeScrollEndGradient() {
        for scheme in [ColorScheme.light, .dark] {
            for style in AppColorStyle.allCases {
                let palette = MiraThemePalette(kind: .softMinimal, colorScheme: scheme, colorStyle: style)
                XCTAssertEqual(palette.homeScrollEndGradient != nil, style == .vividBlue)
            }
        }
    }

    func testVividBlueTodayKeepsOffDaysAndHolidaysDistinct() throws {
        let today = try XCTUnwrap(Calendar.mira.date(from: DateComponents(year: 2026, month: 9, day: 1)))
        for scheme in [ColorScheme.light, .dark] {
            let palette = MiraThemePalette(kind: .softMinimal, colorScheme: scheme, colorStyle: .vividBlue)
            let grid = MonthCalendarGrid(month: today, selectedDate: .constant(today), items: [], palette: palette,
                                         displayOptions: CalendarDisplayOptions(), referenceDate: today)
            let workDay = grid.dateForeground(for: today, workDay: true, isHoliday: false)
            let offDay = grid.dateForeground(for: today, workDay: false, isHoliday: false)
            let holiday = grid.dateForeground(for: today, workDay: true, isHoliday: true)
            XCTAssertEqual(workDay, palette.primaryText)
            XCTAssertEqual(offDay, palette.critical.opacity(0.88))
            XCTAssertEqual(offDay, holiday)
            XCTAssertNotEqual(offDay, workDay)
            XCTAssertGreaterThanOrEqual(contrast(workDay, palette.accentSoft), 4.5)
        }
    }

    func testMissingOrUnknownColorChoiceDefaultsToBlue() async throws {
        let store = makeStore(try makeContainer())
        await store.bootstrap()
        for raw in [nil, "unknown-color"] as [String?] {
            store.settingsEntity?.colorStyleRaw = raw
            store.applySettings()
            XCTAssertEqual(store.colorStyle, .blue)
        }
    }

    func testNewAndInvalidThemeSettingsDefaultToSoftMinimal() async throws {
        XCTAssertEqual(AppSettingsEntity().themeRaw, AppThemeKind.softMinimal.rawValue)
        let store = makeStore(try makeContainer())
        XCTAssertEqual(store.theme, .softMinimal)
        await store.bootstrap()
        XCTAssertEqual(store.theme, .softMinimal)
        store.settingsEntity?.themeRaw = "unknown-theme"
        store.applySettings()
        XCTAssertEqual(store.theme, .softMinimal)
    }

    func testSavedCatThemesSurviveRelaunch() async throws {
        let container = try makeContainer()
        let store = makeStore(container)
        await store.bootstrap()
        for theme in AppThemeKind.allCases where theme.isCat {
            store.setTheme(theme)
            let relaunched = makeStore(container)
            await relaunched.bootstrap()
            XCTAssertEqual(relaunched.theme, theme)
        }
    }

    func testDemoResetRestoresSoftMinimal() async throws {
        let store = makeStore(try makeContainer())
        await store.bootstrap()
        store.setTheme(.pixelCat)
        await store.resetDemo()
        XCTAssertEqual(store.theme, .softMinimal)
        XCTAssertEqual(store.settingsEntity?.themeRaw, AppThemeKind.softMinimal.rawValue)
    }

    func testDemoResetRestoresPersistedCalendarDisplayDefaults() async throws {
        let defaults = UserDefaults.standard
        let key = CalendarDisplayOptions.storageKey
        let savedValue = defaults.object(forKey: key)
        defer { defaults.set(savedValue, forKey: key) }
        let store = makeStore(try makeContainer())
        await store.bootstrap()
        store.calendarDisplayOptions.showsWeekNumbers = true
        store.calendarDisplayOptions.showsRokuyo = true
        store.calendarDisplayOptions.pagesVertically = true
        XCTAssertNotEqual(CalendarDisplayOptions.load(from: defaults), CalendarDisplayOptions())

        await store.resetDemo()

        XCTAssertEqual(store.calendarDisplayOptions, CalendarDisplayOptions())
        XCTAssertEqual(CalendarDisplayOptions.load(from: defaults), CalendarDisplayOptions())
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            AppSettingsEntity.self, CalendarItemEntity.self, MarginGoalEntity.self,
            BaseRuleEntity.self, AdjustmentEntity.self, PendingInvitationEntity.self,
            LoadRuleEntity.self, ImportantPersonEntity.self, ConversationCaseEntity.self,
            RebalanceProposalEntity.self
        ])
        return try ModelContainer(for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }

    private func makeStore(_ container: ModelContainer) -> MiraStore {
        MiraStore(container: container, classifier: RuleBasedSemanticClassifier(),
            conversationInterpreter: RuleBasedConversationInterpreter(), draftStorage: DraftStorage())
    }

    private func contrast(_ first: Color, _ second: Color) -> Double {
        let foreground = luminance(first)
        let background = luminance(second)
        return (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
    }

    private func luminance(_ color: Color) -> Double {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let channels = [red, green, blue].map { value -> Double in
            let value = Double(value)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
    }
}
