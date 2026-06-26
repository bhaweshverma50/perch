import XCTest
@testable import Perch

final class TodayRowsTests: XCTestCase {
    // A fixed clock so every expectation is deterministic — no Date() in assertions.
    let now = Date(timeIntervalSince1970: 1_000_000)   // arbitrary fixed instant

    private func ev(_ id: String, startOffset: TimeInterval, durationMin: TimeInterval = 30,
                    allDay: Bool = false) -> TodayEvent {
        let start = now.addingTimeInterval(startOffset)
        return TodayEvent(id: id, title: id, start: start,
                          end: start.addingTimeInterval(durationMin * 60), isAllDay: allDay)
    }

    func testDropsEventsThatAlreadyEnded() {
        let past = ev("past", startOffset: -3600, durationMin: 30)   // ended 30m ago
        let soon = ev("soon", startOffset: 600)                      // in 10m
        let rows = TodayModel.rows(for: [past, soon], now: now)
        XCTAssertEqual(rows.map(\.id), ["soon"], "ended events are gone")
    }

    func testKeepsInProgressEvents() {
        // Started 10m ago, still running for 20m more → must survive the ended filter.
        let live = ev("live", startOffset: -600, durationMin: 30)
        let rows = TodayModel.rows(for: [live], now: now)
        XCTAssertEqual(rows.map(\.id), ["live"])
    }

    func testAllDaySortsFirstThenByStart() {
        let later = ev("later", startOffset: 7200)        // in 2h
        let sooner = ev("sooner", startOffset: 600)       // in 10m
        let allDay = ev("allDay", startOffset: 99_999, allDay: true)
        let rows = TodayModel.rows(for: [later, sooner, allDay], now: now)
        XCTAssertEqual(rows.map(\.id), ["allDay", "sooner", "later"],
                       "all-day floats up; timed events ordered by start")
    }

    func testCapsAtLimit() {
        let many = (0..<10).map { ev("e\($0)", startOffset: TimeInterval($0 + 1) * 60) }
        XCTAssertEqual(TodayModel.rows(for: many, now: now).count, 4, "default limit is 4")
        XCTAssertEqual(TodayModel.rows(for: many, now: now, limit: 2).count, 2)
    }

    func testStableOrderForEqualStarts() {
        let a = ev("a", startOffset: 600)
        let b = ev("b", startOffset: 600)
        // Same start → tiebreak on id, regardless of input order.
        XCTAssertEqual(TodayModel.rows(for: [b, a], now: now).map(\.id), ["a", "b"])
    }
}

