import SwiftUI

// MARK: - Today tab — a colourful calendar with a merged Focus row
//
// The Today tab is the full calendar view: a slim Focus (pomodoro) row, then a
// month label + a tappable 7-day strip, then the selected day's agenda rendered with
// per-calendar colour bars. Tapping a day drills into its events. The compact home
// dashboard reuses the same strip/row, just narrower and fewer days.

struct TodayView: View {
    @ObservedObject var model: TodayModel
    @ObservedObject var pomodoro: PomodoroModel

    /// `now` is captured once per render so the strip, rows, and countdowns agree on
    /// one instant (avoids a row vanishing between two `Date()` reads).
    private let now = Date()

    init(model: TodayModel, pomodoro: PomodoroModel) {
        self.model = model
        self.pomodoro = pomodoro
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            focusRow
            Divider().overlay(Island.hairline)
            calendarHeader
            eventList
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
        // Pull events on appear; refresh() prompts for Calendar access the first time.
        .task { await model.refresh() }
    }

    // MARK: Focus session (merged pomodoro)

    private var focusRow: some View {
        HStack(spacing: 10) {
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

    // MARK: Calendar header + agenda

    private var calendarHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            CalendarMonthLabel(date: model.selectedDate)
            CalendarWeekStrip(model: model, days: weekDays, cellWidth: 34)
            Spacer(minLength: 0)
        }
    }

    /// The full week ahead — today … +6 — all inside the fetch window.
    private var weekDays: [Date] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    @ViewBuilder private var eventList: some View {
        let isToday = Calendar.current.isDateInToday(model.selectedDate)
        if model.accessDenied {
            deniedState
        } else if model.events.isEmpty {
            emptyState(isToday ? "Nothing left today" : "Nothing scheduled")
        } else {
            VStack(spacing: 6) {
                ForEach(model.events.prefix(5)) { event in
                    CalendarEventRow(event: event, now: now,
                                     color: calendarColor(for: event, in: model), showCountdown: isToday)
                }
            }
        }
    }

    private func emptyState(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar")
                .font(.system(size: 13))
                .foregroundStyle(Island.tertiary)
            Text(text)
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

// MARK: - Shared calendar pieces

/// Month + year stacked — the calendar header's left side.
struct CalendarMonthLabel: View {
    let date: Date
    var body: some View {
        VStack(alignment: .leading, spacing: -1) {
            Text(date.formatted(.dateTime.month(.abbreviated)))
                .font(.system(size: 17, weight: .bold))
            Text(date.formatted(.dateTime.year()))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Island.secondary)
        }
    }
}

/// A row of tappable day cells. The selected day fills with the accent; today is
/// outlined when it isn't the selection. Tapping selects the day (drill-down).
struct CalendarWeekStrip: View {
    @ObservedObject var model: TodayModel
    let days: [Date]
    var cellWidth: CGFloat = 30

    var body: some View {
        HStack(spacing: 3) {
            ForEach(days, id: \.timeIntervalSince1970) { dayCell($0) }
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
            .frame(width: cellWidth)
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
}

/// The event's calendar colour for the leading bar; falls back to the accent.
@MainActor private func calendarColor(for event: TodayEvent, in model: TodayModel) -> Color {
    if let info = model.calendars.first(where: { $0.id == event.calendarID }),
       let c = Color.hexOrNil(info.colorHex) { return c }
    return Island.accent
}

// MARK: - Compact calendar column (media-tab "Home" dashboard)

/// The narrow, glanceable calendar for the media-tab dashboard: month label + a
/// four-day strip + the selected day's first few events. Reuses the shared strip/row.
struct CompactCalendarColumn: View {
    @ObservedObject var model: TodayModel
    private let now = Date()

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

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            CalendarMonthLabel(date: model.selectedDate)
            Spacer(minLength: 2)
            CalendarWeekStrip(model: model, days: weekDays)
        }
    }

    /// today − 1 … today + 2, so today sits second — a tight "yesterday, today, next
    /// two" glance for the narrow column.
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
                                     color: calendarColor(for: event, in: model), showCountdown: isToday)
                }
            }
        }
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

/// A calendar event/reminder row: a calendar-coloured bar, the title with its time
/// beneath, and (for today) the live countdown.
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
                    .lineLimit(AppSettings.shared.alwaysShowFullEventTitles ? 2 : 1)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(Island.tertiary)
            }
            Spacer(minLength: 4)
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

/// Focus controls in the island's own chip language.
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
