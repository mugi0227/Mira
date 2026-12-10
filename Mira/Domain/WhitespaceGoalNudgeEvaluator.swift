import Foundation

enum MarginNudgeThreshold: String, Codable, CaseIterable, Identifiable, Sendable {
    case off, tight, early, standard, relaxed

    var id: Self { self }

    var title: String {
        switch self {
        case .off: "オフ"
        case .tight: "1.0倍（ギリギリ）"
        case .early: "1.5倍（少し早め）"
        case .standard: "2.0倍（標準）"
        case .relaxed: "3.0倍（余裕をもって）"
        }
    }

    var multiplier: Double? {
        switch self {
        case .off: nil
        case .tight: 1
        case .early: 1.5
        case .standard: 2
        case .relaxed: 3
        }
    }
}

struct WhitespaceGoalNudge: Equatable, Sendable {
    let message: String
    let detail: String?
    let highlightedGoalID: UUID
    let highlightedGoalKind: MarginKind
    let remainingNeeded: Int
    let availableChances: Int
    let isCombinedTightness: Bool
}

struct WhitespaceGoalStatus: Identifiable, Sendable {
    let goal: MarginGoalSnapshot
    let achieved: Int
    let chances: Int
    let suggestions: [DateInterval]

    var id: UUID { goal.id }
    var remaining: Int { max(0, goal.targetCount - achieved) }
}

struct WhitespaceGoalNudgeEvaluator: Sendable {
    var calendar: Calendar = .mira
    var workDays = WorkDayResolver()
    var sleepSchedule = SleepSchedule.standard

    private struct Demand {
        let goal: MarginGoalSnapshot
        let needed: Int
        let chances: Int

        var duration: Int { goal.effectiveDurationMinutes }
        var ratio: Double { Double(chances) / Double(needed) }
    }

    func evaluate(
        month: Date,
        now: Date,
        items: [CalendarItemSnapshot],
        goals: [MarginGoalSnapshot],
        importantPeople: [(name: String, monthlyTarget: Int)],
        baseRules: [BaseAvailabilityRule],
        threshold: MarginNudgeThreshold
    ) -> WhitespaceGoalNudge? {
        guard let multiplier = threshold.multiplier,
              let interval = calendar.dateInterval(of: .month, for: month),
              interval.end > now else { return nil }

        let monthItems = items.filter { $0.startDate >= interval.start && $0.startDate < interval.end }
        let remaining = activeGoals(goals, month: month).compactMap { goal -> (goal: MarginGoalSnapshot, needed: Int)? in
            let needed = goal.targetCount - goal.achievedCount(in: interval, items: monthItems, calendar: calendar)
            return needed > 0 ? (goal, needed) : nil
        }
        guard !remaining.isEmpty else { return nil }

        let capacities = freeIntervals(in: interval, now: now, items: items, baseRules: baseRules)
            .map { Int($0.duration / 60) }
        let demands = remaining.map { goal, needed in
            Demand(goal: goal, needed: needed, chances: capacities.reduce(0) { $0 + $1 / goal.effectiveDurationMinutes })
        }
        guard let mostUrgent = demands.min(by: {
            $0.ratio == $1.ratio ? $0.goal.priority > $1.goal.priority : $0.ratio < $1.ratio
        }) else { return nil }

        let individuallyTight = mostUrgent.ratio <= multiplier
        if !individuallyTight && fitsTogether(demands, multiplier: multiplier, capacities: capacities) { return nil }

        let person = mostUrgent.goal.kind == .importantPeople ? importantPeople.first { person in
            monthItems.filter {
                $0.countsAgainstWhitespace && $0.title.contains(person.name)
            }.count < person.monthlyTarget
        } : nil
        let message: String
        if let person {
            message = "「\(person.name)」さんとの予定、そろそろ入れておきますか？"
        } else if individuallyTight {
            message = "「\(mostUrgent.goal.title)」を入れられる枠が少なくなってきました"
        } else {
            message = "今月の余白目標、そろそろ入れておくと安心です"
        }

        return WhitespaceGoalNudge(
            message: message,
            detail: individuallyTight ? "あと\(mostUrgent.needed)回・残りチャンス\(mostUrgent.chances)回" : nil,
            highlightedGoalID: mostUrgent.goal.id,
            highlightedGoalKind: mostUrgent.goal.kind,
            remainingNeeded: mostUrgent.needed,
            availableChances: mostUrgent.chances,
            isCombinedTightness: !individuallyTight
        )
    }

