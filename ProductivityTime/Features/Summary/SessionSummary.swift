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

/// The calendar week around a moment. A session belongs to the day it was completed on, because
/// only its completion date and duration are stored.
struct WeekSummary: Equatable {
    struct Day: Equatable, Identifiable {
        let start: Date
        let totals: SessionTotals
        var id: Date { start }
    }

    let days: [Day]
    let totals: SessionTotals
    let today: Day

    init(sessions: [CompletedSession], now: Date, calendar: Calendar) {
        let startOfToday = calendar.startOfDay(for: now)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? startOfToday
        // Calendar arithmetic, because a day is not always 24 hours long.
        let bounds = (0...7).map { offset in
            calendar.date(byAdding: .day, value: offset, to: weekStart).map(calendar.startOfDay(for:))
                ?? weekStart.addingTimeInterval(Double(offset) * 86_400)
        }
        let inWeek = sessions.filter { $0.completedAt >= bounds[0] && $0.completedAt < bounds[7] }
        let days = (0..<7).map { index in
            Day(start: bounds[index], totals: SessionTotals(sessions: inWeek.filter {
                $0.completedAt >= bounds[index] && $0.completedAt < bounds[index + 1]
            }))
        }
        self.days = days
        totals = SessionTotals(sessions: inWeek)
        today = days.last { $0.start <= now } ?? days[0]
    }
}
