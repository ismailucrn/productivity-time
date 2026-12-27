import Foundation

#if DEBUG
@MainActor
enum UITestAppModelFactory {
    static let sessionID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    static func makeIfRequested(arguments: [String] = ProcessInfo.processInfo.arguments) throws -> AppModel? {
        guard arguments.contains("--ui-test-fixture") else { return nil }

        let store = try SwiftDataStore(container: SwiftDataStore.makeInMemoryContainer())
        if arguments.contains("mixed-history") {
            let activity = try store.createActivity(named: ActivityName("Writing"), createdAt: Date(timeIntervalSince1970: 1_704_067_000))
            let session = CompletedSession(
                id: sessionID,
                activityID: activity.id,
                titleSnapshot: "Writing",
                mode: .timer,
                duration: .seconds(1_500),
                completedAt: Date(timeIntervalSince1970: 1_704_067_200),
                deliveryState: .pending
            )
            try store.saveCompleted(session)
            _ = try store.claimDelivery(sessionID: session.id, destination: .appleNotes, at: Date(timeIntervalSince1970: 1_704_067_201))
            try store.markDeliverySucceeded(sessionID: session.id, destination: .appleNotes)
            _ = try store.claimDelivery(sessionID: session.id, destination: .notion, at: Date(timeIntervalSince1970: 1_704_067_201))
            try store.markDeliveryFailed(sessionID: session.id, destination: .notion, errorCategory: "network", retryNotBefore: nil)
        }

        let pausedStopwatch = "paused-stopwatch="
        if let argument = arguments.first(where: { $0.hasPrefix(pausedStopwatch) }), let seconds = Int(argument.dropFirst(pausedStopwatch.count)) {
            let slept = "slept="
            let sleep = arguments.first { $0.hasPrefix(slept) }.flatMap { Int($0.dropFirst(slept.count)) } ?? 0
            try addPausedStopwatch(seconds: seconds, sleep: sleep, to: store)
        }

        if arguments.contains("summary-sessions") { try addSessionsForSummary(to: store) }

        let model = AppModel(
            repository: store,
            clock: ContinuousMonotonicClock(),
            refreshScheduler: TaskRefreshScheduler(),
            deliveryCoordinator: UITestNoopDeliveryCoordinator(),
            credentialStore: UITestMemoryCredentials()
        )
        try model.loadPersistedState()
        return model
    }

    /// A session to resume, given as "paused-stopwatch=<seconds>", of which the Mac slept "slept=<seconds>".
    private static func addPausedStopwatch(seconds: Int, sleep: Int, to store: SwiftDataStore) throws {
        let activity = try store.createActivity(named: ActivityName("Writing"), createdAt: Date(timeIntervalSince1970: 1_704_067_000))
        try store.saveActive(ActiveSessionSnapshot(
            id: sessionID,
            activityID: activity.id,
            titleSnapshot: activity.name.value,
            mode: .stopwatch,
            configuredDuration: nil,
            duration: .seconds(seconds),
            state: .paused,
            undecidedSleep: .seconds(sleep)
        ))
    }

    /// Sessions on each day since the start of the month before last, with the same total today whenever it runs.
    private static func addSessionsForSummary(to store: SwiftDataStore) throws {
        let names = ["Writing", "Deep Work", "Reading", "Design"]
        let activities = try names.enumerated().map { index, name in
            try store.createActivity(named: ActivityName(name), createdAt: Date(timeIntervalSince1970: 1_704_067_000 + Double(index)))
        }
        let earlierMinutes = [[60, 90, 30, 0], [45, 120, 0, 40], [0, 60, 45, 75], [0, 0, 0, 0], [30, 45, 0, 0]]
        let calendar = Calendar.current
        let now = Date.now
        let today = calendar.startOfDay(for: now)
        let month = SummaryPeriod.month.interval(containing: now, calendar: calendar).start
        var day = SummaryPeriod.month.start(-2, from: month, calendar: calendar)
        var index = 0
        while day <= today {
            let isToday = day == today
            let minutes = isToday ? [50, 95, 25, 0] : earlierMinutes[index % earlierMinutes.count]
            for (place, (activity, minutes)) in zip(activities, minutes).enumerated() where minutes > 0 {
                try store.saveCompleted(CompletedSession(
                    id: UUID(),
                    activityID: activity.id,
                    titleSnapshot: activity.name.value,
                    mode: .stopwatch,
                    duration: .seconds(minutes * 60),
                    completedAt: isToday ? now : day.addingTimeInterval(43_200),
                    deliveryState: .pending,
                    workPeriods: workPeriods(of: place, minutes: Double(minutes), on: day)
                ))
            }
            index += 1
            day = SummaryPeriod.day.start(1, from: day, calendar: calendar)
        }
    }

    /// Writing in the morning, Deep Work around noon with a break, Reading in the evening and Design in the afternoon.
    private static func workPeriods(of place: Int, minutes: Double, on day: Date) -> [DateInterval] {
        let start = day.addingTimeInterval([9, 10.5, 20, 14.5][place] * 3_600)
        guard place == 1 else { return [DateInterval(start: start, duration: minutes * 60)] }
        let half = minutes * 30
        return [DateInterval(start: start, duration: half), DateInterval(start: start.addingTimeInterval(half + 900), duration: half)]
    }
}

@MainActor private final class UITestNoopDeliveryCoordinator: DeliveryCoordinating {
    func deliverPending(destination: DeliveryDestination) async -> [DeliveryAttemptResult] { [] }
    func deliverAllPending() async -> [DeliveryAttemptResult] { [] }
    func retry(sessionID: UUID, destination: DeliveryDestination) async -> DeliveryAttemptResult {
        .init(sessionID: sessionID, destination: destination, outcome: .skipped)
    }
}

private final class UITestMemoryCredentials: NotionCredentialStore, @unchecked Sendable {
    func readToken() throws -> Data? { nil }
    func writeToken(_ token: Data) throws {}
    func removeToken() throws {}
}
#endif
