import Foundation

struct CalendarTentativeEntry: Identifiable {
    enum Source: Hashable, Identifiable {
        case adjustment(UUID)
        case invitation(UUID)

        var id: Self { self }

        var label: String {
            switch self {
            case .adjustment: "仮押さえ候補"
            case .invitation: "検討中の誘い"
            }
        }
    }

    let id: UUID
    let source: Source
    let title: String
    let startDate: Date
    let deadline: Date?

    func isOverdue(at referenceDate: Date) -> Bool {
        deadline.map { $0 < referenceDate } ?? false
    }
}

extension MiraStore {
    var calendarTentativesByDay: [Date: [CalendarTentativeEntry]] {
        let entries = adjustments
            .filter { $0.status == .draft || $0.status == .waiting }
            .flatMap {
                calendarTentatives(for: $0.candidates, source: .adjustment($0.id), title: $0.title, deadline: $0.responseDeadline)
            }
        let invitations = pendingInvitations
            .filter { $0.status == .considering }
            .flatMap {
                calendarTentatives(for: $0.candidates, source: .invitation($0.id), title: $0.title, deadline: $0.replyDeadline)
            }
        return Dictionary(grouping: (entries + invitations).sorted { $0.startDate < $1.startDate }) {
            Calendar.mira.startOfDay(for: $0.startDate)
        }
    }

    private func calendarTentatives(
        for candidates: [CandidateSlotSnapshot],
        source: CalendarTentativeEntry.Source,
        title: String,
        deadline: Date?
    ) -> [CalendarTentativeEntry] {
        candidates.filter { $0.status == .held }.map {
            CalendarTentativeEntry(id: $0.id, source: source, title: title, startDate: $0.startDate, deadline: deadline)
        }
    }
}
