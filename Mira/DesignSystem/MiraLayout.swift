import SwiftUI

enum MiraLayout {
    static let controlSize: CGFloat = 44

    enum Home {
        static let screenInset = MiraSpacing.lg
        static let scrollFadeHeight = MiraSpacing.lg
        static let bottomScrollPadding: CGFloat = 80
        static let scrollEndBandHeight: CGFloat = 120
    }

    enum MonthCalendar {
        static let horizontalInset: CGFloat = 6
        static let dayInset: CGFloat = 4.5
        static let weekdayHeight: CGFloat = 30
        static let dividerThickness: CGFloat = 0.5
        static let regularRowHeight: CGFloat = 104
        static let sixWeekRowHeight: CGFloat = 88
        static let friendTitlePreviewBreakpoint: CGFloat = 100
        static let friendTitlePreviewHeight: CGFloat = 40
        static let friendTitleRowChrome: CGFloat = 44
        static let dateFontSize: CGFloat = 18
        static let dateToAgendaSpacing: CGFloat = 2
        static let dateRingOffset: CGFloat = 1
        static let agendaSpacing: CGFloat = 2
        static let holidayLabelHeight: CGFloat = 10
        static let compactChipHeight: CGFloat = 13
        static let chipFontSize: CGFloat = 10
        static let chipIconSize: CGFloat = 6.5
        static let chipHeight: CGFloat = 18
        static let chipRadius: CGFloat = 2.5
        static let timedChipInset: CGFloat = 2

        static func rowHeight(dayCount: Int) -> CGFloat {
            dayCount > 35 ? sixWeekRowHeight : regularRowHeight
        }
    }
}

enum MiraSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
    static let xl: CGFloat = 32
    static let xxl: CGFloat = 48
}

enum MiraRadius {
    static let small: CGFloat = 16
    static let medium: CGFloat = 24
    static let large: CGFloat = 34
}
