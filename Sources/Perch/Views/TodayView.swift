import SwiftUI

// MARK: - Today — calendar peek with a merged Focus (pomodoro) row
//
// Focus is no longer its own tab (design §4): a timer is event-driven, not a
// browsing destination, so it rides the top of Today as a compact live-activity
// row. Below it: the rest of today's events, four at most. The body is intentionally
// short and content-hugging (~116pt) — Today is a glance, not a calendar app.

struct TodayView: View {
    @ObservedObject var model: TodayModel
    @ObservedObject var pomodoro: PomodoroModel

    /// `now` is captured once per render so the row layout and every countdown pill
    /// agree on the same instant (avoids a row vanishing between two `Date()` reads).
    private let now = Date()

    init(model: TodayModel, pomodoro: PomodoroModel) {
        self.model = model
        self.pomodoro = pomodoro
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            focusRow
            Divider().overlay(Color.white.opacity(0.06))
            eventList
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
        // Pull events on appear; refresh() prompts for Calendar access the first time.
        .task { await model.refresh() }
    }

    // MARK: Focus session (merged pomodoro)

    private var focusRow: some View {
        HStack(spacing: 10) {
            // 18pt orange progress ring — the same visual language as PomodoroView,
            // shrunk to a status-glyph size so Focus reads as a live activity, not a tab.
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: pomodoro.progress)
                    .stroke(Island.focus, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .animation(.linear(duration: 0.5), value: pomodoro.progress)
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 18, height: 18)

            Text(pomodoro.isActive ? pomodoro.clockText : "Focus")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()

            Spacer()

            FocusChip(title: pomodoro.isRunning ? "Pause" : "Start", accent: true) {
                pomodoro.isRunning ? pomodoro.pause() : pomodoro.start()
            }
            FocusChip(title: "Reset", accent: false) { pomodoro.reset() }
        }
    }

    // MARK: Event list / empty / denied

    @ViewBuilder
    private var eventList: some View {
        if model.accessDenied {
            deniedState
        } else if model.events.isEmpty {
            emptyState
        } else {
            VStack(spacing: 5) {
                ForEach(model.events) { event in
                    EventRow(event: event, now: now)
                }
            }
        }
    }

    private var emptyState: some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar")
                .font(.system(size: 13))
                .foregroundStyle(Island.tertiary)
            Text("Nothing left today")
                .font(Island.body)
                .foregroundStyle(Island.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var deniedState: some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 13))
                .foregroundStyle(Island.focus.opacity(0.85))
            Text("Enable Calendar access in System Settings")
                .font(Island.caption)
                .foregroundStyle(Island.secondary)
                .lineLimit(2)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Compact calendar column (media-tab "Home" dashboard)

/// A narrow, glanceable calendar column for the media tab's dashboard: a weekday +
/// date header, then the next couple of events. NOT the full Today module — the
/// dashboard calendar is a peek, so it drops the Focus row and shows fewer rows.
/// Reuses `EventRow`/`TodayModel.rows` so there's one event-row implementation.
struct CompactCalendarColumn: View {
    @ObservedObject var model: TodayModel
    /// Captured once so the header, week strip, and countdowns share one instant.
    private let now = Date()

