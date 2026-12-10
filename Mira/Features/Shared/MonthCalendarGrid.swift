import SwiftUI

struct MonthCalendarGrid: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let month: Date
    @Binding var selectedDate: Date
    let items: [CalendarItemSnapshot]
    let palette: MiraThemePalette
    /// Home can use spare space within day cells to keep the whole month in
    /// view. Dense/small screens still scroll rather than shrinking text.
    var preferredHeight: CGFloat? = nil
    var weekStartDay: WeekStartDay = .monday
    var whitespaceMeterDirection: WhitespaceMeterDirection = .remaining
    var displayOptions: CalendarDisplayOptions? = nil
    var showsPublicHolidays = false
    var referenceDate: Date = .now
    var allowsDragging = true
    /// Friend view uses the recipient's level and never reveals margin titles or kinds.
    var privacyMode = false
    var friendLevel: FriendShareLevel = .freeOnly
    var baseRules: [BaseAvailabilityRule] = []
    var openedDate: Date? = nil
    var onAddEvent: ((Date) -> Void)?
    var onOpenTimeline: ((Date) -> Void)?
    var workDays = WorkDayResolver()
    var onMoveItem: ((UUID, Date) -> Void)?
    var onSelectDate: ((Date) -> Void)?
    var onSelectItem: ((CalendarItemSnapshot) -> Void)?
    var tentativesByDay: [Date: [CalendarTentativeEntry]] = [:]
    var onSelectTentative: (CalendarTentativeEntry.Source) -> Void = { _ in }

    private var calendar: Calendar {
        var value = Calendar.mira
        value.firstWeekday = weekStartDay.calendarFirstWeekday
        return value
    }

    private var showsWeekNumbers: Bool { displayOptions?.showsWeekNumbers == true }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if showsWeekNumbers {
                    Text("週").font(.system(size: 9))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 23)
                }
                ForEach(Array(weekStartDay.weekdaySymbols.enumerated()), id: \.offset) { index, symbol in
                    Text(symbol)
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .foregroundStyle(weekdayColor(for: index))
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 30)
                        .overlay(alignment: .trailing) {
                            if !palette.isCatSkin && index < weekStartDay.weekdaySymbols.count - 1 {
                                gridLine.frame(width: 0.5)
                            }
                        }
                }
            }
            .background(palette.isCatSkin ? palette.elevatedSurface.opacity(0.7) : palette.background)

            if !palette.isCatSkin { gridLine.frame(height: 0.5) }

            let days = cells
            let cellHeight = rowHeight(dayCount: days.count)
            ForEach(0..<(days.count / 7), id: \.self) { week in
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        if showsWeekNumbers {
                            let number = CalendarDisplayOptions.weekNumber(for: days[week * 7], startingOn: weekStartDay)
                            Text("\(number)")
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: 23, height: cellHeight, alignment: .top)
                                .padding(.top, 6)
                                .frame(height: cellHeight, alignment: .top)
                                .accessibilityLabel("第\(number)週")
                                .accessibilityIdentifier("monthWeekNumber")
                        }
                        ForEach(week * 7..<week * 7 + 7, id: \.self) { index in
                            dayCell(days[index], index: index, cellHeight: cellHeight)
                                .frame(minWidth: 0, maxWidth: .infinity)
                        }
                    }
                    if !privacyMode || friendLevel == .busyTimes {
                        let agendaDate = !privacyMode && displayOptions?.alwaysShowsAgenda == true ? selectedDate : openedDate
                        let weekDate = agendaDate.flatMap { date in
                            days[week * 7..<week * 7 + 7].contains(where: { calendar.isDate($0, inSameDayAs: date) }) ? date : nil
                        }
                        InlineDayPanelSlot(date: weekDate) { date in
                            if privacyMode {
                                friendBusyDayPanel(date)
                                    .padding(MiraSpacing.md)
                            } else {
                                InlineDayPanel(
                                    date: date, items: itemsForDay(date), palette: palette,
                                    onAdd: { onAddEvent?(date) },
                                    onOpenTimeline: { onOpenTimeline?(date) },
                                    onSelectItem: { onSelectItem?($0) },
                                    workIntervals: workDays.intervals(on: date, rules: baseRules, calendar: calendar),
                                    workDayRow: { AnyView(InlineWorkDayRow(date: date, hours: $0, palette: palette)) },
                                    displayOptions: displayOptions,
                                    tentatives: tentativesForDay(date),
                                    referenceDate: referenceDate,
                                    onSelectTentative: onSelectTentative
                                )
                                .padding(16)
                            }
                        }
                    }
                }
            }
        }
        // Inset the entire grid rather than every cell so all seven columns
        // stay aligned, including the leading/trailing days near the corners.
        .padding(.horizontal, palette.isCatSkin ? MiraSpacing.lg : (privacyMode ? 0 : 6))
        .padding(.top, palette.isCatSkin ? MiraSpacing.lg : 0)
        .padding(.bottom, palette.isCatSkin ? MiraSpacing.lg : 0)
        .background(palette.surface.opacity(palette.isCatSkin ? 1 : 0.42))
        .clipShape(RoundedRectangle(cornerRadius: palette.isCatSkin ? MiraRadius.large : 0, style: .continuous))
        .overlay {
            if palette.isCatSkin {
                RoundedRectangle(cornerRadius: MiraRadius.large, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 2)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("monthCalendar")
    }

    private var friendTitlePreviewLimit: Int {
        // Preserve the preview count from the original single-line layout,
        // before adding height for legible time/title pairs.
        var height: CGFloat = cells.count > 35 ? 88 : 104
        if palette.isCatSkin, let preferredHeight {
            let chrome = 30 + MiraSpacing.lg * 2
            height = min(height, (preferredHeight - chrome) / CGFloat(cells.count / 7))
        }
        return height < 100 ? 2 : 3
    }

    private func friendBusyDayPanel(_ date: Date) -> some View {
        let content = FriendDayContent(date: date, items: itemsForDay(date), baseRules: baseRules,
                                       level: .busyTimes, calendar: calendar, workDays: workDays)
        return VStack(alignment: .leading, spacing: MiraSpacing.xs) {
            Text(DateFormatter.mira("M月d日(E)").string(from: date))
                .font(.headline)
                .foregroundStyle(palette.primaryText)
                .accessibilityAddTraits(.isHeader)
            ForEach(content.lines.isEmpty ? ["予定なし"] : content.lines, id: \.self) { line in
                Text(line)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .miraCard(palette)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("friendBusyDayPanel")
    }

    private func rowHeight(dayCount: Int) -> CGFloat {
        let hasPairedPreviews = privacyMode && friendLevel == .titles
        // Each time/title pair can use three fixed-size lines, without
        // reducing the original two or three previews to make room.
        let pairedRowHeight = CGFloat(friendTitlePreviewLimit) * 40 + 44
        let regular: CGFloat = (hasPairedPreviews ? pairedRowHeight : (dayCount > 35 ? 88 : 104)) + rokuyoHeight
        guard palette.isCatSkin, let preferredHeight else { return regular }
        let chrome = 30 + MiraSpacing.lg * 2
        let hasOverflow = cells.contains { date in
            let count = items.filter { $0.overlapsDay(date, calendar: calendar) }.count + tentativesForDay(date).count
            let hasHoliday = showsPublicHolidays && JapanesePublicHolidays.isHoliday(date, calendar: calendar)
            return count > (privacyMode ? (hasHoliday ? 1 : 2) : (hasHoliday ? 0 : 1))
        }
        // Keep the ring, two-line title and overflow link inside each row;
        // friend mode instead reserves room for availability bands or pairs.
        let minimum: CGFloat = if hasPairedPreviews {
            pairedRowHeight
        } else if privacyMode {
            hasOverflow ? 88 : 76
        } else {
            hasOverflow ? 92 : 76
        }
        return max(minimum, min(regular, (preferredHeight - chrome) / CGFloat(dayCount / 7)))
    }

    /// Only the weeks the month actually spans, so the space a trailing row of
    /// next-month dates used to take goes to larger cells instead. Leading and
    /// trailing neighbor dates in those weeks still show for planning ahead.
    private var cells: [Date] {
        let key = MonthKey(date: month, calendar: calendar)
        let first = key.firstDay
        let weekday = calendar.component(.weekday, from: first)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        let gridStart = calendar.date(byAdding: .day, value: -leading, to: first) ?? first
        let daysInMonth = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        let weeks = Int((Double(leading + daysInMonth) / 7).rounded(.up))
        return (0..<(weeks * 7)).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: gridStart)
        }
    }

    private var gridLine: some View {
        Rectangle().fill(palette.primaryText.opacity(palette.isCatSkin ? 0.07 : 0.11))
    }

    private var rokuyoHeight: CGFloat { displayOptions?.showsRokuyo == true ? 10 : 0 }

    private func weekdayColor(for index: Int) -> Color {
        let weekday = (calendar.firstWeekday - 1 + index) % 7 + 1
        if let displayOptions, displayOptions.daysOff.contains(weekday) { return palette.critical.opacity(0.86) }
        switch weekday {
        case 7: return privacyMode ? palette.accent : palette.critical.opacity(0.86)
        case 1 where displayOptions == nil: return palette.critical.opacity(0.86)
        default: return palette.secondaryText
        }
    }

    func itemsForDay(_ date: Date) -> [CalendarItemSnapshot] {
        items
            .filter {
                privacyMode && friendLevel != .freeOnly
                    ? $0.overlapsFriendShareDay(date, calendar: calendar)
                    : $0.overlapsDay(date, calendar: calendar)
            }
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                return lhs.startDate < rhs.startDate
            }
    }

    private func tentativesForDay(_ date: Date) -> [CalendarTentativeEntry] {
        privacyMode ? [] : tentativesByDay[calendar.startOfDay(for: date), default: []]
    }

    @ViewBuilder
    private func dayCell(_ date: Date, index: Int, cellHeight: CGFloat) -> some View {
        let dayItems = itemsForDay(date)
        let tentatives = tentativesForDay(date)
        let whitespace = privacyMode ? nil : DayWhitespace(date: date, items: items, baseRules: baseRules, calendar: calendar, workDays: workDays)
        let meterTime = whitespace.map { "\(whitespaceMeterDirection.timeLabel) \($0.durationText(for: whitespaceMeterDirection))" }
        let isSelected = (!privacyMode || friendLevel == .busyTimes) && openedDate.map { calendar.isDate(date, inSameDayAs: $0) } == true
        let isToday = calendar.isDate(date, inSameDayAs: referenceDate)
        let isInDisplayedMonth = calendar.isDate(date, equalTo: month, toGranularity: .month)
        let workDay: Bool? = privacyMode ? nil : workDays.isWorkDay(date, rules: baseRules, calendar: calendar)
        let isWorkDay = workDay == true
        let column = index % 7
        let holiday = showsPublicHolidays ? JapanesePublicHolidays.title(on: date, calendar: calendar) : nil
        let dayInset: CGFloat = privacyMode && friendLevel == .titles ? 0 : 4.5
        // Leave space for the overflow link instead of clipping a third chip
        // when the calendar uses a shorter row on a compact viewport.
        let isCompact = privacyMode ? palette.isCatSkin && cellHeight < 100 : cellHeight - rokuyoHeight < 104
        let visibleItemLimit = if privacyMode {
            isCompact ? (holiday == nil ? 2 : 1) : (holiday == nil ? 3 : 2)
        } else {
            isCompact ? (holiday == nil ? 1 : 0) : (holiday == nil ? 2 : 1)
        }
        let canReplaceOverflowWithTentative = !palette.isCatSkin && !isCompact && holiday == nil
            && dayItems.count <= 1 && dayItems.count + tentatives.count == visibleItemLimit + 1
        let entryLimit = visibleItemLimit + (canReplaceOverflowWithTentative ? 1 : 0)
        let reservesTentativeSlot = entryLimit > 1 && !tentatives.isEmpty
        let visibleEvents = dayItems.prefix(entryLimit - (reservesTentativeSlot ? 1 : 0))
        let visibleTentatives = tentatives.prefix(entryLimit - visibleEvents.count)
        let hiddenCount = dayItems.count + tentatives.count - visibleEvents.count - visibleTentatives.count

        VStack(alignment: .leading, spacing: 2) {
            if rokuyoHeight > 0, let label = CalendarDisplayOptions.rokuyo(for: date) {
                Text(label)
                    .font(.system(size: 8))
                    .foregroundStyle(palette.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 8, alignment: .trailing)
                    .padding(.trailing, 2)
                    .accessibilityIdentifier("monthRokuyo")
            }
            Button {
                select(date)
            } label: {
                HStack {
                    Spacer(minLength: 0)
                    Text("\(calendar.component(.day, from: date))")
                        .font(.system(
                            size: 18 + CGFloat(displayOptions?.textSize.rawValue ?? 0),
                            weight: displayOptions?.textWeight.fontWeight ?? (isSelected || isToday ? .semibold : .regular),
                            design: palette.isCatSkin ? .serif : .rounded
                        ).monospacedDigit())
                        .foregroundStyle(dateForeground(
                            for: date,
                            workDay: workDay,
                            isHoliday: holiday != nil
                        ))
                        .frame(height: 26)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .frame(height: privacyMode ? 26 : 34)
            .buttonStyle(.plain)
            .accessibilityLabel("\(date.japaneseShortDate)を開く" + (isToday ? "、今日" : "") + (isWorkDay ? "、仕事の日" : ""))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("calendar-date-\(DateFormatter.mira("yyyy-MM-dd").string(from: date))")
            .overlay {
                if let whitespace, let meterTime {
                    let fraction = whitespace.fraction(for: whitespaceMeterDirection)
                    WhitespaceRing(fraction: fraction, direction: whitespaceMeterDirection, palette: palette)
                        .frame(width: 32, height: 32)
                        .opacity(isInDisplayedMonth ? 1 : 0.3)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(meterTime)、\(Int((fraction * 100).rounded()))パーセント")
                        .accessibilityIdentifier("whitespace-\(DateFormatter.mira("yyyy-MM-dd").string(from: date))")
                }
            }

            VStack(spacing: 2) {
                if let holiday {
                    Text(holiday)
                        .font(.system(size: 7.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.critical)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 2)
                        .accessibilityIdentifier("monthPublicHoliday")
                }

                if privacyMode {
                    if friendLevel != .freeOnly {
                        let content = FriendDayContent(date: date, items: dayItems, baseRules: baseRules, level: friendLevel, calendar: calendar, workDays: workDays)
                        if friendLevel == .titles {
                            ForEach(Array(content.gridEntries.prefix(friendTitlePreviewLimit).enumerated()), id: \.offset) { _, entry in
                                Text("\(entry.time)\n\(entry.title)")
                                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                                    .foregroundStyle(palette.secondaryText)
                                    .lineLimit(3)
                                    .lineSpacing(1)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity)
                                    .padding(.bottom, 2)
                                    .accessibilityIdentifier("friendDayContent")
                            }
                        } else {
                            ForEach(Array(content.gridLines.prefix(visibleItemLimit).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                                    .foregroundStyle(palette.secondaryText)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .accessibilityIdentifier("friendDayContent")
                            }
                        }
                        let limit = friendLevel == .titles ? friendTitlePreviewLimit : visibleItemLimit
                        if content.gridLines.count > limit {
                            Text("ほか \(content.gridLines.count - limit)件")
                                .font(.system(size: 8, weight: .semibold, design: .rounded))
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(1)
                        }
                    } else {
                        let availability = FriendAvailability(date: date, items: dayItems, baseRules: baseRules, calendar: calendar, workDays: workDays)
                        if availability.hasAllDayEvent || availability.bands.allSatisfy({ !$0.isBusy }) {
                            Text(availability.summary)
                                .font(.system(size: 9, weight: .semibold, design: .rounded))
                                .foregroundStyle(availability.hasAllDayEvent ? palette.secondaryText : palette.accent)
                        } else {
                            ForEach(availability.bands) { band in
                                Text(band.label)
                                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                                    .foregroundStyle(band.isBusy ? palette.secondaryText : palette.accent)
                            }
                        }
                    }
                } else {
                    ForEach(visibleEvents) { item in
                        let startTime = palette.isCatSkin ? nil : displayOptions?.startTime(for: item)
                        HStack(spacing: 0) {
                            CalendarEventStrip(item: item, palette: palette, displayOptions: displayOptions, startTime: startTime)
                            .contentShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                            .onTapGesture { onSelectItem?(item) }
                            .draggable(allowsDragging ? item.id.uuidString : "")
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("\(item.title)、\(displayOptions?.timeDescription(for: item) ?? item.timeDescription)")
                            .accessibilityHint("予定の詳細を開く")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { onSelectItem?(item) }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, startTime == nil ? 0 : 2 - dayInset)
                    }

                    ForEach(visibleTentatives) { entry in
                        CalendarTentativeChip(entry: entry, palette: palette, isCompact: true) {
                            onSelectTentative(entry.source)
                        }
                    }

                    if hiddenCount > 0 {
                        Button {
                            select(date)
                        } label: {
                            Text("ほか \(hiddenCount)件")
                                .font(.system(size: 8, weight: .semibold, design: .rounded))
                                .foregroundStyle(palette.secondaryText)
                                .frame(maxWidth: .infinity, minHeight: 14, alignment: .leading)
                                .padding(.horizontal, 2)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("ほか\(hiddenCount)件の予定を表示")
                        .accessibilityHint("この日の予定をすべて開く")
                        .accessibilityIdentifier("calendar-overflow-\(DateFormatter.mira("yyyy-MM-dd").string(from: date))")
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.top, privacyMode ? 2 : 5)
        .padding(.horizontal, dayInset)
        .padding(.bottom, 3)
        .frame(maxWidth: .infinity, minHeight: cellHeight, maxHeight: cellHeight, alignment: .topLeading)
        .background {
            if isToday || isSelected {
                let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
                shape.fill(isToday ? palette.accentSoft : .clear)
                    .overlay {
                        if isSelected {
                            shape.strokeBorder(palette.accent, lineWidth: 1.5)
                        }
                    }
                    .padding(2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            select(date)
        }
        .overlay(alignment: .trailing) {
            if !palette.isCatSkin && column < 6 { gridLine.frame(width: 0.5) }
        }
        .overlay(alignment: .bottom) {
            if !palette.isCatSkin { gridLine.frame(height: 0.5) }
        }
        .dropDestination(for: String.self) { payloads, _ in
            guard allowsDragging, !privacyMode,
                  let raw = payloads.first,
                  let id = UUID(uuidString: raw) else { return false }
            onMoveItem?(id, date)
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel(for: date, items: dayItems, meterTime: meterTime, isWorkDay: isWorkDay))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("calendar-day-\(DateFormatter.mira("yyyy-MM-dd").string(from: date))")
        .accessibilityAction(named: "日付を開く") {
            select(date)
        }
    }

    private func select(_ date: Date) {
        withAnimation(MiraMotion.selection(reduceMotion: reduceMotion)) {
            selectedDate = date
        }
        onSelectDate?(date)
    }

    static func personalDateForeground(workDay: Bool, isHoliday: Bool, palette: MiraThemePalette) -> Color {
        isHoliday || !workDay ? palette.critical.opacity(0.88) : palette.primaryText
    }

    func dateForeground(for date: Date, workDay: Bool?, isHoliday: Bool) -> Color {
        let isToday = calendar.isDate(date, inSameDayAs: referenceDate)
        let isInDisplayedMonth = calendar.isDate(date, equalTo: month, toGranularity: .month)
        if !isInDisplayedMonth && !isToday { return palette.secondaryText.opacity(0.48) }
        if let workDay { return Self.personalDateForeground(workDay: workDay, isHoliday: isHoliday, palette: palette) }
        let holidayRed = palette.critical.opacity(0.88)
        if isHoliday { return holidayRed }
        let weekday = calendar.component(.weekday, from: date)
        if let displayOptions, displayOptions.daysOff.contains(weekday) { return holidayRed }
        if weekday == 7 { return palette.accent }
        if weekday == 1 && displayOptions == nil { return holidayRed }
        return palette.primaryText
    }

    private func accessibilityLabel(for date: Date, items: [CalendarItemSnapshot], meterTime: String?, isWorkDay: Bool) -> String {
        let formatter = DateFormatter.mira("M月d日 EEEE")
        let suffix = privacyMode
            ? FriendDayContent(date: date, items: items, baseRules: baseRules, level: friendLevel, calendar: calendar, workDays: workDays).lines.joined(separator: "、")
            : (items.isEmpty ? "予定なし" : items.map(\.title).joined(separator: "、"))
        let workDayLabel = isWorkDay ? "、仕事の日" : ""
        return "\(formatter.string(from: date))、\(suffix)" + workDayLabel + (meterTime.map { "、\($0)" } ?? "")
    }
}

struct WhitespaceRing: View {
    let fraction: Double
    let direction: WhitespaceMeterDirection
    let palette: MiraThemePalette

    var body: some View {
        let arc = Self.activeArc(fraction: fraction, direction: direction)
        ZStack {
            Circle().stroke(palette.accent.opacity(0.12), lineWidth: 2.5)
            Circle().trim(from: arc.lowerBound, to: arc.upperBound)
                .stroke(palette.accent.opacity(0.75), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }

    static func activeArc(fraction: Double, direction: WhitespaceMeterDirection) -> ClosedRange<Double> {
        let fraction = min(1, max(0, fraction))
        return switch direction {
        case .remaining: (1 - fraction)...1
        case .occupied: 0...fraction
        }
    }
}

private struct BusyStrip: View {
    let palette: MiraThemePalette

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "lock.fill")
                .font(.system(size: 7, weight: .bold))
                .accessibilityHidden(true)
            Text("予定あり")
                .font(.system(size: palette.isCatSkin ? 10.5 : 10, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .foregroundStyle(palette.secondaryText)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
        .background(palette.secondaryText.opacity(0.14), in: RoundedRectangle(cornerRadius: palette.isCatSkin ? 5 : 2.5, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct CalendarEventStrip: View {
    let item: CalendarItemSnapshot
    let palette: MiraThemePalette
    let displayOptions: CalendarDisplayOptions?
    let startTime: String?

    private var appearance: CalendarLabelAppearance? {
        guard let displayOptions, item.kind == .confirmed else { return nil }
        return CalendarLabelAppearance(
            options: displayOptions, palette: palette, tag: chipTag,
            isTimed: !item.isAllDay && item.exactTimeKnown
        )
    }

    var body: some View {
        HStack(spacing: startTime == nil ? 2 : 0.5) {
            if let startTime {
                Text(startTime)
                    .font(.system(size: 7, weight: .semibold).width(.condensed))
                    .fixedSize(horizontal: true, vertical: false)
            } else if !palette.isCatSkin, let symbol {
                Image(systemName: symbol)
                    .font(.system(size: palette.isCatSkin ? 8 : 6.5, weight: .bold))
                    .accessibilityHidden(true)
            }

            Text(chipTitle)
                .font(.system(
                    size: 10 + CGFloat(displayOptions?.textSize.rawValue ?? 0),
                    weight: displayOptions?.textWeight.fontWeight ?? .semibold, design: .rounded
                ))
                .lineLimit(palette.isCatSkin ? 2 : 1)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(palette.isCatSkin ? 1 : 0.72)
        }
        .foregroundStyle(appearance?.foreground ?? (item.kind == .confirmed && !item.countsAgainstWhitespace ? palette.secondaryText : (chipTag.map(palette.chipText(for:)) ?? palette.primaryText)))
        .opacity(item.kind == .confirmed && !item.countsAgainstWhitespace ? 0.7 : 1)
        .padding(.horizontal, startTime == nil ? 5 : 3.5)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, minHeight: palette.isCatSkin ? 26 : 18, alignment: .center)
        .background(stripBackground)
        .overlay(alignment: .leading) {
            if appearance == nil, item.kind != .margin, let tag = item.colorTag {
                palette.bar(for: tag).frame(width: startTime == nil ? 2.5 : 2)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: palette.isCatSkin ? 7 : 2.5, style: .continuous)
                .stroke(
                    item.kind == .margin && !palette.isCatSkin ? palette.primaryText.opacity(0.28)
                        : (chipTag?.needsOutline == true && appearance?.textOnly != true ? palette.primaryText.opacity(0.22) : Color.clear),
                    style: StrokeStyle(lineWidth: 0.7, dash: item.kind == .margin ? [2, 1.5] : [])
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: palette.isCatSkin ? 7 : 2.5, style: .continuous))
    }

    /// Margins named after their kind read as a short word; a margin the
    /// person named themselves keeps that name.
    private var chipTag: EventColorTag? {
        item.kind == .margin ? nil : item.colorTag
    }

    private var chipTitle: String {
        guard item.kind == .margin, let kind = item.marginKind else { return item.title }
        return item.title == kind.title || item.title == kind.canonicalKind.title ? kind.shortTitle : item.title
    }

    private var stripBackground: Color {
        if let appearance { return appearance.background }
        if palette.isCatSkin && item.kind == .confirmed && !item.isImportantTime && item.colorTag == nil { return .clear }
        return palette.color(for: item).opacity(item.kind == .margin ? 0.82 : 0.96)
    }

    private var symbol: String? {
        if item.kind == .margin { return item.marginKind?.symbolName ?? "leaf.fill" }
        if item.kind == .confirmed && !item.countsAgainstWhitespace { return "note.text" }
        if item.kind == .birthday { return "gift.fill" }
        if item.isImportantTime { return "heart.fill" }
        return nil
    }
}
