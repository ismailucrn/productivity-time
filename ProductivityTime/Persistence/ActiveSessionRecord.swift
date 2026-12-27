import Foundation
import SwiftData

@Model
final class ActiveSessionRecord {
    @Attribute(.unique) var singletonKey: String
    var id: UUID
    var activityID: UUID
    var titleSnapshot: String
    var modeRawValue: String
    var configuredDurationSeconds: TimeInterval?
    var durationSeconds: TimeInterval
    var stateRawValue: String
    /// Optional, because stores created before it have none.
    var undecidedSleepSeconds: TimeInterval?
    var undecidedSleepPeriodsData: Data?
    var workPeriodsData: Data?

    init(snapshot: ActiveSessionSnapshot) {
        singletonKey = "active-session"
        id = snapshot.id
        activityID = snapshot.activityID
        titleSnapshot = snapshot.titleSnapshot
        modeRawValue = snapshot.mode.rawValue
        configuredDurationSeconds = snapshot.configuredDuration?.timeInterval
        durationSeconds = snapshot.duration.timeInterval
        stateRawValue = Self.rawValue(of: snapshot.state)
        undecidedSleepSeconds = snapshot.undecidedSleep.timeInterval
        undecidedSleepPeriodsData = StoredPeriods.data(from: snapshot.undecidedSleepPeriods)
        workPeriodsData = StoredPeriods.data(from: snapshot.workPeriods)
    }

    /// Changes the one stored record in place, because its key has to stay unique.
    func update(from snapshot: ActiveSessionSnapshot) {
        id = snapshot.id
        activityID = snapshot.activityID
        titleSnapshot = snapshot.titleSnapshot
        modeRawValue = snapshot.mode.rawValue
        configuredDurationSeconds = snapshot.configuredDuration?.timeInterval
        durationSeconds = snapshot.duration.timeInterval
        stateRawValue = Self.rawValue(of: snapshot.state)
        undecidedSleepSeconds = snapshot.undecidedSleep.timeInterval
        undecidedSleepPeriodsData = StoredPeriods.data(from: snapshot.undecidedSleepPeriods)
        workPeriodsData = StoredPeriods.data(from: snapshot.workPeriods)
    }

    private static func rawValue(of state: TimerState) -> String {
        switch state {
        case .idle: "idle"
        case .running: "running"
        case .paused: "paused"
        }
    }

    var snapshot: ActiveSessionSnapshot {
        let state: TimerState = switch stateRawValue {
        case "running": .running
        case "paused": .paused
        default: .idle
        }
        return ActiveSessionSnapshot(
            id: id,
            activityID: activityID,
            titleSnapshot: titleSnapshot,
            mode: SessionMode(rawValue: modeRawValue) ?? .stopwatch,
            configuredDuration: configuredDurationSeconds.map(Duration.seconds),
            duration: .seconds(durationSeconds),
            state: state,
            undecidedSleep: .seconds(undecidedSleepSeconds ?? 0),
            undecidedSleepPeriods: StoredPeriods.periods(from: undecidedSleepPeriodsData) ?? [],
            workPeriods: StoredPeriods.periods(from: workPeriodsData)
        )
    }
}