    /// The body is short — three event rows read cleanly under the compact header.
    private static let maxRows = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            Divider().overlay(Island.hairline)
            content
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Month + year on the left, a four-day strip (today highlighted) on the right.
    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: -1) {
                Text(now.formatted(.dateTime.month(.abbreviated)))
                    .font(.system(size: 17, weight: .bold))
                Text(now.formatted(.dateTime.year()))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Island.secondary)
            }
            Spacer(minLength: 2)
            HStack(spacing: 3) {
                ForEach(weekDays, id: \.timeIntervalSince1970) { dayCell($0) }
            }
        }
    }

    private func dayCell(_ date: Date) -> some View {
        let isSelected = Calendar.current.isDate(date, inSameDayAs: model.selectedDate)
        let isToday = Calendar.current.isDateInToday(date)
        return Button { model.select(date) } label: {
            VStack(spacing: 2) {
                Text(date.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.system(size: 9, weight: .medium))
                Text(date.formatted(.dateTime.day()))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(isSelected ? .white : (isToday ? Island.primary : Island.tertiary))
            .frame(width: 30)
            .padding(.vertical, 4)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Island.accent)
                } else if isToday {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Island.accent.opacity(0.5), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// today − 1 … today + 2, so today sits second — matching the design's "yesterday,
    /// today, next two" glance.
    private var weekDays: [Date] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        return (-1...2).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    @ViewBuilder private var content: some View {
        let isToday = Calendar.current.isDateInToday(model.selectedDate)
        if model.accessDenied {
            caption("Enable Calendar access", symbol: "calendar.badge.exclamationmark")
        } else if model.events.isEmpty {
            caption(isToday ? "Nothing left today" : "Nothing scheduled", symbol: "calendar")
        } else {
            VStack(spacing: 5) {
                ForEach(model.events.prefix(Self.maxRows)) { event in
                    CalendarEventRow(event: event, now: now,
                                     color: color(for: event), showCountdown: isToday)
                }
            }
        }
    }

    /// The event's calendar colour for the leading bar; falls back to the accent.
    private func color(for event: TodayEvent) -> Color {
        if let info = model.calendars.first(where: { $0.id == event.calendarID }),
           let c = Color.hexOrNil(info.colorHex) { return c }
        return Island.accent
    }

    private func caption(_ text: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(Island.tertiary)
            Text(text)
                .font(Island.caption)
                .foregroundStyle(Island.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A home-calendar event/reminder row: a calendar-coloured bar, the title with its
/// time beneath, and the countdown — the look from the home dashboard design.
private struct CalendarEventRow: View {
    let event: TodayEvent
    let now: Date
    let color: Color
    var showCountdown: Bool = true

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5).fill(color)
                .frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(event.completed ? 0.5 : 0.95))
                    .strikethrough(event.completed)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(Island.tertiary)
            }
            Spacer(minLength: 4)
            // Live countdown only makes sense for today; other days show just the time
            // (already in the subtitle).
            if showCountdown {
                Text(TodayModel.countdown(for: event, from: now))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(color)
                    .fixedSize()
            }
        }
    }

    private var subtitle: String {
        if event.kind == .reminder { return event.completed ? "done" : "reminder" }
        if event.isAllDay { return "all-day" }
        return event.start.formatted(date: .omitted, time: .shortened)
    }
}

/// Focus controls in the island's own chip language — native Aqua `.bordered`
/// buttons clashed with every other control in the hull.
private struct FocusChip: View {
    let title: String
    let accent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent ? Island.focus : Island.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
        }
        .buttonStyle(IslandChipStyle(shape: AnyShape(Capsule())))
    }
}

/// One event line: time column · title · countdown pill. Heights are content-hugging
/// so four rows stack inside the ~116pt body.
private struct EventRow: View {
    let event: TodayEvent
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            leading
                .frame(width: 50, alignment: .leading)

            Text(event.title)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(event.completed ? 0.5 : 0.95))
                .strikethrough(event.completed)
                .lineLimit(AppSettings.shared.alwaysShowFullEventTitles ? 2 : 1)

            Spacer(minLength: 4)

            Text(TodayModel.countdown(for: event, from: now))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(.white.opacity(0.07), in: Capsule())
                .fixedSize()
        }
    }

    /// Reminders lead with a completion circle; events lead with their start time.
    @ViewBuilder private var leading: some View {
        if event.kind == .reminder {
            Image(systemName: event.completed ? "largecircle.fill.circle" : "circle")
                .font(.system(size: 12))
                .foregroundStyle(event.completed ? Island.accent : .white.opacity(0.45))
        } else {
            Text(timeLabel)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.40))
        }
    }

    /// Locale-aware time for timed events (12h/24h follows the user's setting),
    /// or "all-day" for the floaters.
    private var timeLabel: String {
        guard !event.isAllDay else { return "all-day" }
        return event.start.formatted(date: .omitted, time: .shortened)
    }
}
