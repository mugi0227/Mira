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
    let highlightedGoalKind: MarginKind
    let remainingNeeded: Int
    let availableChances: Int
    let isCombinedTightness: Bool
}

struct WhitespaceGoalNudgeEvaluator: Sendable {
    var calendar: Calendar = .mira
    var workDays = WorkDayResolver()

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

        let key = MonthKey(date: month, calendar: calendar)
        let monthItems = items.filter { $0.startDate >= interval.start && $0.startDate < interval.end }
        let remaining = goals.compactMap { goal -> (goal: MarginGoalSnapshot, needed: Int)? in
            guard goal.year == key.year, goal.month == key.month, goal.isEnabled, goal.targetCount > 0 else { return nil }
            let needed = goal.targetCount - goal.achievedCount(in: interval, items: monthItems, calendar: calendar)
            return needed > 0 ? (goal, needed) : nil
        }
        guard !remaining.isEmpty else { return nil }

        let occupied = items.filter { $0.countsAgainstWhitespace || $0.kind == .margin }.map(\.occupiedInterval)
        var capacities: [Int] = []
        var day = max(interval.start, calendar.startOfDay(for: now))
        while day < interval.end {
            capacities += DayFreeSlot.freeMinutes(
                on: day, occupied: occupied, baseRules: baseRules,
                notBefore: now, calendar: calendar, workDays: workDays
            )
            day = day.addingDays(1, calendar: calendar)
        }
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
            highlightedGoalKind: mostUrgent.goal.kind,
            remainingNeeded: mostUrgent.needed,
            availableChances: mostUrgent.chances,
            isCombinedTightness: !individuallyTight
        )
    }

    private func fitsTogether(_ demands: [Demand], multiplier: Double, capacities: [Int]) -> Bool {
        var free = capacities
        for demand in demands.sorted(by: { $0.duration > $1.duration }) {
            let slots = Int(Double(demand.needed) * multiplier) + 1
            for _ in 0..<slots {
                guard let best = free.indices.filter({ free[$0] >= demand.duration }).min(by: { free[$0] < free[$1] }) else {
                    return false
                }
                free[best] -= demand.duration
            }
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
