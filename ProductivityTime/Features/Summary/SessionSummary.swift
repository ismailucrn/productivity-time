import Foundation

/// The time spent on each activity over a set of sessions.
struct SessionTotals: Equatable {
    struct ActivityTotal: Equatable, Identifiable {
        let id: UUID
        /// The title that the newest of the sessions was recorded with.
        let title: String
        let duration: Duration
    }

    /// Longest first.
    let activities: [ActivityTotal]
    let duration: Duration
    let sessionCount: Int

    /// Expects the newest session first, which is the order of the history.
    init(sessions: [CompletedSession]) {
        var durations = [UUID: Duration]()
        var titles = [UUID: String]()
        for session in sessions {
            durations[session.activityID, default: .zero] += session.duration
            if titles[session.activityID] == nil { titles[session.activityID] = session.titleSnapshot }
        }
        activities = durations
            .map { ActivityTotal(id: $0.key, title: titles[$0.key] ?? "", duration: $0.value) }
            .sorted {
                if $0.duration != $1.duration { return $0.duration > $1.duration }
                return ($0.title, $0.id.uuidString) < ($1.title, $1.id.uuidString)
            }
        duration = durations.values.reduce(.zero, +)
        sessionCount = sessions.count
    }

    /// The part of the total that an activity takes, from 0 to 1.
    func share(of activity: ActivityTotal) -> Double {
        duration > .zero ? activity.duration / duration : 0
    }
}

enum SummaryPeriod: CaseIterable {
    case day, week, month

    /// The period around a date.
    func interval(containing date: Date, calendar: Calendar) -> DateInterval {
        calendar.dateInterval(of: component, for: date) ?? DateInterval(start: calendar.startOfDay(for: date), duration: 86_400)
    }

    /// The start of the period that is `offset` periods away from the one that starts at `start`.
    func start(_ offset: Int, from start: Date, calendar: Calendar) -> Date {
        let date = calendar.date(byAdding: component, value: offset, to: start) ?? start
        return interval(containing: date, calendar: calendar).start
    }

    private var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }
}

/// A calendar day, week or month. A session belongs to the day it was completed on, because
/// only its completion date and duration are stored.
struct PeriodSummary: Equatable {
    struct Day: Equatable, Identifiable {
        let start: Date
        let totals: SessionTotals
        var id: Date { start }
    }

    /// The difference to the period before.
    struct Comparison: Equatable {
        /// Above zero when more was done than before.
        let difference: Duration
        let firstDay: Date
        let lastDay: Date
        let isWholePeriod: Bool
    }

    let start: Date
    let days: [Day]
    let totals: SessionTotals
    /// Nil when the period is over.
    let today: Day?
    /// A period that is still going on is compared with as many days of the one before.
    /// Nil for a day, and when there is nothing to compare with.
    let comparison: Comparison?
    /// Whether any session was completed before this period.
    let hasEarlierSessions: Bool
    /// Only for a day. Nil when none of its sessions has times.
    let timeline: DayTimeline?
    /// Only for a week or a month. Nil when none of its sessions has times.
    let workingHours: WorkingHours?

    init(period: SummaryPeriod, containing date: Date, sessions: [CompletedSession], now: Date, calendar: Calendar) {
        let interval = period.interval(containing: date, calendar: calendar)
        let inPeriod = sessions.filter { $0.completedAt >= interval.start && $0.completedAt < interval.end }
        let sessionsByDay = Dictionary(grouping: inPeriod) { calendar.startOfDay(for: $0.completedAt) }
        let days = Self.dayStarts(in: interval, calendar: calendar).map {
            Day(start: $0, totals: SessionTotals(sessions: sessionsByDay[$0] ?? []))
        }
        let isCurrent = now >= interval.start && now < interval.end
        let totals = SessionTotals(sessions: inPeriod)

        start = interval.start
        self.days = days
        self.totals = totals
        today = isCurrent ? days.last { $0.start <= now } : nil
        hasEarlierSessions = sessions.contains { $0.completedAt < interval.start }
        timeline = period == .day ? DayTimeline(sessions: inPeriod) : nil
        workingHours = period == .day ? nil : WorkingHours(sessions: inPeriod, calendar: calendar)

        let elapsedDays = isCurrent ? days.count { $0.start <= now } : .max
        comparison = period == .day ? nil : Self.comparison(
            of: totals.duration,
            with: period.interval(containing: period.start(-1, from: interval.start, calendar: calendar), calendar: calendar),
            dayLimit: elapsedDays,
            sessions: sessions,
            calendar: calendar
        )
    }

    private static func comparison(
        of duration: Duration, with previous: DateInterval, dayLimit: Int, sessions: [CompletedSession], calendar: Calendar
    ) -> Comparison? {
        let days = dayStarts(in: previous, calendar: calendar)
        let isWholePeriod = dayLimit >= days.count
        let end = isWholePeriod ? previous.end : days[dayLimit]
        let compared = sessions.filter { $0.completedAt >= previous.start && $0.completedAt < end }
        guard !compared.isEmpty else { return nil }
        return Comparison(
            difference: duration - compared.reduce(.zero) { $0 + $1.duration },
            firstDay: days[0],
            lastDay: isWholePeriod ? days[days.count - 1] : days[dayLimit - 1],
            isWholePeriod: isWholePeriod
        )
    }

