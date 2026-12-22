import Foundation

extension CandidateSlotSnapshot {
    /// Whether two held dates compete for the same time. Slots without an exact
    /// time compete with the whole time band. Touching ends do not compete.
    func contends(with other: CandidateSlotSnapshot, calendar: Calendar = .mira) -> Bool {
        // Real overlap counts even when one side started the day before.
        if startDate < other.endDate && other.startDate < endDate { return true }
        guard calendar.isDate(startDate, inSameDayAs: other.startDate) else { return false }
        guard exactTimeKnown == false || other.exactTimeKnown == false else { return false }
        return displayTimeBand == .allDay || other.displayTimeBand == .allDay || displayTimeBand == other.displayTimeBand
    }

    /// Whether a decided event really uses this date. Narrower than `contends`:
    /// a short errand elsewhere in the same band must not take a date away.
    func isTaken(by event: CalendarItemSnapshot, calendar: Calendar = .mira) -> Bool {
        guard event.countsAgainstWhitespace else { return false }
        let occupied = event.occupiedInterval
        if occupied.start < endDate && startDate < occupied.end { return true }
        return exactTimeKnown == false && !event.exactTimeKnown
            && calendar.isDate(startDate, inSameDayAs: event.startDate)
            && event.schedulingTimeBand == displayTimeBand
    }
}

/// One date held by an open adjustment or by an invitation still being considered.
struct HeldSlot: Identifiable, Hashable, Sendable {
    let ownerID: UUID
    let ownerTitle: String
    let isInvitation: Bool
    let caseID: UUID?
    let candidate: CandidateSlotSnapshot

    var id: UUID { candidate.id }

    /// Stands in for the held date wherever free time is measured, so a date
    /// already offered to someone is never handed out as open. The title is
    /// neutral because shared views may show it.
    var blockingItem: CalendarItemSnapshot {
        CalendarItemSnapshot(
            id: candidate.id,
            title: "調整中",
            startDate: candidate.startDate,
            endDate: candidate.endDate,
            isAllDay: candidate.displayTimeBand == .allDay,
            kind: .confirmed,
            marginKind: nil,
            loadClass: .normal,
            loadReason: "仮押さえ中",
            bufferBeforeMinutes: 0,
            bufferAfterMinutes: 0,
            isImportantTime: false,
            sourceID: nil,
            schedulingTimeBand: candidate.displayTimeBand,
            durationBucket: candidate.displayDuration,
            exactTimeKnown: candidate.exactTimeKnown ?? true,
            occupiesTime: true
        )
    }
}

/// A stretch of one day that two or more open plans are holding at once.
struct ContestedHold: Identifiable, Sendable {
    let slots: [HeldSlot]

    var id: UUID { slots[0].id }
    var startDate: Date { slots[0].candidate.startDate }
    var band: SchedulingTimeBand { slots[0].candidate.displayTimeBand }

    /// One entry per plan, even when a plan holds two overlapping times.
    var owners: [HeldSlot] {
        var seen: Set<UUID> = []
        return slots.filter { seen.insert($0.ownerID).inserted }
    }
}

struct ContestedHoldEngine: Sendable {
    private let calendar: Calendar

    init(calendar: Calendar = .mira) {
        self.calendar = calendar
    }

    func contests(in slots: [HeldSlot]) -> [ContestedHold] {
        let ordered = slots.filter { $0.candidate.status == .held }.sorted {
            $0.candidate.startDate == $1.candidate.startDate
                ? $0.ownerTitle < $1.ownerTitle
                : $0.candidate.startDate < $1.candidate.startDate
        }
        var groups: [[HeldSlot]] = []
        for slot in ordered {
            var merged: [HeldSlot] = []
            var untouched: [[HeldSlot]] = []
            for group in groups {
                let touches = group.contains {
                    $0.ownerID != slot.ownerID && $0.candidate.contends(with: slot.candidate, calendar: calendar)
                }
                if touches { merged += group } else { untouched.append(group) }
            }
            groups = untouched + [merged + [slot]]
        }
        return groups
            .map(ContestedHold.init(slots:))
            .filter { $0.owners.count > 1 }
            .sorted { $0.startDate < $1.startDate }
    }
}

