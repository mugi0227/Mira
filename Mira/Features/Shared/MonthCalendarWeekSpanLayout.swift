import Foundation

struct MonthCalendarWeekSpanLayout {
    struct Segment: Identifiable {
        let item: CalendarItemSnapshot
        let columns: ClosedRange<Int>
        let continuesBefore: Bool
        let continuesAfter: Bool
        let lane: Int

        var id: UUID { item.id }
    }

    let segments: [Segment]
    let spanningIDs: Set<UUID>

    init(days: [Date], items: [CalendarItemSnapshot], laneLimits: [Int], calendar: Calendar) {
        var segments: [Segment] = []
        var spanningIDs: Set<UUID> = []
        var lanes = Array(repeating: Set<Int>(), count: laneLimits.max() ?? 0)
        let candidates = items.filter { item in
            guard item.endDate > item.startDate,
                  let firstDay = calendar.dateInterval(of: .day, for: item.startDate)
            else { return false }
            return item.endDate > firstDay.end
        }.sorted { lhs, rhs in
            if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
            if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
            if lhs.endDate != rhs.endDate { return lhs.endDate > rhs.endDate }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        if let firstDay = days.first, let lastDay = days.last {
            let previousDay = firstDay.addingDays(-1, calendar: calendar)
            let nextDay = lastDay.addingDays(1, calendar: calendar)
            for item in candidates {
                let covered = days.indices.filter { item.overlapsDay(days[$0], calendar: calendar) }
                guard let first = covered.first, let last = covered.last else { continue }
                spanningIDs.insert(item.id)
                let limit = covered.map { laneLimits[$0] }.min() ?? 0
                guard let lane = lanes.prefix(limit).firstIndex(where: { $0.isDisjoint(with: covered) }) else { continue }
                lanes[lane].formUnion(covered)
                segments.append(Segment(
                    item: item, columns: first...last,
                    continuesBefore: item.overlapsDay(previousDay, calendar: calendar),
                    continuesAfter: item.overlapsDay(nextDay, calendar: calendar),
                    lane: lane
                ))
            }
        }
        self.segments = segments
        self.spanningIDs = spanningIDs
    }

    func reservedLanes(at column: Int) -> Int {
        (segments.lazy.filter { $0.columns.contains(column) }.map(\.lane).max() ?? -1) + 1
    }

    func previewCounts(
        at column: Int, items: [CalendarItemSnapshot], tentatives: Int, limit: Int
    ) -> (events: Int, tentatives: Int, hidden: Int) {
        let spanningCount = items.lazy.filter { spanningIDs.contains($0.id) }.count
        let visibleSpans = segments.lazy.filter { $0.columns.contains(column) }.count
        let slots = max(0, limit - reservedLanes(at: column))
        let singles = Self.previewCounts(events: items.count - spanningCount, tentatives: tentatives, limit: slots)
        return (singles.events, singles.tentatives, singles.hidden + spanningCount - visibleSpans)
    }

    static func previewCounts(
        events: Int, tentatives: Int, limit: Int
    ) -> (events: Int, tentatives: Int, hidden: Int) {
        let shownEvents = min(events, limit)
        let shownTentatives = min(tentatives, limit - shownEvents)
        return (shownEvents, shownTentatives, events + tentatives - shownEvents - shownTentatives)
    }
}
