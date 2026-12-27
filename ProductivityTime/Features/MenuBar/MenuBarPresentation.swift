import Foundation

enum MenuBarAction: Equatable {
    case pause
    case resume
    case completeSession
    /// These two replace `completeSession` while the time the Mac slept is undecided.
    case completeWithoutSleep(Duration)
    case completeWithSleep(Duration)
    case discard
    case cancelTimer

    var title: String {
        switch self {
        case .pause: "Pause"
        case .resume: "Resume"
        case .completeSession: "Complete Session"
        case let .completeWithoutSleep(sleep): "Complete Without \(SessionPresentation.compactDurationText(for: sleep)) of Sleep"
        case let .completeWithSleep(sleep): "Complete With \(SessionPresentation.compactDurationText(for: sleep)) of Sleep"
        case .discard: "Discard"
        case .cancelTimer: "Cancel Timer"
        }
    }
}

/// What the menu bar item shows for the active session. There is no item without one.
struct MenuBarPresentation: Equatable {
    let sessionID: UUID
    let clockText: String
    let systemImage: String
    let header: String
    let accessibilityLabel: String
    let actions: [MenuBarAction]

    static func make(session: ActiveSessionPresentation?, duration: Duration) -> Self? {
        guard let session, session.state != .idle else { return nil }
        let isPaused = session.state == .paused
        let mode = SessionPresentation.modeText(session.mode)
        let state = SessionPresentation.timerStateText(session.state)
        let clockText = clockText(for: duration)
        let secondaryActions: [MenuBarAction] = TimerPanelPresentation.secondaryActions(for: session.mode).flatMap { action -> [MenuBarAction] in
            switch action {
            case .completeSession:
                session.offeredSleep > .zero
                    ? [.completeWithoutSleep(session.offeredSleep), .completeWithSleep(session.offeredSleep)]
                    : [.completeSession]
            case .discard: [.discard]
            case .cancelTimer: [.cancelTimer]
            }
        }
        return Self(
            sessionID: session.id,
            clockText: clockText,
            systemImage: isPaused ? "pause.fill" : (session.mode == .timer ? "timer" : "stopwatch"),
            header: "\(session.title) (\(mode), \(state))",
            accessibilityLabel: "\(session.title), \(mode), \(state), \(clockText)",
            actions: [isPaused ? .resume : .pause] + secondaryActions
        )
    }

    /// Menu bar space is scarce, so hours appear only when they are needed.
    static func clockText(for duration: Duration) -> String {
        let total = max(0, Int(duration.timeInterval.rounded(.down)))
        let hours = total / 3_600
        let minutes = (total / 60) % 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}
