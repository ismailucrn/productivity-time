import Foundation

enum DeliveryStatusRole: Equatable {
    case neutral
    case progress
    case success
    case failure
}

struct DeliveryStatusPresentation: Equatable {
    let text: String
    let systemImage: String
    let role: DeliveryStatusRole
    let canRetry: Bool

    static func make(from record: DestinationDelivery?) -> Self {
        switch record?.phase {
        case .delivering:
            .init(text: "Delivering", systemImage: "arrow.triangle.2.circlepath", role: .progress, canRetry: false)
        case .delivered:
            .init(text: "Delivered", systemImage: "checkmark.circle.fill", role: .success, canRetry: false)
        case .failed:
            .init(text: "Failed", systemImage: "exclamationmark.triangle.fill", role: .failure, canRetry: true)
        case .pending, nil:
            .init(text: "Pending", systemImage: "clock", role: .neutral, canRetry: false)
        }
    }
}

enum SessionPresentation {
    static func clockText(for duration: Duration) -> String {
        let total = max(0, Int(duration.timeInterval.rounded(.down)))
        return String(format: "%02d:%02d:%02d", total / 3_600, (total / 60) % 60, total % 60)
    }

    /// The large clock leaves out hours until they are needed.
    static func largeClockText(for duration: Duration) -> String {
        let total = max(0, Int(duration.timeInterval.rounded(.down)))
        let hours = total / 3_600
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, (total / 60) % 60, total % 60)
            : String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func compactDurationText(for duration: Duration) -> String {
        let total = max(0, Int(duration.timeInterval.rounded(.down)))
        let hours = total / 3_600
        let minutes = (total / 60) % 60
        if hours > 0 { return minutes == 0 ? "\(hours) hr" : "\(hours) hr \(minutes) min" }
        if minutes > 0 { return "\(minutes) min" }
        return "\(total) sec"
    }

    static func modeText(_ mode: SessionMode) -> String {
        mode == .timer ? "Timer" : "Stopwatch"
    }

    /// Deleting a session does not reach the copies outside the app, so the question names them.
    static func deletionMessage(for session: CompletedSession, deliveries: [DeliveryDestination: DestinationDelivery]) -> String {
        let question = "Delete \(session.titleSnapshot), \(compactDurationText(for: session.duration))? This cannot be undone."
        let places = DeliveryDestination.allCases.filter { destination in
            switch deliveries[destination]?.phase {
            case .delivering, .delivered: true
            case .pending, .failed, nil: false
            }
        }.map { $0 == .appleNotes ? "Apple Notes" : "Notion" }
        guard !places.isEmpty else { return question }
        return "\(question) \(places.count == 1 ? "The copy" : "The copies") in \(places.joined(separator: " and ")) \(places.count == 1 ? "stays" : "stay") there."
    }

    static func timerStateText(_ state: TimerState) -> String {
        switch state {
        case .idle: "Ready"
        case .running: "Running"
        case .paused: "Paused"
        }
    }
}

enum TimerSecondaryAction: Equatable {
    case completeSession
    case discard
    case cancelTimer
}

enum TimerPanelPresentation {
    static let minuteRange = 1...1_440

    static func clampedMinutes(_ minutes: Int) -> Int {
        min(minuteRange.upperBound, max(minuteRange.lowerBound, minutes))
    }

    /// How full the window is, from 0 to 1. A timer fills over its configured duration, and a
    /// stopwatch fills once per hour.
    static func fillLevel(mode: SessionMode, displayed: Duration, configured: Duration?) -> Double {
        let seconds = max(0, displayed.timeInterval)
        switch mode {
        case .timer:
            guard let total = configured?.timeInterval, total > 0 else { return 0 }
            return min(1, max(0, 1 - seconds / total))
        case .stopwatch:
            return seconds.truncatingRemainder(dividingBy: 3_600) / 3_600
        }
    }

    static func configuredMinutes(from duration: Duration?, fallback: Int) -> Int {
        guard let duration else { return fallback }
        return clampedMinutes(Int((duration.timeInterval / 60).rounded()))
    }

    static func secondaryActions(for mode: SessionMode?) -> [TimerSecondaryAction] {
        switch mode {
        case .stopwatch: [.completeSession, .discard]
        case .timer: [.cancelTimer]
        case nil: []
        }
    }
}

/// The colors of the window for one activity, as 0xRRGGBB values.
struct ActivityPalette: Equatable {
    let ground: UInt32
    let fill: UInt32
    let ink: UInt32

    static let all: [ActivityPalette] = [
        .init(ground: 0xDDE7FF, fill: 0x8FB0FF, ink: 0x0B1B4D),
        .init(ground: 0xFFEACB, fill: 0xFFB84D, ink: 0x3D2200),
        .init(ground: 0xD6F4E4, fill: 0x5FD3A0, ink: 0x03301F),
        .init(ground: 0xFFDFE6, fill: 0xFF93AC, ink: 0x4A0519),
        .init(ground: 0xEBE1FF, fill: 0xC3A6FF, ink: 0x26104F),
        .init(ground: 0xD5F1FA, fill: 0x6CCBE8, ink: 0x042C3A),
        .init(ground: 0xEEF5C9, fill: 0xC3D94E, ink: 0x272E00),
        .init(ground: 0xFFE1D6, fill: 0xFF9B7A, ink: 0x451300)
    ]

    /// Used when no activity is chosen, and for sessions whose activity was deleted.
    static let neutral = ActivityPalette(ground: 0xECEDF2, fill: 0xC4C7D2, ink: 0x15151A)

    static func palette(for activity: Activity?) -> ActivityPalette {
        guard let activity, all.indices.contains(activity.colorIndex) else { return neutral }
        return all[activity.colorIndex]
    }
}
