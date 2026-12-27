import Foundation

@MainActor
final class TimerEngine {
    let mode: TimerMode
    private let clock: any MonotonicClock

    private(set) var state: TimerState = .idle
    private var stopwatchAccumulated: Duration = .zero
    private var stopwatchSegmentStartedAt: Duration?
    private var timerRemaining: Duration
    private var timerDeadline: Duration?
    private var timerCompletionDate: Date?
    /// The periods that a pause or the end has closed. Nil when they are not known.
    private var closedPeriods: [DateInterval]? = []
    private var periodStart: Date?

    init(mode: TimerMode, clock: any MonotonicClock) {
        self.mode = mode
        self.clock = clock

        switch mode {
        case .stopwatch:
            timerRemaining = .zero
        case let .timer(configured):
            timerRemaining = configured
        }
    }

    init(mode: TimerMode, clock: any MonotonicClock, restoredDuration: Duration, workPeriods: [DateInterval]?, state: TimerState) {
        self.mode = mode
        self.clock = clock
        self.state = state
        closedPeriods = workPeriods

        switch mode {
        case .stopwatch:
            stopwatchAccumulated = restoredDuration
            stopwatchSegmentStartedAt = nil
            timerRemaining = .zero
        case .timer:
            timerRemaining = restoredDuration
            timerDeadline = nil
        }
    }

    var displayDuration: Duration {
        switch mode {
        case .stopwatch:
            guard let stopwatchSegmentStartedAt else {
                return stopwatchAccumulated
            }
            return stopwatchAccumulated + (clock.now - stopwatchSegmentStartedAt)
        case .timer:
            guard let timerDeadline else {
                return timerRemaining
            }
            return max(.zero, timerDeadline - clock.now)
        }
    }

    /// When the time was spent, without the pauses. Stays available after the end, until the next start.
    var workPeriods: [DateInterval]? {
        guard let closedPeriods else { return nil }
        guard let periodStart else { return closedPeriods }
        // Measured on the monotonic clock, so that a change of the system time does not stretch it.
        let elapsed: Duration = switch mode {
        case .stopwatch: stopwatchSegmentStartedAt.map { clock.now - $0 } ?? .zero
        case .timer: timerRemaining - displayDuration
        }
        guard elapsed > .zero else { return closedPeriods }
        return closedPeriods + [DateInterval(start: periodStart, duration: elapsed.timeInterval)]
    }

    /// Has to come before the change that stops the time.
    private func closePeriod() {
        closedPeriods = workPeriods
        periodStart = nil
    }

    func start() -> TimerTransition {
        guard state == .idle else {
            return .none
        }

        switch mode {
        case .stopwatch:
            stopwatchAccumulated = .zero
            stopwatchSegmentStartedAt = clock.now
        case let .timer(configured):
            timerRemaining = configured
            setTimerDeadline(for: configured)
        }
        closedPeriods = []
        periodStart = clock.date
        state = .running
        return .stateChanged(.running)
    }

    func pause() -> TimerTransition {
        guard state == .running else {
            return .none
        }

        switch mode {
        case .stopwatch:
            closePeriod()
            stopwatchAccumulated = displayDuration
            stopwatchSegmentStartedAt = nil
        case .timer:
            if let completion = completeTimerIfDue() {
                return completion
            }
            closePeriod()
            timerRemaining = displayDuration
            timerDeadline = nil
            timerCompletionDate = nil
        }
        state = .paused
        return .stateChanged(.paused)
    }

    func resume() -> TimerTransition {
        guard state == .paused else {
            return .none
        }

        switch mode {
        case .stopwatch:
            stopwatchSegmentStartedAt = clock.now
        case .timer:
            setTimerDeadline(for: timerRemaining)
        }
        periodStart = clock.date
        state = .running
        return .stateChanged(.running)
    }

    func reset() -> TimerTransition {
        switch mode {
        case .stopwatch:
            let elapsed = displayDuration
            let wasActive = state != .idle
            closePeriod()
            stopwatchAccumulated = .zero
            stopwatchSegmentStartedAt = nil
            state = .idle

            guard wasActive, elapsed > .zero else {
                return .none
            }
            return .completion(TimerCompletion(duration: elapsed, completedAt: clock.date))
        case let .timer(configured):
            if let completion = completeTimerIfDue() {
                return completion
            }
            guard state != .idle else {
                return .none
            }
            timerRemaining = configured
            timerDeadline = nil
            timerCompletionDate = nil
            state = .idle
            return .stateChanged(.idle)
        }
    }

    func cancel() -> TimerTransition {
        switch mode {
        case .stopwatch:
            guard state != .idle else {
                return .none
            }
            stopwatchAccumulated = .zero
            stopwatchSegmentStartedAt = nil
            state = .idle
            return .stateChanged(.idle)
        case .timer:
            return reset()
        }
    }

    /// Takes time out of an active stopwatch, such as time during which the Mac slept.
    func takeOut(_ duration: Duration, during periods: [DateInterval]) {
        guard mode == .stopwatch, state != .idle else { return }
        closePeriod()
        closedPeriods = closedPeriods?.removing(periods)
        let elapsed = displayDuration
        stopwatchAccumulated = elapsed - min(max(.zero, duration), elapsed)
        if state == .running {
            stopwatchSegmentStartedAt = clock.now
            periodStart = clock.date
        }
    }

    func completeIfDue() -> TimerTransition {
        completeTimerIfDue() ?? .none
    }

    private func completeTimerIfDue() -> TimerTransition? {
        guard case let .timer(configured) = mode,
              state == .running,
              displayDuration <= .zero,
              let timerCompletionDate
        else {
            return nil
        }

        closePeriod()
        timerRemaining = .zero
        timerDeadline = nil
        self.timerCompletionDate = nil
        state = .idle
        return .completion(TimerCompletion(duration: configured, completedAt: timerCompletionDate))
    }

    private func setTimerDeadline(for duration: Duration) {
        timerDeadline = clock.now + duration
        timerCompletionDate = clock.date.addingTimeInterval(duration.timeInterval)
    }
}
