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

    static func timeText(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute())
    }

    /// The start and the end of a span. From 24 hours on, the times alone would look like one day, so they get their dates.
    static func timeTexts(for span: DateInterval) -> (start: String, end: String) {
        guard span.duration >= 24 * 3_600 else { return (timeText(span.start), timeText(span.end)) }
        let style = Date.FormatStyle.dateTime.day().month().hour().minute()
        return (span.start.formatted(style), span.end.formatted(style))
    }

    /// When a session took place, or when it was completed if its start is not known.
    static func dateText(for session: CompletedSession) -> String {
        if let start = session.workPeriods?.first?.start, let end = session.workPeriods?.last?.end, start < end {
            let span = DateInterval(start: start, end: end)
            let times = timeTexts(for: span)
            if span.duration >= 24 * 3_600 { return "\(times.start) – \(times.end)" }
            if times.start != times.end {
                return "\(start.formatted(.dateTime.day().month().year())), \(times.start)–\(times.end)"
            }
        }
        return session.completedAt.formatted(.dateTime.day().month().year().hour().minute())
    }

    /// Deleting a session does not reach the copies outside the app, so the question names them.
    static func deletionMessage(for session: CompletedSession, deliveries: [DeliveryDestination: DestinationDelivery]) -> String {
        let question = "Delete \(session.titleSnapshot), \(compactDurationText(for: session.duration))? This cannot be undone."
        let places = placesWithCopies(deliveries)
        guard !places.isEmpty else { return question }
        return "\(question) \(places.count == 1 ? "The copy" : "The copies") in \(places.joined(separator: " and ")) \(places.count == 1 ? "stays" : "stay") there."
    }

    /// Editing does not reach the copies outside the app either.
    static func editingNote(deliveries: [DeliveryDestination: DestinationDelivery]) -> String? {
        let places = placesWithCopies(deliveries)
        guard !places.isEmpty else { return nil }
        return "\(places.count == 1 ? "The copy" : "The copies") in \(places.joined(separator: " and ")) \(places.count == 1 ? "keeps" : "keep") the old time."
    }

    private static func placesWithCopies(_ deliveries: [DeliveryDestination: DestinationDelivery]) -> [String] {
        DeliveryDestination.allCases.filter { destination in
            switch deliveries[destination]?.phase {
            case .delivering, .delivered: true
            case .pending, .failed, nil: false
            }
        }.map { $0 == .appleNotes ? "Apple Notes" : "Notion" }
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

    /// How full the window is during a timer, from 0 to 1. A stopwatch shows `StopwatchRings`.
    static func fillLevel(displayed: Duration, configured: Duration?) -> Double {
        guard let total = configured?.timeInterval, total > 0 else { return 0 }
        return min(1, max(0, 1 - max(0, displayed.timeInterval) / total))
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