final class TodayPlanTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_000_000)

    private func ev(_ id: String, off: TimeInterval, allDay: Bool = false, cal: String = "work") -> TodayEvent {
        let s = now.addingTimeInterval(off)
        return TodayEvent(id: id, title: id, start: s, end: s.addingTimeInterval(1800),
                          isAllDay: allDay, kind: .event, completed: false, calendarID: cal)
    }
    private func rem(_ id: String, off: TimeInterval, done: Bool = false, cal: String = "work") -> TodayEvent {
        let s = now.addingTimeInterval(off)
        return TodayEvent(id: id, title: id, start: s, end: s, isAllDay: false,
                          kind: .reminder, completed: done, calendarID: cal)
    }

    func testMergesEventsAndReminders() {
        let out = TodayModel.plan(events: [ev("e", off: 600)], reminders: [rem("r", off: 1200)],
                                  now: now, filters: .init())
        XCTAssertEqual(Set(out.map(\.id)), ["e", "r"])
    }

    func testRemindersExcludedWhenDisabled() {
        var f = TodayModel.Filters(); f.remindersEnabled = false
        let out = TodayModel.plan(events: [ev("e", off: 600)], reminders: [rem("r", off: 1200)],
                                  now: now, filters: f)
        XCTAssertEqual(out.map(\.id), ["e"])
    }

    func testHideCompletedReminders() {
        let out = TodayModel.plan(events: [], reminders: [rem("done", off: 600, done: true),
                                                          rem("open", off: 600)],
                                  now: now, filters: .init())   // hideCompleted defaults true
        XCTAssertEqual(out.map(\.id), ["open"])
    }

    func testHideAllDayEvents() {
        var f = TodayModel.Filters(); f.hideAllDayEvents = true
        let out = TodayModel.plan(events: [ev("allday", off: 5000, allDay: true), ev("timed", off: 600)],
                                  reminders: [], now: now, filters: f)
        XCTAssertEqual(out.map(\.id), ["timed"])
    }

    func testEnabledCalendarsFilter() {
        var f = TodayModel.Filters(); f.enabledCalendars = ["work"]
        let out = TodayModel.plan(events: [ev("w", off: 600, cal: "work"), ev("p", off: 700, cal: "personal")],
                                  reminders: [], now: now, filters: f)
        XCTAssertEqual(out.map(\.id), ["w"], "only enabled calendars survive; empty set = all")
    }

    func testReminderCountdown() {
        XCTAssertEqual(TodayModel.countdown(for: rem("r", off: -600), from: now), "overdue")
        XCTAssertEqual(TodayModel.countdown(for: rem("r", off: -600, done: true), from: now), "done")
    }

    // dayPlan: per-day filtering + the "ended → gone" rule applies only to today.
    func testDayPlanKeepsOnlySelectedDay() {
        let tomorrow = now.addingTimeInterval(86_400)
        let out = TodayModel.dayPlan(events: [ev("today", off: 3600), ev("tmrw", off: 90_000)],
                                     reminders: [], day: now, now: now, filters: .init())
        XCTAssertEqual(out.map(\.id), ["today"], "events on other days are excluded")
        let out2 = TodayModel.dayPlan(events: [ev("today", off: 3600), ev("tmrw", off: 90_000)],
                                      reminders: [], day: tomorrow, now: now, filters: .init())
        XCTAssertEqual(out2.map(\.id), ["tmrw"])
    }

    func testDayPlanShowsEndedEventsOnOtherDays() {
        // An event earlier on TODAY is dropped (ended); the same offset on a SELECTED
        // future day is kept (no ended filter off-today).
        let tomorrow = now.addingTimeInterval(86_400)
        let endedToday = ev("ended", off: -3600)
        XCTAssertTrue(TodayModel.dayPlan(events: [endedToday], reminders: [],
                                         day: now, now: now, filters: .init()).isEmpty)
        let tmrwEvent = ev("t", off: 86_400 - 3600)   // earlier-in-day tomorrow
        XCTAssertEqual(TodayModel.dayPlan(events: [tmrwEvent], reminders: [],
                                          day: tomorrow, now: now, filters: .init()).map(\.id), ["t"])
    }
}

final class TodayCountdownTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 2_000_000)

    private func ev(startOffset: TimeInterval, durationMin: TimeInterval = 30,
                    allDay: Bool = false) -> TodayEvent {
        let start = now.addingTimeInterval(startOffset)
        return TodayEvent(id: "x", title: "x", start: start,
                          end: start.addingTimeInterval(durationMin * 60), isAllDay: allDay)
    }

    func testAllDay() {
        XCTAssertEqual(TodayModel.countdown(for: ev(startOffset: 5000, allDay: true), from: now),
                       "all-day")
    }

    func testNotStartedMinutes() {
        // 25 minutes out → "in 25m"
        XCTAssertEqual(TodayModel.countdown(for: ev(startOffset: 25 * 60), from: now), "in 25m")
    }

    func testNotStartedHoursRoundDown() {
        // 2h exactly and 2h59m both report whole hours.
        XCTAssertEqual(TodayModel.countdown(for: ev(startOffset: 2 * 3600), from: now), "in 2h")
        XCTAssertEqual(TodayModel.countdown(for: ev(startOffset: 2 * 3600 + 59 * 60), from: now),
                       "in 2h")
    }

    func testSixtyMinutesIsOneHour() {
        XCTAssertEqual(TodayModel.countdown(for: ev(startOffset: 60 * 60), from: now), "in 1h")
    }

    func testLessThanAMinuteIsNow() {
        XCTAssertEqual(TodayModel.countdown(for: ev(startOffset: 30), from: now), "now",
                       "never the awkward literal \"in now\"")
    }

    func testExactlyOneMinute() {
        XCTAssertEqual(TodayModel.countdown(for: ev(startOffset: 60), from: now), "in 1m")
    }

    func testInProgressShowsMinutesLeft() {
        // Started 5m ago, 40m total → 35m left, rounded up.
        let e = ev(startOffset: -5 * 60, durationMin: 40)
        XCTAssertEqual(TodayModel.countdown(for: e, from: now), "now · 35m left")
    }

    func testInProgressRoundsUpPartialMinute() {
        // Started 39m30s into a 40m event → 30s left → "1m left" (never "0m left").
        let e = ev(startOffset: -(39 * 60 + 30), durationMin: 40)
        XCTAssertEqual(TodayModel.countdown(for: e, from: now), "now · 1m left")
    }
}