    private static func dayStarts(in interval: DateInterval, calendar: Calendar) -> [Date] {
        var starts = [interval.start]
        // Calendar arithmetic, because a day is not always 24 hours long.
        while let next = calendar.date(byAdding: .day, value: starts.count, to: interval.start).map(calendar.startOfDay(for:)),
              next < interval.end {
            starts.append(next)
        }
        return starts
    }
}

/// When the sessions of a day took place, from the first start to the last end.
struct DayTimeline: Equatable {
    struct Part: Equatable {
        let activityID: UUID
        let period: DateInterval
    }

    /// Earliest first.
    let parts: [Part]
    let span: DateInterval

    init?(sessions: [CompletedSession]) {
        parts = sessions
            .flatMap { session in (session.workPeriods ?? []).map { Part(activityID: session.activityID, period: $0) } }
            .sorted { $0.period.start < $1.period.start }
        guard let start = parts.first?.period.start, let end = parts.map(\.period.end).max(), start < end else { return nil }
        span = DateInterval(start: start, end: end)
    }

    /// Where a part starts and how long it is, as parts of the whole line.
    func place(of part: Part) -> (start: Double, length: Double) {
        (part.period.start.timeIntervalSince(span.start) / span.duration, part.period.duration / span.duration)
    }
}

/// How the work of several days spreads over the hours of the day.
struct WorkingHours: Equatable {
    /// With fewer days, a habit cannot be told from chance.
    static let fewestDays = 5
    /// Less than this does not count as work in an hour.
    private static let shortestWork: TimeInterval = 15 * 60

    /// The seconds of work in each of the 24 hours.
    let seconds: [TimeInterval]
    /// Up to two ranges of hours with work on at least half of the days that have any, in the order of the day.
    /// A range over midnight ends after 24.
    let usualRanges: [Range<Int>]

    init?(sessions: [CompletedSession], calendar: Calendar) {
        var days = [Date: [TimeInterval]]()
        for period in sessions.flatMap({ $0.workPeriods ?? [] }) {
            var date = period.start
            while date < period.end, let hour = calendar.dateInterval(of: .hour, for: date), hour.end > date {
                let end = min(hour.end, period.end)
                days[calendar.startOfDay(for: date), default: Array(repeating: 0, count: 24)][calendar.component(.hour, from: date)]
                    += end.timeIntervalSince(date)
                date = end
            }
        }
        guard !days.isEmpty else { return nil }
        let seconds = (0..<24).map { hour in days.values.reduce(0) { $0 + $1[hour] } }
        self.seconds = seconds
        usualRanges = days.count < Self.fewestDays ? [] : Self.longestRanges(
            of: (0..<24).filter { hour in days.values.count { $0[hour] >= Self.shortestWork } * 2 >= days.count },
            seconds: seconds
        )
    }

    func isUsual(_ hour: Int) -> Bool {
        usualRanges.contains { $0.contains(hour) || $0.contains(hour + 24) }
    }

    /// The hours worth showing. The early morning is left out unless there was work in it.
    var shownHours: Range<Int> {
        seconds[..<6].contains { $0 > 0 } ? 0..<24 : 6..<24
    }

    private static func longestRanges(of hours: [Int], seconds: [TimeInterval]) -> [Range<Int>] {
        var ranges = [Range<Int>]()
        for hour in hours {
            if let last = ranges.last, last.upperBound == hour {
                ranges[ranges.count - 1] = last.lowerBound..<(hour + 1)
            } else {
                ranges.append(hour..<(hour + 1))
            }
        }
        if ranges.count > 1, let first = ranges.first, let last = ranges.last, first.lowerBound == 0, last.upperBound == 24 {
            ranges.removeFirst()
            ranges[ranges.count - 1] = last.lowerBound..<(24 + first.upperBound)
        }
        let work = { (range: Range<Int>) in range.reduce(0) { $0 + seconds[$1 % 24] } }
        return ranges.sorted { work($0) > work($1) }.prefix(2).sorted { $0.lowerBound < $1.lowerBound }
    }
}

/// The totals of a few periods in a row, around the one that is shown.
struct PeriodTrend: Equatable {
    struct Item: Equatable {
        let start: Date
        let duration: Duration
        /// False before the first recorded session.
        let hasHistory: Bool
    }

    let items: [Item]
    let endsNow: Bool

    init(period: SummaryPeriod, shownStart: Date, sessions: [CompletedSession], now: Date, calendar: Calendar, count: Int = 6) {
        let current = period.interval(containing: now, calendar: calendar).start
        // Leaves up to two later periods in sight.
        let last = min(current, period.start(2, from: shownStart, calendar: calendar))
        let firstSession = sessions.map(\.completedAt).min()
        items = (0..<count).reversed().map { offset in
            let interval = period.interval(containing: period.start(-offset, from: last, calendar: calendar), calendar: calendar)
            return Item(
                start: interval.start,
                duration: sessions
                    .filter { $0.completedAt >= interval.start && $0.completedAt < interval.end }
                    .reduce(.zero) { $0 + $1.duration },
                hasHistory: firstSession.map { $0 < interval.end } ?? false
            )
        }
        endsNow = last == current
    }
}