enum HoldDeadline {
    /// A first guess the person can change: three days to answer, but always
    /// before the earliest offered day. nil when there is no evening left to wait.
    static func suggested(for candidates: [CandidateSlotSnapshot], now: Date, calendar: Calendar = .mira) -> Date? {
        guard let first = candidates.filter({ $0.status == .held }).map(\.startDate).min() else { return nil }
        let threeDays = now.addingDays(3, calendar: calendar).setting(hour: 20, calendar: calendar)
        let dayBefore = first.addingDays(-1, calendar: calendar).setting(hour: 20, calendar: calendar)
        let deadline = min(threeDays, dayBefore)
        return deadline > now ? deadline : nil
    }
}

enum HoldMessage {
    static func lines(_ candidates: [CandidateSlotSnapshot]) -> String {
        let dayFormatter = DateFormatter.mira("M/d（E）")
        let timeFormatter = DateFormatter.mira("H:mm")
        return candidates.sorted { $0.startDate < $1.startDate }.map { candidate in
            let day = dayFormatter.string(from: candidate.startDate)
            if candidate.exactTimeKnown == false { return "・\(day) \(candidate.displayTimeBand.title)あたり" }
            if candidate.timeOfDay == .allDay { return "・\(day) 終日" }
            return "・\(day) \(timeFormatter.string(from: candidate.startDate))〜"
        }.joined(separator: "\n")
    }

    /// The text to send next. `sent` is what the other person last received, so
    /// a date they were offered is always withdrawn until a follow-up is sent.
    @MainActor
    static func next(
        title: String,
        candidates: [CandidateSlotSnapshot],
        sent: [CandidateSlotSnapshot],
        now: Date
    ) -> String {
        // Compare what the text tells the other person. A new length, or settling
        // "evening" on 19:00, must not read as withdrawing and re-offering a date.
        func keeps(_ offer: CandidateSlotSnapshot, with slot: CandidateSlotSnapshot) -> Bool {
            if lines([offer]) == lines([slot]) { return true }
            guard Calendar.mira.isDate(offer.startDate, inSameDayAs: slot.startDate) else { return false }
            if offer.exactTimeKnown != false {
                // An offered time only survives a looser date that really holds it.
                return slot.exactTimeKnown == false
                    && slot.startDate <= offer.startDate && offer.startDate < slot.endDate
            }
            // Settled times are filed under 朝/昼/夜, so 午後 → 14:00 is matched by hour.
            let band = offer.displayTimeBand
            let hour = Calendar.mira.component(.hour, from: slot.startDate)
            return band == slot.displayTimeBand || (slot.exactTimeKnown != false
                && (band.representativeStartHour..<band.representativeEndHour).contains(hour))
        }
        let held = candidates.filter { $0.status == .held }
        let taken = sent.filter { offer in offer.endDate > now && !held.contains { keeps(offer, with: $0) } }
        if !taken.isEmpty {
            return replacement(title: title, taken: taken,
                added: held.filter { slot in !sent.contains { keeps($0, with: slot) } },
                remaining: held.filter { slot in sent.contains { keeps($0, with: slot) } })
        }
        return held.isEmpty ? "候補日はこれから探します。" : DemoSeeder.message(title: title, candidates: held)
    }

    /// Follow-up for someone who already received the original dates. It never
    /// says what took the date.
    static func replacement(
        title: String,
        taken: [CandidateSlotSnapshot],
        added: [CandidateSlotSnapshot],
        remaining: [CandidateSlotSnapshot]
    ) -> String {
        var parts = ["ごめん、先に送った候補のうち、この日が難しくなりました。\n\(lines(taken))"]
        if !added.isEmpty { parts.append("代わりに、この日はどうですか？\n\(lines(added))") }
        if !remaining.isEmpty { parts.append("この日はそのまま空けています。\n\(lines(remaining))") }
        parts.append(added.isEmpty && remaining.isEmpty
            ? "\(title)の日は、あらためて相談させてください。"
            : "\(title)に都合よさそうな日を教えてください。")
        return parts.joined(separator: "\n\n")
    }
}
