import Foundation
import EventKit

/// One calendar event, flattened from EventKit into a value type the views and the
/// pure layout statics can reason about without an EKEventStore in scope (so the
/// row/countdown logic is unit-testable with fixed Dates).
struct TodayEvent: Equatable, Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
}

/// "Today" peek: the rest of today's calendar events. Access is requested lazily on
/// the first `refresh()` so we don't prompt for Calendar until the user actually
/// opens the module. The display logic (which rows, what countdown) is pulled out
/// into pure statics — `refresh()` only does the EventKit I/O and maps the results.
@MainActor
final class TodayModel: ObservableObject {
    @Published private(set) var events: [TodayEvent] = []
    @Published private(set) var accessDenied = false

    private let store: EKEventStore

    init(store: EKEventStore = EKEventStore()) {
        self.store = store
    }

    /// Request Calendar access (idempotent — the system caches the grant) and load the
    /// REST of today: now → end of day, across every calendar. Denied access flips a
    /// flag the view turns into a "enable in System Settings" hint instead of an error.
    func refresh() async {
        let granted = await requestAccess()
        guard granted else {
            accessDenied = true
            events = []
            return
        }
        accessDenied = false

        let now = Date()
        // Anchor the window to the end of the calendar day so an event that started
        // before "now" but is still running is included (the predicate is inclusive).
        let endOfDay = Calendar.current.startOfDay(for: now).addingTimeInterval(24 * 60 * 60)
        guard endOfDay > now else { events = []; return }

        let predicate = store.predicateForEvents(withStart: now, end: endOfDay, calendars: nil)
        let mapped = store.events(matching: predicate).map(Self.event(from:))
        // Sorting/dropping/limit is the pure static — keep refresh() a thin shell.
        events = Self.rows(for: mapped, now: now)
    }

    /// Bridge EventKit's callback-or-deprecated-throwing access APIs into async/await.
    /// `requestFullAccessToEvents` is macOS 14+ (our floor), so no availability branch.
    private func requestAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            store.requestFullAccessToEvents { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    /// Flatten an EKEvent. EKEvent identifiers can be nil for some store types, so we
    /// fall back to a synthesized key — Identifiable rows must stay stable per event.
    private static func event(from ek: EKEvent) -> TodayEvent {
        let id = ek.eventIdentifier ?? "\(ek.title ?? "")-\(ek.startDate?.timeIntervalSince1970 ?? 0)"
        return TodayEvent(
            id: id,
            title: ek.title ?? "(No title)",
            start: ek.startDate ?? Date.distantPast,
            end: ek.endDate ?? ek.startDate ?? Date.distantFuture,
            isAllDay: ek.isAllDay
        )
    }

    // MARK: - Pure layout (unit-tested with fixed Dates)

    /// The rows worth showing: drop anything that already ended, keep in-progress
    /// events, float all-day events to the top, then order by start time, capped at
    /// `limit`. Pure (and `nonisolated`, so callable off the main actor) — the view
    /// and tests both lean on it.
    nonisolated static func rows(for events: [TodayEvent], now: Date, limit: Int = 4) -> [TodayEvent] {
        events
            .filter { $0.isAllDay || $0.end > now }   // ended (non-all-day) → gone
            .sorted { lhs, rhs in
                // All-day events first; within a group, earliest start wins. A stable
                // tiebreaker on id keeps the sort deterministic for equal starts.
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                return lhs.id < rhs.id
            }
            .prefix(limit)
            .map { $0 }
    }

    /// The trailing pill text for an event relative to `now`:
    /// - all-day               → "all-day"
    /// - not started yet       → "in 25m" / "in 2h" (≥60m rounds to whole hours,
    ///                            ≥1m shows minutes, <1m collapses to "now")
    /// - already started       → "now · 40m left"
    nonisolated static func countdown(for event: TodayEvent, from now: Date) -> String {
        if event.isAllDay { return "all-day" }

        if now < event.start {
            let magnitude = relative(seconds: event.start.timeIntervalSince(now))
            return magnitude == "now" ? "now" : "in " + magnitude   // never "in now"
        }

        // In progress: minutes left, rounded up so "0m left" never shows while running.
        let secondsLeft = max(0, event.end.timeIntervalSince(now))
        let minutesLeft = Int(ceil(secondsLeft / 60))
        return "now · \(minutesLeft)m left"
    }

    /// "in <x>" magnitude: ≥1h rounds to whole hours, ≥1m to whole minutes, else "now".
    private nonisolated static func relative(seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)        // truncating: 119s → 1m, 59s → 0m
        if minutes >= 60 { return "\(minutes / 60)h" }
        if minutes >= 1 { return "\(minutes)m" }
        return "now"
    }
}
