import Foundation

struct DeviceEventReference: Codable, Hashable, Sendable {
    var eventID: String
    var calendarID: String
    var occurrenceStart: Date
    var isRecurring: Bool
    var modifiedAt: Date?
    /// Holidays, birthdays and subscribed feeds tell you about a day; they are not the person's own plans.
    /// nil means an earlier version stored the event without looking at its calendar.
    var isInformational: Bool? = nil

    var key: String {
        let occurrence = isRecurring ? "|\(occurrenceStart.timeIntervalSince1970)" : ""
        return "\(calendarID)|\(eventID)\(occurrence)"
    }
}

struct DeviceCalendarOption: Identifiable, Sendable {
    var id: String
    var title: String
    var canWrite: Bool
}

struct DeviceCalendarEvent: Sendable {
    var reference: DeviceEventReference
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var localID: UUID?
}
