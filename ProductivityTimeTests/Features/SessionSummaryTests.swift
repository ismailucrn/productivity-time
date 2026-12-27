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
        let week = summary(.week, sessions: [], now: try date("2026-12-24T12:00:00Z"), calendar: calendar)

        XCTAssertEqual(week.days.count, 7)
        XCTAssertEqual(week.today?.totals, SessionTotals(sessions: []))
        XCTAssertEqual(week.totals.duration, .zero)
    }

    func testWeekStartsOnTheFirstWeekdayOfTheCalendar() throws {
        let now = try date("2026-12-24T12:00:00Z")
        let monday = summary(.week, sessions: [], now: now, calendar: try calendar(firstWeekday: 2))
        let sunday = summary(.week, sessions: [], now: now, calendar: try calendar(firstWeekday: 1))

        XCTAssertEqual(monday.days.first?.start, try date("2026-12-21T00:00:00Z"))
        XCTAssertEqual(sunday.days.first?.start, try date("2026-12-20T00:00:00Z"))
        XCTAssertEqual(monday.today?.start, try date("2026-12-24T00:00:00Z"))
        XCTAssertEqual(sunday.today?.start, monday.today?.start)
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

        let week = summary(.week, sessions: sessions, now: try date("2026-12-24T12:00:00Z"), calendar: try calendar())

        XCTAssertEqual(week.days.map { Int($0.totals.duration.timeInterval / 60) }, [8, 0, 4, 60, 0, 0, 2])
        XCTAssertEqual(week.today?.totals.duration, .seconds(3_600))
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

        let week = summary(.week, sessions: sessions, now: try date("2026-03-09T12:00:00Z"), calendar: calendar)

        XCTAssertEqual(week.days.prefix(2).map(\.totals.duration), [.seconds(300), .seconds(420)])
        XCTAssertEqual(week.today, week.days[1])
    }

    func testPastPeriodHasNoTodayAndKnowsItsPlaceInTheHistory() throws {
        let sessions = [
            session(writing, "Writing", minutes: 5, at: try date("2026-12-02T10:00:00Z")),
            session(writing, "Writing", minutes: 7, at: try date("2026-11-30T23:59:59Z")),
            session(writing, "Writing", minutes: 9, at: try date("2026-11-01T00:00:00Z"))
        ]
        let now = try date("2026-12-24T12:00:00Z")

        let december = summary(.month, sessions: sessions, now: now, calendar: try calendar())
        let november = summary(.month, containing: try date("2026-11-15T12:00:00Z"), sessions: sessions, now: now, calendar: try calendar())

        XCTAssertEqual(december.days.count, 31)
        XCTAssertEqual(december.today, december.days[23])
        XCTAssertTrue(december.hasEarlierSessions)
        XCTAssertEqual(november.days.count, 30)
        XCTAssertNil(november.today)
        XCTAssertEqual(november.totals.duration, .seconds(16 * 60))
        XCTAssertEqual(november.days[29].totals.duration, .seconds(7 * 60))
        XCTAssertFalse(november.hasEarlierSessions)
    }

    func testCurrentPeriodIsComparedWithAsManyDaysOfTheOneBefore() throws {
        let sessions = [
            session(writing, "Writing", minutes: 30, at: try date("2026-12-10T10:00:00Z")),
            session(writing, "Writing", minutes: 500, at: try date("2026-11-11T00:00:00Z")),
            session(writing, "Writing", minutes: 50, at: try date("2026-11-10T23:59:59Z"))
        ]

        let comparison = try XCTUnwrap(
            summary(.month, sessions: sessions, now: try date("2026-12-10T12:00:00Z"), calendar: try calendar()).comparison
        )

        XCTAssertEqual(comparison.difference, .seconds(-20 * 60))
        XCTAssertEqual(comparison.firstDay, try date("2026-11-01T00:00:00Z"))
        XCTAssertEqual(comparison.lastDay, try date("2026-11-10T00:00:00Z"))
        XCTAssertFalse(comparison.isWholePeriod)
        XCTAssertTrue(SummaryPresentation.text(for: comparison, period: .month).hasPrefix("20 min less than "))
    }

    func testPastOrLongerPeriodIsComparedWithTheWholeOneBefore() throws {
        let sessions = [
            session(writing, "Writing", minutes: 90, at: try date("2026-03-30T10:00:00Z")),
            session(writing, "Writing", minutes: 30, at: try date("2026-02-28T23:59:59Z"))
        ]

        // March 30 has no counterpart in February.
        for now in [try date("2026-03-30T12:00:00Z"), try date("2026-05-01T12:00:00Z")] {
            let march = summary(.month, containing: try date("2026-03-30T12:00:00Z"), sessions: sessions, now: now, calendar: try calendar())
            XCTAssertEqual(march.comparison?.difference, .seconds(3_600))
            XCTAssertEqual(march.comparison?.lastDay, try date("2026-02-28T00:00:00Z"))
            XCTAssertEqual(march.comparison?.isWholePeriod, true)
        }
    }

    func testNothingToCompareWithGivesNoComparison() throws {
        let now = try date("2026-12-24T12:00:00Z")
        let today = session(writing, "Writing", minutes: 5, at: now)
        let yesterday = session(writing, "Writing", minutes: 5, at: try date("2026-12-23T12:00:00Z"))

        XCTAssertNil(summary(.month, sessions: [today], now: now, calendar: try calendar()).comparison)
        XCTAssertNil(summary(.day, sessions: [today, yesterday], now: now, calendar: try calendar()).comparison)
    }

    func testTrendEndsAtTheCurrentPeriodAndMovesBackWithTheShownOne() throws {
        let now = try date("2026-12-24T12:00:00Z")
        let sessions = [
            session(writing, "Writing", minutes: 5, at: now),
            session(writing, "Writing", minutes: 7, at: try date("2026-10-31T23:59:59Z"))
        ]

        let latest = PeriodTrend(period: .month, shownStart: try date("2026-11-01T00:00:00Z"), sessions: sessions, now: now, calendar: try calendar())
        let older = PeriodTrend(period: .month, shownStart: try date("2026-08-01T00:00:00Z"), sessions: sessions, now: now, calendar: try calendar())

        XCTAssertTrue(latest.endsNow)
        XCTAssertEqual(latest.items.map { Int($0.duration.timeInterval / 60) }, [0, 0, 0, 7, 0, 5])
        XCTAssertEqual(latest.items.map(\.hasHistory), [false, false, false, true, true, true])
        XCTAssertFalse(older.endsNow)
        XCTAssertEqual(older.items.last?.start, try date("2026-10-01T00:00:00Z"))
    }

    func testCalendarLeavesPlacesEmptyBeforeTheFirstDay() throws {
        // A Tuesday.
        let december = try date("2026-12-01T00:00:00Z")

        XCTAssertEqual(SummaryPresentation.leadingBlanks(before: december, calendar: try calendar(firstWeekday: 2)), 1)
        XCTAssertEqual(SummaryPresentation.leadingBlanks(before: december, calendar: try calendar(firstWeekday: 1)), 2)
        XCTAssertEqual(SummaryPresentation.leadingBlanks(before: december, calendar: try calendar(firstWeekday: 3)), 0)
    }

    func testWeekOverNewYearIsNamedWithoutYears() throws {
        let calendar = Calendar.current
        let first = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28)))
        let last = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 3)))

        let name = SummaryPresentation.name(of: .week, start: first, lastDay: last)

        XCTAssertTrue(name.contains("28") && name.contains("3"))
        XCTAssertFalse(name.contains("202"))
    }

    func testWideSummaryLeavesTheTimerItsSmallestWidth() {
        XCTAssertTrue(SummaryPresentation.isWide(windowWidth: 1_080))
        XCTAssertFalse(SummaryPresentation.isWide(windowWidth: 1_079))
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

    /// The current period, unless another date is given.
    private func summary(
        _ period: SummaryPeriod, containing date: Date? = nil, sessions: [CompletedSession], now: Date, calendar: Calendar
    ) -> PeriodSummary {
        PeriodSummary(period: period, containing: date ?? now, sessions: sessions, now: now, calendar: calendar)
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
