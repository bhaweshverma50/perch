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
            EmptyState(symbol: "calendar.badge.exclamationmark",
                       title: "Calendar access is off",
                       hint: "Enable it in System Settings to see your day")
        } else if model.events.isEmpty {
            EmptyState(symbol: isToday ? "checkmark.circle" : "calendar",
                       title: isToday ? "Nothing left today" : "Nothing scheduled",
                       hint: isToday ? "You're all caught up" : "This day is clear")
        } else {
            VStack(spacing: 6) {
                ForEach(model.events.prefix(5)) { event in
                    CalendarEventRow(event: event, now: now,
                                     color: calendarColor(for: event, in: model), showCountdown: isToday)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - Month calendar grid (Today tab, left half)

/// One grid cell: a date plus whether it belongs to the month on screen (adjacent-
/// month days fill the leading/trailing gaps so the grid reads as a solid block, not a
/// ragged edge).
private struct GridDay: Hashable { let date: Date; let inMonth: Bool }

/// A navigable month grid: weekday header + day cells. Today gets a soft accent fill,
/// the selected day a solid disc, days with events a baseline dot. Adjacent-month days
/// fill the corners, dimmed. Tapping selects (and pages months when you reach into a
/// neighbour); the chevrons page directly.
struct MonthCalendarView: View {
    @ObservedObject var model: TodayModel
    private let cal = Calendar.current

    var body: some View {
        VStack(spacing: 6) {
            header
            weekdayHeader
            // Size the week rows to fill exactly the remaining height so all weeks fit
            // (never clipped) and the grid hugs the body, however tall it is.
            GeometryReader { geo in
                let rows = weeks.count
                let rowH = max(16, (geo.size.height - CGFloat(max(0, rows - 1)) * 3) / CGFloat(max(1, rows)))
                VStack(spacing: 3) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                        HStack(spacing: 2) {
                            ForEach(week, id: \.date) { day in
                                DayCellView(day: day, height: rowH,
                                            isToday: cal.isDateInToday(day.date),
                                            isSelected: cal.isDate(day.date, inSameDayAs: model.selectedDate),
                                            hasEvents: day.inMonth && model.hasItems(on: day.date),
                                            isWeekend: cal.isDateInWeekend(day.date)) {
                                    model.select(day.date)
                                }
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
                .font(.system(size: 15, weight: .bold))
                .contentTransition(.numericText())
            Spacer()
            navButton("chevron.right", months: 1)
        }
    }

    private func navButton(_ symbol: String, months: Int) -> some View {
        Button {
            if let d = cal.date(byAdding: .month, value: months, to: model.selectedDate) {
                withAnimation(.easeOut(duration: 0.18)) { model.select(d) }
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Island.secondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Island.surface))
                .contentShape(Circle())
        }
        .buttonStyle(IslandIconStyle())
    }

    private var weekdayHeader: some View {
        HStack(spacing: 2) {
            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { i, s in
                let weekday = ((cal.firstWeekday - 1 + i) % 7) + 1
                let weekend = weekday == 1 || weekday == 7
                Text(s)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(weekend ? Island.tertiary.opacity(0.55) : Island.tertiary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// gridDays chunked into weeks of 7.
    private var weeks: [[GridDay]] {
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

    /// The month's days, with leading/trailing cells filled from the adjacent months so
    /// every week is whole and the grid has no ragged corners.
    private var gridDays: [GridDay] {
        let comps = cal.dateComponents([.year, .month], from: model.selectedDate)
        guard let first = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: first) else { return [] }
        let leading = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        var cells: [GridDay] = []
        for i in stride(from: leading, to: 0, by: -1) {
            if let d = cal.date(byAdding: .day, value: -i, to: first) { cells.append(GridDay(date: d, inMonth: false)) }
        }
        for d in range {
            if let dd = cal.date(byAdding: .day, value: d - 1, to: first) { cells.append(GridDay(date: dd, inMonth: true)) }
        }
        while cells.count % 7 != 0, let last = cells.last,
              let d = cal.date(byAdding: .day, value: 1, to: last.date) {
            cells.append(GridDay(date: d, inMonth: false))
        }
        return cells
    }
}

/// A single day in the month grid. The highlight (today soft-fill / selected disc /
/// hover) sits behind the number; the event dot keeps its own baseline below so every
/// number aligns whether or not the day has events.
private struct DayCellView: View {
    let day: GridDay
    let height: CGFloat
    let isToday: Bool
    let isSelected: Bool
    let hasEvents: Bool
    let isWeekend: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        // Floor the disc at a two-digit width so "29" never gets clipped to "…", cap it
        // so it stays a tidy circle on tall rows.
        let disc = max(18, min(height - 8, 26))
        Button(action: select) {
            VStack(spacing: 3) {
                ZStack {
                    highlight.frame(width: disc, height: disc)
                    Text("\(Calendar.current.component(.day, from: day.date))")
                        .font(.system(size: 11, weight: weight, design: .rounded))
                        .foregroundStyle(numberColor)
                        .monospacedDigit()
                        .fixedSize()              // never truncate the number
                }
                Circle()
                    .fill(dotColor)
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.16), value: isSelected)
    }

    @ViewBuilder private var highlight: some View {
        if isSelected {
            Circle().fill(Island.accent)
                .shadow(color: Island.accent.opacity(0.45), radius: 5, y: 1)
        } else if isToday {
            Circle().fill(Island.accent.opacity(0.16))
        } else if hovering && day.inMonth {
            Circle().fill(Island.surfaceHover)
        }
    }

    private var weight: Font.Weight {
        isSelected || isToday ? .semibold : (day.inMonth ? .medium : .regular)
    }

    private var numberColor: Color {
        if isSelected { return Island.onAccent }   // readable on the bright disc
        if isToday { return Island.accent }
        if !day.inMonth { return Island.tertiary.opacity(0.5) }
        return isWeekend ? Island.secondary : Island.primary
    }

    private var dotColor: Color {
        guard hasEvents else { return .clear }
        if isSelected { return .white.opacity(0.9) }
        return Island.accent.opacity(isToday ? 1 : 0.7)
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
