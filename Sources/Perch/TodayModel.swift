import Foundation
import EventKit
import Combine

/// One calendar item — a timed event OR a reminder — flattened from EventKit into a
/// value type the views and the pure layout statics can reason about without an
/// EKEventStore in scope (so the row/countdown/plan logic is unit-testable with fixed
/// Dates).
struct TodayEvent: Equatable, Identifiable {
    enum Kind: Equatable { case event, reminder }

    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    var kind: Kind = .event
    var completed: Bool = false
    /// Owning calendar / reminder-list identifier — used by the enabled-calendars filter.
    var calendarID: String = ""
}

/// A selectable calendar (or reminder list) for the Settings enabled-calendars picker.
struct CalendarInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let colorHex: String
}

/// "Today" peek: the rest of today's calendar events and (optionally) reminders due
/// today. Fetch is the only I/O; which rows show and how they're filtered is pulled
/// into pure statics (`plan`, `countdown`) so it's unit-testable with fixed Dates.
///
/// Refresh is driven proactively by `IslandState` (on launch, on a timer, and on
/// settings changes) AND by EventKit's store-changed notification — so the dashboard
/// calendar column has data without the user ever opening the Today tab.
@MainActor
final class TodayModel: ObservableObject {
    @Published private(set) var events: [TodayEvent] = []
    @Published private(set) var accessDenied = false
    /// Calendars + reminder lists available to the enabled-calendars picker.
    @Published private(set) var calendars: [CalendarInfo] = []

    private let store: EKEventStore
    private let settings: AppSettings
    private var refreshTask: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()

