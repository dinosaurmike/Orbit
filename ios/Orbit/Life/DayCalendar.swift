import EventKit
import Foundation

/// Today's events from the calendars on this iPhone, read here with your permission. For the morning
/// rundown, for conversation, and for a heads-up ring before each event.
final class DayCalendar {
    struct Event: Equatable { var id: String; var title: String; var start: Date; var end: Date; var allDay: Bool }

    private let settings: Settings
    private let store = EKEventStore()

    init(settings: Settings) { self.settings = settings }

    var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    var refused: Bool { [.denied, .restricted, .writeOnly].contains(EKEventStore.authorizationStatus(for: .event)) }

    /// Asked only when you switch the calendar on.
    func askPermission() async -> Bool { (try? await store.requestFullAccessToEvents()) ?? false }

    /// All-day ones first; nothing if it's off or not allowed.
    func today() -> [Event] {
        guard settings.calendarOn, allowed else { return [] }
        let start = Calendar.current.startOfDay(for: .now)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { $0.status != .canceled }
            .map { e in
                let title = (e.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return Event(id: (e.eventIdentifier ?? title) + "\(e.startDate.timeIntervalSince1970)", title: title.isEmpty ? "(no title)" : title,
                             start: e.startDate, end: e.endDate, allDay: e.isAllDay)
            }
            .sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }

    func describeToday() -> [String] {
        today().map { $0.allDay ? "All day: \($0.title)" : "\(Day.clock($0.start))–\(Day.clock($0.end)): \($0.title)" }
    }
}
