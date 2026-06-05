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
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 18, height: 18)

            Text(pomodoro.isActive ? pomodoro.clockText : "Focus")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()

            Spacer()

            Button(pomodoro.isRunning ? "Pause" : "Start") {
                pomodoro.isRunning ? pomodoro.pause() : pomodoro.start()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(.orange)

            Button("Reset") { pomodoro.reset() }
                .buttonStyle(.bordered)
                .controlSize(.small)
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
                ForEach(TodayModel.rows(for: model.events, now: now)) { event in
                    EventRow(event: event, now: now)
                }
            }
        }
    }

    private var emptyState: some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.40))
            Text("Nothing left today")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.62))
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var deniedState: some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 13))
                .foregroundStyle(.orange.opacity(0.85))
            Text("Enable Calendar access in System Settings")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(2)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One event line: time column · title · countdown pill. Heights are content-hugging
/// so four rows stack inside the ~116pt body.
private struct EventRow: View {
    let event: TodayEvent
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            Text(timeLabel)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.40))
                .frame(width: 50, alignment: .leading)

            Text(event.title)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(TodayModel.countdown(for: event, from: now))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(.white.opacity(0.07), in: Capsule())
        }
    }

    /// HH:mm for timed events, or "all-day" for the floaters.
    private var timeLabel: String {
        guard !event.isAllDay else { return "all-day" }
        return EventRow.timeFormatter.string(from: event.start)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}