    init(store: EKEventStore = EKEventStore(), settings: AppSettings? = nil) {
        self.store = store
        self.settings = settings ?? .shared
        // EventKit fires this when any calendar/reminder changes (incl. external edits).
        NotificationCenter.default.publisher(for: .EKEventStoreChanged)
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &bag)
    }

    /// Coalesced refresh — cancels any in-flight fetch so rapid triggers (settings
    /// flips, store-changed bursts) collapse into one.
    func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in await self?.refresh() }
    }

    // MARK: - Filters (pure, testable)

    struct Filters: Equatable {
        var enabledCalendars: Set<String> = []   // empty == all calendars
        var hideAllDayEvents = false
        var remindersEnabled = true
        var hideCompletedReminders = true
    }

    private var currentFilters: Filters {
        Filters(enabledCalendars: settings.enabledCalendars,
                hideAllDayEvents: settings.hideAllDayEvents,
                remindersEnabled: settings.remindersEnabled,
                hideCompletedReminders: settings.hideCompletedReminders)
    }

    // MARK: - Fetch

    /// Request access (Calendar always; Reminders only when enabled, so we don't prompt
    /// for a permission the user turned off), load the rest of today, apply the filters,
    /// and publish. Denied Calendar access flips a flag the view turns into a hint.
    func refresh() async {
        let calOK = await requestCalendarAccess()
        guard calOK else { accessDenied = true; events = []; calendars = []; return }
        accessDenied = false

        let now = Date()
        let endOfDay = Calendar.current.startOfDay(for: now).addingTimeInterval(24 * 60 * 60)
        guard endOfDay > now else { events = []; return }

        // Events: now → end of day, every calendar (calendar filtering is applied in plan).
        let evPredicate = store.predicateForEvents(withStart: now, end: endOfDay, calendars: nil)
        let rawEvents = store.events(matching: evPredicate).map(Self.event(from:))

        // Reminders: only when enabled, and only if access is granted.
        var rawReminders: [TodayEvent] = []
        if settings.remindersEnabled, await requestReminderAccess() {
            rawReminders = await fetchReminders(endOfDay: endOfDay)
        }

        if Task.isCancelled { return }
        calendars = loadCalendars()
        events = Self.plan(events: rawEvents, reminders: rawReminders,
                           now: now, filters: currentFilters)
    }

    private func fetchReminders(endOfDay: Date) async -> [TodayEvent] {
        // Incomplete reminders due any time up to end of today (includes overdue).
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: endOfDay, calendars: nil)
        let reminders: [EKReminder] = await withCheckedContinuation { cont in
            store.fetchReminders(matching: predicate) { cont.resume(returning: $0 ?? []) }
        }
        return reminders.compactMap(Self.reminder(from:))
    }

    private func loadCalendars() -> [CalendarInfo] {
        let event = store.calendars(for: .event)
        let reminder = settings.remindersEnabled ? store.calendars(for: .reminder) : []
        // De-dupe by identifier (an account can expose one list in both scopes).
        var seen = Set<String>()
        return (event + reminder).compactMap { cal in
            guard seen.insert(cal.calendarIdentifier).inserted else { return nil }
            return CalendarInfo(id: cal.calendarIdentifier,
                                title: cal.title,
                                colorHex: Self.hex(cal.cgColor))
        }
    }

    // MARK: - Access

    private func requestCalendarAccess() async -> Bool {
        await withCheckedContinuation { cont in
            store.requestFullAccessToEvents { granted, _ in cont.resume(returning: granted) }
        }
    }

    private func requestReminderAccess() async -> Bool {
        await withCheckedContinuation { cont in
            store.requestFullAccessToReminders { granted, _ in cont.resume(returning: granted) }
        }
    }

    // MARK: - EventKit → value type

    private static func event(from ek: EKEvent) -> TodayEvent {
        let id = ek.eventIdentifier ?? "\(ek.title ?? "")-\(ek.startDate?.timeIntervalSince1970 ?? 0)"
        return TodayEvent(
            id: id,
            title: ek.title ?? "(No title)",
            start: ek.startDate ?? Date.distantPast,
            end: ek.endDate ?? ek.startDate ?? Date.distantFuture,
            isAllDay: ek.isAllDay,
            kind: .event,
            completed: false,
            calendarID: ek.calendar?.calendarIdentifier ?? ""
        )
    }

    /// A reminder flattens to its due date. No due time → treated as an all-day item so
    /// it floats to the top of the list rather than sorting at the epoch.
    private static func reminder(from ek: EKReminder) -> TodayEvent? {
        let due = ek.dueDateComponents?.date
        let allDay = ek.dueDateComponents?.hour == nil
        return TodayEvent(
            id: ek.calendarItemIdentifier,
            title: ek.title ?? "(No title)",
            start: due ?? Date.distantPast,
            end: due ?? Date.distantFuture,
            isAllDay: allDay,
            kind: .reminder,
            completed: ek.isCompleted,
            calendarID: ek.calendar?.calendarIdentifier ?? ""
        )
    }

    /// CGColor → "#RRGGBB" for the picker swatch. Falls back to a neutral grey.
    nonisolated private static func hex(_ color: CGColor?) -> String {
        guard let c = color?.components, c.count >= 3 else { return "#8E8E93" }
        let r = Int((c[0] * 255).rounded()), g = Int((c[1] * 255).rounded()), b = Int((c[2] * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    // MARK: - Pure layout (unit-tested with fixed Dates)

    /// The final list: filter events (by enabled calendars, all-day, ended) and
    /// reminders (enabled, completed), merge, float all-day/undated to the top, order
    /// by start, cap at `limit`. Pure (and `nonisolated`) so the view and tests share it.
    nonisolated static func plan(events: [TodayEvent], reminders: [TodayEvent],
                                 now: Date, filters: Filters, limit: Int = 4) -> [TodayEvent] {
        func calendarOK(_ e: TodayEvent) -> Bool {
            filters.enabledCalendars.isEmpty || filters.enabledCalendars.contains(e.calendarID)
        }
        let ev = events.filter {
            calendarOK($0)
                && (!filters.hideAllDayEvents || !$0.isAllDay)
                && ($0.isAllDay || $0.end > now)        // ended (non-all-day) → gone
        }
        let rem = filters.remindersEnabled
            ? reminders.filter { calendarOK($0) && (!filters.hideCompletedReminders || !$0.completed) }
            : []
        return (ev + rem)
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                return lhs.id < rhs.id
            }
            .prefix(limit)
            .map { $0 }
    }

    /// Back-compat thin wrapper (events-only, no extra filters) kept for existing
    /// callers/tests. New code should use `plan(...)`.
    nonisolated static func rows(for events: [TodayEvent], now: Date, limit: Int = 4) -> [TodayEvent] {
        plan(events: events, reminders: [], now: now, filters: Filters(), limit: limit)
    }

    /// Trailing pill text relative to `now`:
    /// - completed reminder    → "done"
    /// - all-day / undated     → "all-day"
    /// - reminder past due     → "overdue"
    /// - not started yet       → "in 25m" / "in 2h"
    /// - event in progress     → "now · 40m left"
    nonisolated static func countdown(for event: TodayEvent, from now: Date) -> String {
        if event.kind == .reminder && event.completed { return "done" }
        if event.isAllDay { return "all-day" }

        if now < event.start {
            let magnitude = relative(seconds: event.start.timeIntervalSince(now))
            return magnitude == "now" ? "now" : "in " + magnitude
        }

        if event.kind == .reminder { return "overdue" }

        let secondsLeft = max(0, event.end.timeIntervalSince(now))
        let minutesLeft = Int(ceil(secondsLeft / 60))
        return "now · \(minutesLeft)m left"
    }

    private nonisolated static func relative(seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes >= 60 { return "\(minutes / 60)h" }
        if minutes >= 1 { return "\(minutes)m" }
        return "now"
    }
}
