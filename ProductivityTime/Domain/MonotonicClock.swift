import Foundation

protocol MonotonicClock: AnyObject {
    var now: Duration { get }
    var date: Date { get }
    /// How long the Mac has been asleep since a fixed moment. Only differences are meaningful.
    var asleep: Duration { get }
}

final class ContinuousMonotonicClock: MonotonicClock {
    private let clock: ContinuousClock
    private let referenceInstant: ContinuousClock.Instant
    /// Unlike `ContinuousClock`, `SuspendingClock` stands still while the Mac sleeps.
    private let awakeReferenceInstant: SuspendingClock.Instant

    init() {
        let clock = ContinuousClock()
        self.clock = clock
        referenceInstant = clock.now
        awakeReferenceInstant = SuspendingClock().now
    }

    var now: Duration {
        referenceInstant.duration(to: clock.now)
    }

    var date: Date {
        Date()
    }

    var asleep: Duration {
        now - awakeReferenceInstant.duration(to: SuspendingClock().now)
    }
}

extension Duration {
    var timeInterval: TimeInterval {
        let components = self.components
        return TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1_000_000_000_000_000_000
    }
}