    func goalStatuses(
        month: Date,
        now: Date,
        items: [CalendarItemSnapshot],
        goals: [MarginGoalSnapshot],
        baseRules: [BaseAvailabilityRule]
    ) -> [WhitespaceGoalStatus] {
        guard let monthInterval = calendar.dateInterval(of: .month, for: month) else { return [] }
        let active = activeGoals(goals, month: month)
        guard !active.isEmpty else { return [] }
        let free = freeIntervals(in: monthInterval, now: now, items: items, baseRules: baseRules)
        return active.map { goal in
            let achieved = goal.achievedCount(in: monthInterval, items: items, calendar: calendar)
            let minutes = goal.effectiveDurationMinutes
            let chances = free.reduce(0) { $0 + Int($1.duration / 60) / minutes }
            var suggestions: [DateInterval] = []
            var suggestedDays: Set<Date> = []
            if achieved < goal.targetCount {
                for interval in free where interval.duration >= Double(minutes) * 60 {
                    guard suggestedDays.insert(calendar.startOfDay(for: interval.start)).inserted else { continue }
                    suggestions.append(DateInterval(start: interval.start, duration: Double(minutes) * 60))
                    if suggestions.count == 3 { break }
                }
            }
            return WhitespaceGoalStatus(goal: goal, achieved: achieved, chances: chances, suggestions: suggestions)
        }
    }

    private func activeGoals(_ goals: [MarginGoalSnapshot], month: Date) -> [MarginGoalSnapshot] {
        let key = MonthKey(date: month, calendar: calendar)
        return goals.filter { $0.year == key.year && $0.month == key.month && $0.isEnabled && $0.targetCount > 0 }
    }

    private func freeIntervals(
        in month: DateInterval, now: Date, items: [CalendarItemSnapshot], baseRules: [BaseAvailabilityRule]
    ) -> [DateInterval] {
        guard now < month.end else { return [] }
        let occupied = items.filter { $0.countsAgainstWhitespace || $0.kind == .margin }.map(\.occupiedInterval)
        var free: [DateInterval] = []
        let start = max(month.start, now)
        var day = calendar.startOfDay(for: start).addingDays(-1, calendar: calendar)
        while day < month.end {
            free += DayFreeSlot.freeIntervals(
                on: day, occupied: occupied, baseRules: baseRules,
                notBefore: start, calendar: calendar, workDays: workDays, sleepSchedule: sleepSchedule
            ).compactMap { interval in
                let end = min(interval.end, month.end)
                return interval.start < end ? DateInterval(start: interval.start, end: end) : nil
            }
            day = day.addingDays(1, calendar: calendar)
        }
        return free
    }

    private func fitsTogether(_ demands: [Demand], multiplier: Double, capacities: [Int]) -> Bool {
        var free = capacities
        var totalNeeded = 0
        var packedSlots = 0
        for demand in demands.sorted(by: { $0.duration > $1.duration }) {
            totalNeeded += demand.needed
            let requiredSlots = Int(Double(totalNeeded) * multiplier) + 1
            for _ in packedSlots..<requiredSlots {
                guard let best = free.indices.filter({ free[$0] >= demand.duration }).min(by: { free[$0] < free[$1] }) else {
                    return false
                }
                free[best] -= demand.duration
            }
            packedSlots = requiredSlots
        }
        return true
    }
}

extension MarginGoalSnapshot {
    func achievedCount(in month: DateInterval, items: [CalendarItemSnapshot], calendar: Calendar) -> Int {
        let monthItems = items.filter { $0.startDate >= month.start && $0.startDate < month.end }
        switch kind {
        case .importantPeople:
            return monthItems.filter { ($0.kind != .confirmed || $0.countsAgainstWhitespace) && $0.isImportantTime }.count
        case .freeEvening:
            let engine = FreeEveningEngine(calendar: calendar)
            let byDay = Dictionary(grouping: monthItems) { calendar.startOfDay(for: $0.startDate) }
            var day = month.start
            var total = 0.0
            while day < month.end {
                total += engine.value(for: day, items: byDay[day] ?? [])
                day = day.addingDays(1, calendar: calendar)
            }
            return Int(total.rounded(.down))
        default:
            return monthItems.filter(matches).count
        }
    }
}
