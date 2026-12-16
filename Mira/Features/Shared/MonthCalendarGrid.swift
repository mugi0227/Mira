import SwiftUI

struct MonthCalendarGrid: View {
    private typealias Metrics = MiraLayout.MonthCalendar

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let month: Date
    @Binding var selectedDate: Date
    let items: [CalendarItemSnapshot]
    let palette: MiraThemePalette
    var concept: HomeConcept?
    /// The available month viewport before subtracting the grid's own chrome.
    var preferredHeight: CGFloat? = nil
    var fitsAvailableHeight = false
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
    var workDays = WorkDayResolver()
    var sleepSchedule: SleepSchedule = .standard
    var onMoveItem: ((UUID, Date) -> Void)?
    var onSelectDate: ((Date) -> Void)?
    var onSelectItem: ((CalendarItemSnapshot) -> Void)?
    var tentativesByDay: [Date: [CalendarTentativeEntry]] = [:]
    var onSelectTentative: (CalendarTentativeEntry) -> Void = { _ in }

    private var calendar: Calendar {
        var value = Calendar.mira
        value.firstWeekday = weekStartDay.calendarFirstWeekday
        return value
    }

    private var showsWeekNumbers: Bool { displayOptions?.showsWeekNumbers == true }
    private var weekNumberWidth: CGFloat { showsWeekNumbers ? 23 : 0 }
    private var dayTopPadding: CGFloat {
        if concept == .lake { return 8 }
        return fitsAvailableHeight ? 1 : (privacyMode ? 2 : 5)
    }
    private var dateHeaderHeight: CGFloat { fitsAvailableHeight ? 24 : (privacyMode ? 26 : 34) }
    private var holidayHeaderHeight: CGFloat { Metrics.holidayLabelHeight + Metrics.agendaSpacing }
    private var spanChipHeight: CGFloat { fitsAvailableHeight ? Metrics.compactChipHeight : Metrics.chipHeight }
    private var spanLaneHeight: CGFloat { spanChipHeight + Metrics.agendaSpacing }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if showsWeekNumbers {
                    Text("週").font(.system(size: 9))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: weekNumberWidth)
                }
                ForEach(Array(weekStartDay.weekdaySymbols.enumerated()), id: \.offset) { index, symbol in
                    Text(symbol)
                        .font(.system(.caption, design: .rounded, weight: .bold))
                        .foregroundStyle(weekdayColor(for: index))
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: weekdayHeight)
                        .overlay(alignment: .trailing) {
                            if concept == nil && index < weekStartDay.weekdaySymbols.count - 1 {
                                gridLine.frame(width: Metrics.dividerThickness)
                            }
                        }
                }
            }
            .background(concept == nil ? palette.calendarHeader : .clear)

            gridLine.frame(height: Metrics.dividerThickness)

            let days = cells
            let baseHeight = rowHeight(dayCount: days.count)
            ForEach(0..<(days.count / 7), id: \.self) { week in
                let weekDays = Array(days[week * 7..<week * 7 + 7])
                let weekItems = weekDays.map(itemsForDay)
                let weekHolidays = weekDays.map(publicHoliday)
                let cellHeight = weekHeight(baseHeight, days: weekDays, items: weekItems)
                let spans = privacyMode || concept == .lake ? nil : weekSpanLayout(
                    days: weekDays, dayItems: weekItems, holidays: weekHolidays, cellHeight: cellHeight
                )
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        if showsWeekNumbers {
                            let number = CalendarDisplayOptions.weekNumber(for: weekDays[0], startingOn: weekStartDay)
                            Text("\(number)")
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: weekNumberWidth, height: cellHeight, alignment: .top)
                                .padding(.top, 6)
                                .frame(height: cellHeight, alignment: .top)
                                .accessibilityLabel("第\(number)週")
                                .accessibilityIdentifier("monthWeekNumber")
                        }
                        ForEach(weekDays.indices, id: \.self) { column in
                            dayCell(
                                weekDays[column], column: column, cellHeight: cellHeight,
                                dayItems: weekItems[column], holiday: weekHolidays[column],
                                spanLayout: spans?.layout, spansClearHoliday: spans?.clearsHoliday == true
                            )
                                .frame(minWidth: 0, maxWidth: .infinity)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if let spans, !spans.layout.segments.isEmpty {
                            weekSpans(spans.layout.segments, days: weekDays, cellHeight: cellHeight, clearsHoliday: spans.clearsHoliday)
                        }
                    }
                    if privacyMode && friendLevel == .busyTimes {
                        let weekDate = openedDate.flatMap { date in
                            weekDays.contains(where: { calendar.isDate($0, inSameDayAs: date) }) ? date : nil
                        }
                        InlineDayPanelSlot(date: weekDate) { date in
                            friendBusyDayPanel(date)
                                .padding(MiraSpacing.md)
                        }
                    }
                }
            }
        }
        // Inset the entire grid rather than every cell so all seven columns
        // stay aligned, including the leading/trailing days near the corners.
        .padding(.horizontal, privacyMode ? 0 : Metrics.horizontalInset)
        .background(concept == nil ? palette.calendarSurface : .clear)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("monthCalendar")
    }

    private var friendTitlePreviewLimit: Int {
        // Preserve the preview count from the original single-line layout,
        // before adding height for legible time/title pairs.
        Metrics.rowHeight(dayCount: cells.count) < Metrics.friendTitlePreviewBreakpoint ? 2 : 3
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

    private func weekHeight(_ base: CGFloat, days: [Date], items: [[CalendarItemSnapshot]]) -> CGFloat {
        let regular = Metrics.regularRowHeight + rokuyoHeight
        guard preferredHeight != nil, !fitsAvailableHeight, concept == nil, base < regular else { return base }
        let needsThirdLine = days.indices.contains {
            items[$0].count + tentativesForDay(days[$0]).count >= 3
        }
        return needsThirdLine ? regular : base
    }

    private func rowHeight(dayCount: Int) -> CGFloat {
        let hasPairedPreviews = privacyMode && friendLevel == .titles
        // Each time/title pair can use three fixed-size lines, without
        // reducing the original two or three previews to make room.
        let pairedRowHeight = CGFloat(friendTitlePreviewLimit) * Metrics.friendTitlePreviewHeight + Metrics.friendTitleRowChrome
        let regular = (hasPairedPreviews ? pairedRowHeight : Metrics.rowHeight(dayCount: dayCount)) + rokuyoHeight
        if !fitsAvailableHeight, let preferredHeight {
            let available = (preferredHeight - weekdayHeight - Metrics.dividerThickness) / CGFloat(dayCount / 7)
            return max((concept == .lake ? 80 : 82) + rokuyoHeight, available)
        }
        guard fitsAvailableHeight, let preferredHeight else { return regular }
        let chrome = weekdayHeight + Metrics.dividerThickness
        return max(39, min(regular, (preferredHeight - chrome) / CGFloat(dayCount / 7)))
    }

    private var weekdayHeight: CGFloat { fitsAvailableHeight ? 24 : Metrics.weekdayHeight }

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
        Rectangle().fill(concept == .lake ? .clear : palette.calendarDivider)
    }

    private var rokuyoHeight: CGFloat { displayOptions?.showsRokuyo == true ? 10 : 0 }

    private func showsRokuyo(cellHeight: CGFloat) -> Bool {
        rokuyoHeight > 0 && (!fitsAvailableHeight || cellHeight >= 52)
    }

    private func publicHoliday(_ date: Date) -> String? {
        showsPublicHolidays ? JapanesePublicHolidays.title(on: date, calendar: calendar) : nil
    }

    private func showsHoliday(_ holiday: String?, hasItems: Bool, cellHeight: CGFloat) -> Bool {
        holiday != nil && (!fitsAvailableHeight || !hasItems || cellHeight - (showsRokuyo(cellHeight: cellHeight) ? rokuyoHeight : 0) >= 53)
    }

    private func weekSpanLayout(
        days: [Date], dayItems: [[CalendarItemSnapshot]], holidays: [String?], cellHeight: CGFloat
    ) -> (layout: MonthCalendarWeekSpanLayout, clearsHoliday: Bool) {
        let holidayColumns = Set(days.indices.filter {
            showsHoliday(holidays[$0], hasItems: !dayItems[$0].isEmpty, cellHeight: cellHeight)
        })
        let headerHeight = dayTopPadding + dateHeaderHeight + Metrics.dateToAgendaSpacing
            + (showsRokuyo(cellHeight: cellHeight) ? rokuyoHeight : 0)
        let isShortRow = fitsAvailableHeight || cellHeight - rokuyoHeight < Metrics.regularRowHeight
        func laneLimits(clearsHoliday: Bool) -> [Int] {
            days.indices.map { column in
                let leavesRoomForHoliday = clearsHoliday || holidayColumns.contains(column)
                let availableHeight = cellHeight - headerHeight - (leavesRoomForHoliday ? holidayHeaderHeight : 0)
                guard availableHeight >= spanChipHeight else { return 0 }
                let entryCount = dayItems[column].count + tentativesForDay(days[column]).count
                if fitsAvailableHeight && entryCount > 1 && availableHeight < spanLaneHeight + 11 { return 0 }
                let fitsPair = preferredHeight != nil && !fitsAvailableHeight
                    && cellHeight - rokuyoHeight >= 82 && entryCount == 2
                return leavesRoomForHoliday || (isShortRow && !fitsPair) ? 1 : 2
            }
        }
        let layout = MonthCalendarWeekSpanLayout(days: days, items: items, laneLimits: laneLimits(clearsHoliday: false), calendar: calendar)
        let clearsHoliday = layout.segments.contains { !holidayColumns.isDisjoint(with: $0.columns) }
        guard clearsHoliday else { return (layout, false) }
        return (MonthCalendarWeekSpanLayout(days: days, items: items, laneLimits: laneLimits(clearsHoliday: true), calendar: calendar), true)
    }

    private func weekSpans(
        _ segments: [MonthCalendarWeekSpanLayout.Segment], days: [Date], cellHeight: CGFloat, clearsHoliday: Bool
    ) -> some View {
        let top = dayTopPadding + dateHeaderHeight + Metrics.dateToAgendaSpacing
            + (showsRokuyo(cellHeight: cellHeight) ? rokuyoHeight : 0)
            + (clearsHoliday ? holidayHeaderHeight : 0)
        return GeometryReader { geometry in
            let columnWidth = max(0, (geometry.size.width - weekNumberWidth) / CGFloat(days.count))
            ForEach(segments) { segment in
                let leading = segment.continuesBefore ? 0 : Metrics.dayInset
                let trailing = segment.continuesAfter ? 0 : Metrics.dayInset
                let item = segment.item
                CalendarEventStrip(item: item, palette: palette, displayOptions: displayOptions, startTime: nil,
                                   isCompact: fitsAvailableHeight, span: segment)
                    .frame(width: max(0, columnWidth * CGFloat(segment.columns.count) - leading - trailing))
                    .contentShape(Rectangle())
                    .onTapGesture { onSelectItem?(item) }
                    .draggable(allowsDragging ? item.id.uuidString : "")
                    .dropDestination(for: String.self) { payloads, location in
                        guard columnWidth > 0 else { return false }
                        let offset = min(segment.columns.count - 1, Int(max(0, location.x + leading) / columnWidth))
                        return moveItem(payloads, to: days[segment.columns.lowerBound + offset])
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(item.title)、\(displayOptions?.timeDescription(for: item) ?? item.timeDescription)")
                    .accessibilityHint("予定の詳細を開く")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { onSelectItem?(item) }
                    .accessibilityIdentifier("calendar-span-\(item.id.uuidString)-\(DateFormatter.mira("yyyy-MM-dd").string(from: days[0]))")
                    .offset(x: weekNumberWidth + columnWidth * CGFloat(segment.columns.lowerBound) + leading,
                            y: top + spanLaneHeight * CGFloat(segment.lane))
            }
        }
    }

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

    static func previewCounts(
        events: Int, tentatives: Int, limit: Int
    ) -> (events: Int, tentatives: Int, hidden: Int) {
        MonthCalendarWeekSpanLayout.previewCounts(events: events, tentatives: tentatives, limit: limit)
    }

    @ViewBuilder
    private func dayCell(
        _ date: Date, column: Int, cellHeight: CGFloat, dayItems: [CalendarItemSnapshot], holiday: String?,
        spanLayout: MonthCalendarWeekSpanLayout?, spansClearHoliday: Bool
    ) -> some View {
        let tentatives = tentativesForDay(date)
        let whitespace = privacyMode ? nil : DayWhitespace(date: date, items: items, baseRules: baseRules, calendar: calendar, workDays: workDays, sleepSchedule: sleepSchedule)
        let meterTime = whitespace.map { "\(whitespaceMeterDirection.timeLabel) \($0.durationText(for: whitespaceMeterDirection))" }
        let isSelected = (!privacyMode || friendLevel == .busyTimes) && openedDate.map { calendar.isDate(date, inSameDayAs: $0) } == true
        let isToday = calendar.isDate(date, inSameDayAs: referenceDate)
        let isInDisplayedMonth = calendar.isDate(date, equalTo: month, toGranularity: .month)
        let workDay: Bool? = privacyMode ? nil : workDays.isWorkDay(date, rules: baseRules, calendar: calendar)
        let isWorkDay = workDay == true
        let dayInset: CGFloat = privacyMode && friendLevel == .titles ? 0 : Metrics.dayInset
        let isCompact = cellHeight - rokuyoHeight < Metrics.regularRowHeight
        let showsRokuyo = showsRokuyo(cellHeight: cellHeight)
        let showsHoliday = showsHoliday(holiday, hasItems: !dayItems.isEmpty, cellHeight: cellHeight)
        let reservedLanes = spanLayout?.reservedLanes(at: column) ?? 0
        let clearsHoliday = reservedLanes > 0 && spansClearHoliday
        let agendaPreviewHeight = cellHeight - (showsRokuyo ? rokuyoHeight : 0) - (showsHoliday || clearsHoliday ? holidayHeaderHeight : 0)
        let holidayLabel = showsHoliday ? "" : holiday.map { "、\($0)" } ?? ""
        let dayLabel = "\(date.japaneseShortDate)を開く" + (isToday ? "、今日" : "") + (isWorkDay ? "、仕事の日" : "")
        let entryCount = dayItems.count + tentatives.count
        let visibleItemLimit = if fitsAvailableHeight {
            agendaPreviewHeight >= 54 || (entryCount == 1 && dayItems.count == 1) ? 1 : 0
        } else if privacyMode {
            holiday == nil ? 3 : 2
        } else {
            isCompact ? (holiday == nil || reservedLanes > 0 ? 1 : 0) : (holiday == nil && !clearsHoliday ? 2 : 1)
        }
        let fitsPair = preferredHeight != nil && agendaPreviewHeight >= 82 && entryCount == 2
        let fitsExtraTentative = !isCompact && dayItems.count <= 1 && reservedLanes < 2
        let showLastEntry = !fitsAvailableHeight && holiday == nil && entryCount == visibleItemLimit + 1
            && (fitsPair || fitsExtraTentative)
        let entryLimit = visibleItemLimit + (showLastEntry ? 1 : 0)
        let preview = spanLayout?.previewCounts(at: column, items: dayItems, tentatives: tentatives.count, limit: entryLimit)
            ?? Self.previewCounts(events: dayItems.count, tentatives: tentatives.count, limit: entryLimit)
        let visibleEvents = dayItems.filter { spanLayout?.spanningIDs.contains($0.id) != true }.prefix(preview.events)
        let visibleTentatives = tentatives.prefix(preview.tentatives)
        let hiddenCount = preview.hidden
        // A continuing bar can occupy lane two after the bar above it ends.
        let fillsFirstLane = reservedLanes == 2 && preview.events + preview.tentatives == 1
        let highlight = RoundedRectangle(cornerRadius: concept == nil ? 5 : 12, style: .continuous)
        let dateFontSize: CGFloat = fitsAvailableHeight ? 11 : Metrics.dateFontSize
        let ringDiameter: CGFloat = fitsAvailableHeight ? 21 : 32

        VStack(alignment: .leading, spacing: Metrics.dateToAgendaSpacing) {
            if showsRokuyo, let label = CalendarDisplayOptions.rokuyo(for: date) {
                Text(label)
                    .font(.system(size: 8))
                    .foregroundStyle(palette.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 8, alignment: .trailing)
                    .frame(height: reservedLanes > 0 ? rokuyoHeight - Metrics.dateToAgendaSpacing : nil)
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
                            size: dateFontSize + CGFloat(displayOptions?.textSize.rawValue ?? 0),
                            weight: displayOptions?.textWeight.fontWeight ?? (isSelected || isToday ? .semibold : .regular),
                            design: concept == .journal ? .serif : .rounded
                        ).monospacedDigit())
                        .foregroundStyle(dateForeground(
                            for: date,
                            workDay: workDay,
                            isHoliday: holiday != nil
                        ))
                        .frame(height: fitsAvailableHeight ? 22 : 26)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .frame(height: dateHeaderHeight)
            .buttonStyle(.plain)
            .accessibilityLabel(dayLabel + holidayLabel)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("calendar-date-\(DateFormatter.mira("yyyy-MM-dd").string(from: date))")
            .overlay {
                if let whitespace, let meterTime {
                    let fraction = whitespace.fraction(for: whitespaceMeterDirection)
                    WhitespaceRing(fraction: fraction, direction: whitespaceMeterDirection, palette: palette, isCompact: fitsAvailableHeight)
                        .frame(width: ringDiameter, height: ringDiameter)
                        .opacity(isInDisplayedMonth ? 1 : 0.3)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(meterTime)、\(Int((fraction * 100).rounded()))パーセント")
                        .accessibilityIdentifier("whitespace-\(DateFormatter.mira("yyyy-MM-dd").string(from: date))")
                }
            }
            // Use the space before the chips without changing their layout.
            .offset(y: privacyMode ? 0 : (fitsAvailableHeight ? Metrics.dateToAgendaSpacing : Metrics.dateRingOffset))

            VStack(spacing: Metrics.agendaSpacing) {
                if showsHoliday, let holiday {
                    Text(holiday)
                        .font(.system(size: 7.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.critical)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: clearsHoliday ? Metrics.holidayLabelHeight : nil)
                        .padding(.horizontal, 2)
                        .accessibilityIdentifier("monthPublicHoliday")
                } else if clearsHoliday {
                    Color.clear.frame(height: Metrics.holidayLabelHeight)
                }

                if concept == .lake, let whitespace {
                    LakeDayReading(
                        whitespace: whitespace, items: dayItems, tentativeCount: tentatives.count,
                        palette: palette, direction: whitespaceMeterDirection
                    )
                    .opacity(isInDisplayedMonth ? 1 : 0.42)
                } else if privacyMode {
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
                    if reservedLanes > 0 && !fillsFirstLane {
                        Color.clear.frame(height: CGFloat(reservedLanes) * spanLaneHeight - Metrics.agendaSpacing)
                    }

                    ForEach(visibleEvents) { item in
                        let startTime = displayOptions?.startTime(for: item)
                        HStack(spacing: 0) {
                            CalendarEventStrip(
                                item: item, palette: palette, displayOptions: displayOptions,
                                startTime: startTime, isCompact: fitsAvailableHeight,
                                journal: concept == .journal && entryCount == 1 && agendaPreviewHeight >= 82
                            )
                            .contentShape(RoundedRectangle(cornerRadius: Metrics.chipRadius, style: .continuous))
                            .onTapGesture { onSelectItem?(item) }
                            .draggable(allowsDragging ? item.id.uuidString : "")
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("\(item.title)、\(displayOptions?.timeDescription(for: item) ?? item.timeDescription)")
                            .accessibilityHint("予定の詳細を開く")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { onSelectItem?(item) }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, startTime == nil || concept == .journal ? 0 : Metrics.timedChipInset - dayInset)
                    }

                    ForEach(visibleTentatives) { entry in
                        CalendarTentativeChip(entry: entry, palette: palette, isCompact: true) {
                            onSelectTentative(entry)
                        }
                    }

                    if fillsFirstLane {
                        Color.clear.frame(height: spanChipHeight)
                    }
                    if hiddenCount > 0 {
                        Button {
                            select(date)
                        } label: {
                            Text("ほか \(hiddenCount)件")
                                .font(.system(size: 8, weight: .semibold, design: .rounded))
                                .foregroundStyle(palette.secondaryText)
                                .frame(maxWidth: .infinity, minHeight: fitsAvailableHeight || (isCompact && clearsHoliday) ? 11 : 14, alignment: .leading)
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
        .padding(.top, dayTopPadding)
        .padding(.horizontal, dayInset)
        .padding(.bottom, fitsAvailableHeight ? 0 : 3)
        .frame(maxWidth: .infinity, minHeight: cellHeight, maxHeight: cellHeight, alignment: .topLeading)
        .background {
            if concept == .lake, let whitespace {
                LakeDayWater(fraction: whitespace.fraction(for: whitespaceMeterDirection), palette: palette, isToday: isToday)
                    .padding(2)
                    .opacity(isInDisplayedMonth ? 1 : 0.42)
            } else if isToday {
                highlight.fill(palette.accentSoft)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            select(date)
        }
        .overlay(alignment: .trailing) {
            if column < 6 && concept == nil { gridLine.frame(width: Metrics.dividerThickness) }
        }
        .overlay(alignment: .bottom) {
            gridLine.frame(height: Metrics.dividerThickness)
        }
        .overlay {
            if isSelected {
                highlight.strokeBorder(palette.accent, lineWidth: 1.5)
                    .padding(concept == .lake ? 2 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .dropDestination(for: String.self) { payloads, _ in
            moveItem(payloads, to: date)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel(for: date, items: dayItems, meterTime: meterTime, isWorkDay: isWorkDay))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("calendar-day-\(DateFormatter.mira("yyyy-MM-dd").string(from: date))")
        .accessibilityAction(named: "日付を開く") {
            select(date)
        }
    }

    private func moveItem(_ payloads: [String], to date: Date) -> Bool {
        guard allowsDragging, !privacyMode,
              let raw = payloads.first,
              let id = UUID(uuidString: raw) else { return false }
        onMoveItem?(id, date)
        return true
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
    var isCompact = false

    var body: some View {
        let arc = Self.activeArc(fraction: fraction, direction: direction)
        let lineWidth: CGFloat = isCompact ? 1.5 : 2.5
        let circle = Circle().inset(by: isCompact ? lineWidth / 2 : 0)
        ZStack {
            circle.stroke(palette.accent.opacity(0.12), lineWidth: lineWidth)
            circle.trim(from: arc.lowerBound, to: arc.upperBound)
                .stroke(palette.calendarRingStroke, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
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
                .font(.system(size: MiraLayout.MonthCalendar.chipFontSize, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .foregroundStyle(palette.secondaryText)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: MiraLayout.MonthCalendar.chipHeight, alignment: .leading)
        .background(palette.secondaryText.opacity(0.14), in: RoundedRectangle(cornerRadius: MiraLayout.MonthCalendar.chipRadius, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct CalendarEventStrip: View {
    let item: CalendarItemSnapshot
    let palette: MiraThemePalette
    let displayOptions: CalendarDisplayOptions?
    let startTime: String?
    var isCompact = false
    var span: MonthCalendarWeekSpanLayout.Segment? = nil
    var journal = false

    private var appearance: CalendarLabelAppearance? {
        guard let displayOptions, item.kind == .confirmed else { return nil }
        return CalendarLabelAppearance(
            options: displayOptions, palette: palette, tag: chipTag,
            isTimed: !item.isAllDay && item.exactTimeKnown, isSpanning: span != nil
        )
    }

    var body: some View {
        let radius: CGFloat = journal ? 6 : MiraLayout.MonthCalendar.chipRadius
        let leading = span?.continuesBefore == true ? 0 : radius
        let trailing = span?.continuesAfter == true ? 0 : radius
        let shape = UnevenRoundedRectangle(topLeadingRadius: leading, bottomLeadingRadius: leading,
                                           bottomTrailingRadius: trailing, topTrailingRadius: trailing)
        let height = isCompact ? MiraLayout.MonthCalendar.compactChipHeight : MiraLayout.MonthCalendar.chipHeight
        let layout = journal && (startTime != nil || symbol != nil)
            ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: startTime == nil ? 2 : 0.5))
        layout {
            if let startTime {
                Text(startTime)
                    .font(.system(size: journal ? 9 : 7, weight: .semibold).width(.condensed))
                    .fixedSize(horizontal: true, vertical: false)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: MiraLayout.MonthCalendar.chipIconSize, weight: .bold))
                    .accessibilityHidden(true)
            }

            Text(chipTitle)
                .font(.system(
                    size: MiraLayout.MonthCalendar.chipFontSize + CGFloat(displayOptions?.textSize.rawValue ?? 0),
                    weight: displayOptions?.textWeight.fontWeight ?? .semibold, design: .rounded
                ))
                .lineLimit(journal ? 2 : 1)
                .multilineTextAlignment(span == nil ? .center : .leading)
                .minimumScaleFactor(0.72)
        }
        .foregroundStyle(appearance?.foreground ?? (item.kind == .confirmed && !item.countsAgainstWhitespace ? palette.secondaryText : (chipTag.map(palette.chipText(for:)) ?? palette.primaryText)))
        .opacity(item.kind == .confirmed && !item.countsAgainstWhitespace ? 0.7 : 1)
        .padding(.horizontal, journal ? 3 : (startTime == nil ? 5 : 3.5))
        .padding(.vertical, isCompact || span != nil ? 0 : 3)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: span == nil ? nil : height,
               alignment: span == nil ? .center : .leading)
        .background(stripBackground)
        .overlay(alignment: .leading) {
            if span?.continuesBefore != true, appearance == nil, item.kind != .margin, let tag = item.colorTag {
                palette.bar(for: tag).frame(width: startTime == nil ? 2.5 : 2)
            }
        }
        .overlay {
            shape
                .stroke(
                    item.kind == .margin && !palette.isCatSkin ? palette.primaryText.opacity(0.28)
                        : (chipTag?.needsOutline == true && appearance?.textOnly != true ? palette.primaryText.opacity(0.22) : Color.clear),
                    style: StrokeStyle(lineWidth: 0.7, dash: item.kind == .margin ? [2, 1.5] : [])
                )
        }
        .clipShape(shape)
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
        if span != nil, item.kind == .confirmed && !item.isImportantTime && item.colorTag == nil {
            return palette.accentSoft
        }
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
