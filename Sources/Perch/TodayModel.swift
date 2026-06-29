import Foundation
import EventKit
import Combine
import os

private let log = Logger(subsystem: "com.perch.app", category: "Today")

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
    /// Raw fetched items across the visible window (yesterday … +2 days); the displayed
    /// `events` are derived from these for `selectedDate`, so tapping a day re-filters
    /// without a re-fetch.
    @Published private(set) var allEvents: [TodayEvent] = []
    @Published private(set) var allReminders: [TodayEvent] = []
    /// The day the column is showing — defaults to today, set by tapping the week strip.
    @Published var selectedDate: Date
    @Published private(set) var accessDenied = false
    /// Calendars + reminder lists available to the enabled-calendars picker.
    @Published private(set) var calendars: [CalendarInfo] = []

    /// Items to display: the selected day's events + reminders, filtered & sorted.
    /// A generous cap; each view prefixes to what it can show (home 3, tab 5).
    var events: [TodayEvent] {
        Self.dayPlan(events: allEvents, reminders: allReminders,
                     day: selectedDate, now: Date(), filters: currentFilters, limit: 8)
    }

    private let store: EKEventStore
    private let settings: AppSettings
    private var refreshTask: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()

    init(store: EKEventStore = EKEventStore(), settings: AppSettings? = nil) {
        self.store = store
        self.settings = settings ?? .shared
        self.selectedDate = Calendar.current.startOfDay(for: Date())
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
    /// Select a day to show (clamped to the day's start). Cheap — re-derives `events`
    /// from the already-fetched window, no I/O.
    func select(_ date: Date) {
        selectedDate = Calendar.current.startOfDay(for: date)
    }

    /// Does `day` have any (calendar-filtered) event or reminder? Drives the month
    /// grid's event dots. Cheap scan over the already-fetched window.
    func hasItems(on day: Date) -> Bool {
        let cal = Calendar.current
        let f = currentFilters
        func ok(_ e: TodayEvent) -> Bool {
            (f.enabledCalendars.isEmpty || f.enabledCalendars.contains(e.calendarID))
                && cal.isDate(e.start, inSameDayAs: day)
        }
        if allEvents.contains(where: ok) { return true }
        return f.remindersEnabled && allReminders.contains { ok($0) && (!f.hideCompletedReminders || !$0.completed) }
    }

    func refresh() async {
        let calOK = await requestCalendarAccess()
        guard calOK else {
            log.warning("Calendar access denied — clearing events")
            accessDenied = true; allEvents = []; allReminders = []; calendars = []; return
        }
        accessDenied = false

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        // ±40 days so the Today tab's MONTH grid (this month ± a month of navigation)
        // has data for its event dots, plus the home strip + drill-down.
        let windowStart = cal.date(byAdding: .day, value: -40, to: today) ?? today
        let windowEnd = cal.date(byAdding: .day, value: 40, to: today) ?? today

        // Events across the visible strip (yesterday … +2 days); per-day filtering and
        // the "ended" rule are applied in `dayPlan` for `selectedDate`.
        let evPredicate = store.predicateForEvents(withStart: windowStart, end: windowEnd, calendars: nil)
        let fetchedEvents = store.events(matching: evPredicate).map(Self.event(from:))

        var fetchedReminders: [TodayEvent] = []
        if settings.remindersEnabled, await requestReminderAccess() {
            fetchedReminders = await fetchReminders(endOfWindow: windowEnd)
        }

        if Task.isCancelled { return }
        // Keep the selection valid across a midnight rollover / first load.
        if selectedDate < windowStart || selectedDate >= windowEnd { selectedDate = today }
        allEvents = fetchedEvents
        allReminders = fetchedReminders
        calendars = loadCalendars()
    }

    private func fetchReminders(endOfWindow: Date) async -> [TodayEvent] {
        // Incomplete reminders due any time up to the window end (includes overdue).
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: endOfWindow, calendars: nil)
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

    /// Like `plan`, but for an arbitrary `day` selected from the week strip: keep only
    /// items occurring on `day`, and apply the "already ended → gone" rule ONLY when
    /// `day` is today (a past/future day shows its whole agenda).
    nonisolated static func dayPlan(events: [TodayEvent], reminders: [TodayEvent],
                                    day: Date, now: Date, filters: Filters, limit: Int = 4) -> [TodayEvent] {
        let cal = Calendar.current
        let isToday = cal.isDate(day, inSameDayAs: now)
        func onDay(_ e: TodayEvent) -> Bool {
            if e.isAllDay { return cal.isDate(e.start, inSameDayAs: day) || (e.start <= day && e.end > day) }
            return cal.isDate(e.start, inSameDayAs: day)
        }
        func calendarOK(_ e: TodayEvent) -> Bool {
            filters.enabledCalendars.isEmpty || filters.enabledCalendars.contains(e.calendarID)
        }
        let ev = events.filter {
            onDay($0) && calendarOK($0)
                && (!filters.hideAllDayEvents || !$0.isAllDay)
                && (!isToday || $0.isAllDay || $0.end > now)
        }
        let rem = filters.remindersEnabled
            ? reminders.filter { onDay($0) && calendarOK($0) && (!filters.hideCompletedReminders || !$0.completed) }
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
