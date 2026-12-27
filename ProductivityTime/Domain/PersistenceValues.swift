import Foundation

struct Activity: Equatable, Sendable, Identifiable {
    let id: UUID
    let name: ActivityName
    let createdAt: Date
    let isPinned: Bool
    let colorIndex: Int

    init(id: UUID, name: ActivityName, createdAt: Date, isPinned: Bool = false, colorIndex: Int = 0) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.colorIndex = colorIndex
    }
}

enum ActivityColorAssignment {
    static let colorCount = 8

    /// Picks the least used color, so that colors repeat only once all of them are taken.
    static func nextIndex(used: [Int]) -> Int {
        var counts = Array(repeating: 0, count: colorCount)
        for index in used where counts.indices.contains(index) { counts[index] += 1 }
        return counts.indices.min { (counts[$0], $0) < (counts[$1], $1) } ?? 0
    }
}

enum SessionMode: String, Equatable, Sendable {
    case stopwatch
    case timer
}

enum DeliveryState: Equatable, Sendable {
    case pending
    case delivering
    case delivered
    case failed(errorCategory: String)
}

struct CompletedSession: Equatable, Sendable, Identifiable {
    let id: UUID
    let activityID: UUID
    let titleSnapshot: String
    let mode: SessionMode
    let duration: Duration
    let completedAt: Date
    let deliveryState: DeliveryState
    /// When the time was spent, without the breaks. Nil for sessions recorded before this was kept.
    var workPeriods: [DateInterval]?

    /// The work periods after a correction of the time. A session that only moves keeps its breaks.
    func workPeriods(changedTo newDuration: Duration, completedAt newCompletedAt: Date) -> [DateInterval]? {
        guard let workPeriods else { return nil }
        guard newDuration == duration else { return [DateInterval(newDuration, before: newCompletedAt)] }
        let shift = newCompletedAt.timeIntervalSince(completedAt)
        return workPeriods.map { DateInterval(start: $0.start.addingTimeInterval(shift), duration: $0.duration) }
    }
}

extension DateInterval {
    init(_ duration: Duration, before end: Date) {
        let seconds = max(0, duration.timeInterval)
        self.init(start: end.addingTimeInterval(-seconds), duration: seconds)
    }
}

extension [DateInterval] {
    func removing(_ removed: [DateInterval]) -> [DateInterval] {
        removed.reduce(self) { periods, gap in
            periods.flatMap { period -> [DateInterval] in
                guard period.end > gap.start, period.start < gap.end else { return [period] }
                var rest = [DateInterval]()
                if period.start < gap.start { rest.append(DateInterval(start: period.start, end: gap.start)) }
                if period.end > gap.end { rest.append(DateInterval(start: gap.end, end: period.end)) }
                return rest
            }
        }
    }
}

struct ActiveSessionSnapshot: Equatable, Sendable, Identifiable {
    let id: UUID
    let activityID: UUID
    let titleSnapshot: String
    let mode: SessionMode
    let configuredDuration: Duration?
    let duration: Duration
    let state: TimerState
    /// Time in `duration` that the Mac slept, while the user has not decided whether to keep it.
    var undecidedSleep: Duration = .zero
    var undecidedSleepPeriods: [DateInterval] = []
    /// When the time in `duration` was spent. Nil for a session stored before this was kept.
    var workPeriods: [DateInterval]?
}
