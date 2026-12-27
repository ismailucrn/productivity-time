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
}
