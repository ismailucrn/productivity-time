import XCTest
@testable import ProductivityTime

final class SessionSummaryTests: XCTestCase {
    private let writing = UUID()
    private let reading = UUID()

    func testTotalsAddUpSessionsPerActivityLongestFirst() {
        let totals = SessionTotals(sessions: [
            session(writing, "Writing", minutes: 20, at: .distantPast),
            session(reading, "Reading", minutes: 50, at: .distantPast),
            session(writing, "Writing", minutes: 25, at: .distantPast)
        ])

        XCTAssertEqual(totals.activities.map(\.title), ["Reading", "Writing"])
        XCTAssertEqual(totals.activities.map(\.duration), [.seconds(3_000), .seconds(2_700)])
        XCTAssertEqual(totals.duration, .seconds(5_700))
        XCTAssertEqual(totals.sessionCount, 3)
        XCTAssertEqual(totals.share(of: totals.activities[0]), 3_000.0 / 5_700, accuracy: 0.0001)
    }

    func testRenamedActivityStaysOneTotalUnderItsNewestTitle() {
        let totals = SessionTotals(sessions: [
            session(writing, "Essays", minutes: 10, at: .distantPast),
            session(writing, "Writing", minutes: 10, at: .distantPast)
        ])

        XCTAssertEqual(totals.activities.map(\.title), ["Essays"])
    }

    func testNoSessionsGiveAnEmptySummary() throws {
        let calendar = try calendar()
        let week = WeekSummary(sessions: [], now: try date("2026-12-24T12:00:00Z"), calendar: calendar)

        XCTAssertEqual(week.days.count, 7)
        XCTAssertEqual(week.today.totals, SessionTotals(sessions: []))
        XCTAssertEqual(week.totals.duration, .zero)
    }

    func testWeekStartsOnTheFirstWeekdayOfTheCalendar() throws {
        let now = try date("2026-12-24T12:00:00Z")
        let monday = WeekSummary(sessions: [], now: now, calendar: try calendar(firstWeekday: 2))
        let sunday = WeekSummary(sessions: [], now: now, calendar: try calendar(firstWeekday: 1))

        XCTAssertEqual(monday.days.first?.start, try date("2026-12-21T00:00:00Z"))
        XCTAssertEqual(sunday.days.first?.start, try date("2026-12-20T00:00:00Z"))
        XCTAssertEqual(monday.today.start, try date("2026-12-24T00:00:00Z"))
        XCTAssertEqual(sunday.today.start, monday.today.start)
    }

    func testSessionsCountOnTheDayTheyWereCompletedAndOtherWeeksAreLeftOut() throws {
        let sessions = [
            session(writing, "Writing", minutes: 1, at: try date("2026-12-28T00:00:00Z")),
            session(writing, "Writing", minutes: 2, at: try date("2026-12-27T23:59:59Z")),
            // Started before midnight.
            session(writing, "Writing", minutes: 60, at: try date("2026-12-24T00:10:00Z")),
            session(writing, "Writing", minutes: 4, at: try date("2026-12-23T23:59:59Z")),
            session(writing, "Writing", minutes: 8, at: try date("2026-12-21T00:00:00Z")),
            session(writing, "Writing", minutes: 16, at: try date("2026-12-20T23:59:59Z"))
        ]

        let week = WeekSummary(sessions: sessions, now: try date("2026-12-24T12:00:00Z"), calendar: try calendar())

        XCTAssertEqual(week.days.map { Int($0.totals.duration.timeInterval / 60) }, [8, 0, 4, 60, 0, 0, 2])
        XCTAssertEqual(week.today.totals.duration, .seconds(3_600))
        XCTAssertEqual(week.totals.duration, .seconds(74 * 60))
        XCTAssertEqual(week.totals.sessionCount, 4)
    }

    func testDaysFollowTheTimeZoneWhenClocksChange() throws {
        // Clocks went forward in New York on Sunday, March 8, 2026.
        let calendar = try calendar(timeZone: "America/New_York", firstWeekday: 1)
        let sessions = [
            session(writing, "Writing", minutes: 5, at: try date("2026-03-09T03:59:00Z")),
            session(writing, "Writing", minutes: 7, at: try date("2026-03-09T04:00:00Z"))
        ]

        let week = WeekSummary(sessions: sessions, now: try date("2026-03-09T12:00:00Z"), calendar: calendar)

        XCTAssertEqual(week.days.prefix(2).map(\.totals.duration), [.seconds(300), .seconds(420)])
        XCTAssertEqual(week.today, week.days[1])
    }

    func testLongestDayFillsItsColumnIncludingGaps() {
        let longest = SessionTotals(sessions: [
            session(writing, "Writing", minutes: 30, at: .distantPast),
            session(reading, "Reading", minutes: 10, at: .distantPast)
        ])
        let heights = longest.activities.map {
            SummaryPresentation.partHeight($0.duration, in: longest, longest: longest.duration)
        }

        XCTAssertEqual(heights.reduce(SummaryPresentation.columnGap, +), SummaryPresentation.columnHeight, accuracy: 0.001)
        XCTAssertEqual(heights[0], heights[1] * 3, accuracy: 0.001)
        XCTAssertEqual(SummaryPresentation.partHeight(.zero, in: SessionTotals(sessions: []), longest: .zero), 0)
    }

    func testTotalTextShowsMinutesWhenThereIsNothingYet() {
        XCTAssertEqual(SummaryPresentation.totalText(for: .zero), "0 min")
        XCTAssertEqual(SummaryPresentation.totalText(for: .seconds(10_200)), "2 hr 50 min")
    }

    private func session(_ activityID: UUID, _ title: String, minutes: Int, at date: Date) -> CompletedSession {
        CompletedSession(
            id: UUID(),
            activityID: activityID,
            titleSnapshot: title,
            mode: .stopwatch,
            duration: .seconds(minutes * 60),
            completedAt: date,
            deliveryState: .pending
        )
    }

    private func date(_ text: String) throws -> Date {
        try Date(text, strategy: .iso8601)
    }

    private func calendar(timeZone: String = "UTC", firstWeekday: Int = 2) throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: timeZone))
        calendar.firstWeekday = firstWeekday
        return calendar
    }
}
