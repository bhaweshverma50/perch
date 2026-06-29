import SwiftUI

// MARK: - Today tab — a full month calendar + the selected day's agenda
//
// The Today tab fills its width: a navigable MONTH grid (today + selected highlighted,
// event dots) on the left half, the selected day's agenda (Focus row + colour-bar
// events) on the right. Tapping a grid day drills into it. The compact home dashboard
// keeps the narrow week strip (CompactCalendarColumn).

struct TodayView: View {
    @ObservedObject var model: TodayModel
    @ObservedObject var pomodoro: PomodoroModel

    private let now = Date()

    init(model: TodayModel, pomodoro: PomodoroModel) {
        self.model = model
        self.pomodoro = pomodoro
    }

    var body: some View {
        HStack(spacing: 16) {
            MonthCalendarView(model: model)
                .frame(maxWidth: 360)
            Divider().overlay(Island.hairline)
            agenda
                .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
        // Pull events on appear; refresh() prompts for Calendar access the first time.
        .task { await model.refresh() }
    }

    // MARK: Right half — Focus + selected day's agenda

    private var agenda: some View {
        VStack(alignment: .leading, spacing: 8) {
            focusRow
            Divider().overlay(Island.hairline)
            Text(model.selectedDate.formatted(.dateTime.weekday(.wide).month().day()))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Island.secondary)
            eventList
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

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

// MARK: - Month calendar grid (Today tab, left half)

/// A navigable month grid: weekday header + 6 weeks of day cells. Today is ringed,
/// the selected day is filled, days with events carry a dot. Tapping selects a day;
/// the chevrons page months (the displayed month follows `selectedDate`).
struct MonthCalendarView: View {
    @ObservedObject var model: TodayModel
    private let cal = Calendar.current

    var body: some View {
        VStack(spacing: 5) {
            header
            weekdayHeader
            // Size the week rows to fill exactly the remaining height so all 5–6 weeks
            // fit (never clipped) and the grid hugs the body, however tall it is.
            GeometryReader { geo in
                let rows = weeks.count
                let rowH = max(16, (geo.size.height - CGFloat(max(0, rows - 1)) * 3) / CGFloat(max(1, rows)))
                VStack(spacing: 3) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                        HStack(spacing: 2) {
                            ForEach(Array(week.enumerated()), id: \.offset) { _, date in
                                cell(date, height: rowH)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack {
            navButton("chevron.left", months: -1)
            Spacer()
            Text(model.selectedDate.formatted(.dateTime.month(.wide).year()))
                .font(.system(size: 14, weight: .bold))
            Spacer()
            navButton("chevron.right", months: 1)
        }
    }

    private func navButton(_ symbol: String, months: Int) -> some View {
        Button {
            if let d = cal.date(byAdding: .month, value: months, to: model.selectedDate) {
                model.select(d)
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Island.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var weekdayHeader: some View {
        HStack(spacing: 2) {
            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, s in
                Text(s)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Island.tertiary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder private func cell(_ date: Date?, height: CGFloat) -> some View {
        if let date {
            let isToday = cal.isDateInToday(date)
            let isSelected = cal.isDate(date, inSameDayAs: model.selectedDate)
            let has = model.hasItems(on: date)
            let disc = min(height - 2, 30)
            Button { model.select(date) } label: {
                VStack(spacing: 1) {
                    Text("\(cal.component(.day, from: date))")
                        .font(.system(size: 11.5, weight: isSelected || isToday ? .bold : .regular, design: .rounded))
                        .foregroundStyle(isSelected ? .white : Island.primary)
                    Circle()
                        .fill(has ? (isSelected ? Color.white : Island.accent) : .clear)
                        .frame(width: 3.5, height: 3.5)
                }
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .background {
                    if isSelected {
                        Circle().fill(Island.accent).frame(width: disc, height: disc)
                    } else if isToday {
                        Circle().strokeBorder(Island.accent.opacity(0.6), lineWidth: 1).frame(width: disc, height: disc)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Color.clear.frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
        }
    }

    /// gridDays chunked into weeks of 7.
    private var weeks: [[Date?]] {
        stride(from: 0, to: gridDays.count, by: 7).map {
            Array(gridDays[$0..<min($0 + 7, gridDays.count)])
        }
    }

    /// veryShort weekday symbols rotated to the locale's first weekday.
    private var weekdaySymbols: [String] {
        let s = cal.veryShortWeekdaySymbols
        let start = cal.firstWeekday - 1
        return Array(s[start...] + s[..<start])
    }

    /// Leading-padded cells for the selected month: nils before the 1st, then each day,
    /// padded out to whole weeks.
    private var gridDays: [Date?] {
        let comps = cal.dateComponents([.year, .month], from: model.selectedDate)
        guard let first = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: first) else { return [] }
        let leading = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: leading)
        for d in range { cells.append(cal.date(byAdding: .day, value: d - 1, to: first)) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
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
