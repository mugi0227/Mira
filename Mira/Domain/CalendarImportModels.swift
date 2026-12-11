import Foundation

/// How an imported item maps onto Mira's calendar model.
enum ImportCandidateKind: Hashable, Sendable {
    case event
    case memo
    case margin(MarginKind)
    case birthday

    var title: String {
        switch self {
        case .event: "予定"
        case .memo: "メモ"
        case .margin(let kind): "余白・\(kind.canonicalKind.shortTitle)"
        case .birthday: "誕生日"
        }
    }

    var symbolName: String {
        switch self {
        case .event: "calendar"
        case .memo: "note.text"
        case .margin(let kind): kind.canonicalKind.symbolName
        case .birthday: "gift.fill"
        }
    }

    var calendarItemKind: CalendarItemKind {
        switch self {
        case .event, .memo: .confirmed
        case .margin: .margin
        case .birthday: .birthday
        }
    }

    var marginKind: MarginKind? {
        if case .margin(let kind) = self { return kind.canonicalKind }
        return nil
    }

    var occupiesTime: Bool {
        self == .event
    }
}

/// One plan read off a screenshot, waiting for the person to keep or drop it.
struct ImportCandidate: Identifiable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var kind: ImportCandidateKind = .event
    var isImportantTime: Bool = false
    var colorTag: EventColorTag?
    var confidence: Double
    var sourceIndex: Int
    var isSelected = true
    var duplicateOf: String?

    /// Low confidence or odd shapes are flagged rather than silently trusted.
    var needsReview: Bool {
        confidence < 0.7 || title.count <= 1 || end <= start
    }
}

/// The JSON shape Gemini is asked to return.
struct ExtractedCalendarPage: Codable, Sendable {
    struct Event: Codable, Sendable {
        var title: String
        var date: String
        var endDate: String?
        var startTime: String?
        var endTime: String?
        var allDay: Bool
        var kind: String?
        var occupiesTime: Bool?
        var marginKind: String?
        var isImportantTime: Bool?
        var confidence: Double?
    }

    var events: [Event]
}

enum ImportCandidateBuilder {
    /// Turns extracted text fields into dated candidates on Mira's calendar.
    static func candidates(from page: ExtractedCalendarPage, sourceIndex: Int, calendar: Calendar = .mira) -> [ImportCandidate] {
        let day = DateFormatter.mira("yyyy-MM-dd", locale: Locale(identifier: "en_US_POSIX"), calendar: calendar)
        return page.events.compactMap { event in
            let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, let date = day.date(from: event.date.trimmingCharacters(in: .whitespaces)) else { return nil }
            let lastDay = event.endDate.flatMap { day.date(from: $0.trimmingCharacters(in: .whitespaces)) }
            let candidateKind = resolveKind(
                rawKind: event.kind,
                rawMarginKind: event.marginKind,
                occupiesTime: event.occupiesTime
            )
            let start: Date
            let end: Date
            let isAllDay: Bool
            if candidateKind == .birthday {
                start = calendar.startOfDay(for: date)
                end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
                isAllDay = true
            } else {
                let startTime = event.startTime.flatMap(minutes(from:))
                if !event.allDay, let startTime {
                    guard let value = time(startTime, on: date, calendar: calendar) else { return nil }
                    start = value
                    if let endTime = event.endTime.flatMap(minutes(from:)) {
                        let endDay = lastDay ?? date
                        let isOvernight = calendar.isDate(endDay, inSameDayAs: date) && endTime <= startTime
                        let resolvedEndDay = isOvernight ? endDay.addingDays(1, calendar: calendar) : endDay
                        guard let value = time(endTime, on: resolvedEndDay, calendar: calendar) else { return nil }
                        end = value
                    } else {
                        end = start.addingTimeInterval(3600)
                    }
                    isAllDay = false
                } else {
                    start = calendar.startOfDay(for: date)
                    let finalDay = max(lastDay ?? date, date)
                    end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: finalDay)) ?? start.addingTimeInterval(86_400)
                    isAllDay = true
                }
            }
            return ImportCandidate(
                title: title,
                start: start,
                end: end,
                isAllDay: isAllDay,
                kind: candidateKind,
                isImportantTime: candidateKind == .event && (event.isImportantTime == true),
                colorTag: nil,
                confidence: min(max(event.confidence ?? 0.8, 0), 1),
                sourceIndex: sourceIndex
            )
        }
    }

    private static func resolveKind(rawKind: String?, rawMarginKind: String?, occupiesTime: Bool?) -> ImportCandidateKind {
        let normalizedKind = rawKind?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalizedKind {
        case "memo":
            return .memo
        case "margin":
            let parsed = rawMarginKind
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap(MarginKind.init(rawValue:))?
                .canonicalKind
            return .margin(parsed ?? .custom)
        case "birthday":
            return .birthday
        case "event", nil, "":
            return occupiesTime == false ? .memo : .event
        default:
            return occupiesTime == false ? .memo : .event
        }
    }

    private static func time(_ minutes: Int, on date: Date, calendar: Calendar) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = minutes / 60
        components.minute = minutes % 60
        return calendar.date(from: components)
    }

    /// "9:00", "09:00", "9時" → minutes after midnight.
    static func minutes(from text: String) -> Int? {
        let cleaned = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "時", with: ":")
            .replacingOccurrences(of: "分", with: "")
            .replacingOccurrences(of: "：", with: ":")
        guard !cleaned.isEmpty else { return nil }
        let parts = cleaned.split(separator: ":", omittingEmptySubsequences: false)
        guard let hour = Int(parts[0]), (0...24).contains(hour) else { return nil }
        let minute = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        guard (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    /// Same day and a matching title (either contains the other) counts as
    /// already in the calendar; overlapping screenshots also repeat plans.
    static func markDuplicates(_ candidates: [ImportCandidate], existing: [CalendarItemSnapshot]) -> [ImportCandidate] {
        var seen: [(Date, String)] = []
        return candidates.map { candidate in
            var value = candidate
            let calendar = Calendar.mira
            let key = normalized(candidate.title)
            if let match = existing.first(where: {
                calendar.isDate($0.startDate, inSameDayAs: candidate.start) && similar(normalized($0.title), key)
            }) {
                value.duplicateOf = match.title
                value.isSelected = false
            } else if seen.contains(where: { calendar.isDate($0.0, inSameDayAs: candidate.start) && similar($0.1, key) }) {
                value.duplicateOf = candidate.title
                value.isSelected = false
            }
            seen.append((candidate.start, key))
            return value
        }
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace && $0 != "…" && $0 != "." }
    }

    private static func similar(_ lhs: String, _ rhs: String) -> Bool {
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        return lhs == rhs || lhs.contains(rhs) || rhs.contains(lhs)
    }
}
