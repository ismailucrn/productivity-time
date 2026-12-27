import Combine
import Foundation

@MainActor
protocol RefreshTask: AnyObject { func cancel() }

@MainActor
protocol RefreshScheduling {
    /// Repeats at a fixed rhythm that starts after `first`, however long each run takes.
    func scheduleRepeating(after first: Duration, every interval: Duration, action: @escaping @MainActor () -> Void) -> any RefreshTask
    /// Repeats for saving the running session, which goes on while the counter is hidden.
    func scheduleCheckpoints(every interval: Duration, action: @escaping @MainActor () -> Void) -> any RefreshTask
    func scheduleDeadline(after duration: Duration, action: @escaping @MainActor () -> Void) -> any RefreshTask
}

@MainActor
final class TaskRefreshScheduler: RefreshScheduling {
    func scheduleRepeating(after first: Duration, every interval: Duration, action: @escaping @MainActor () -> Void) -> any RefreshTask {
        let clock = ContinuousClock()
        let start = clock.now + first
        return ScheduledTask {
            var next = start
            while !Task.isCancelled {
                guard (try? await Task.sleep(until: next, clock: clock)) != nil else { return }
                guard !Task.isCancelled else { return }
                await action()
                // Counting from the planned time keeps delays from adding up. Times that have
                // already passed, as after the Mac slept, are left out.
                let missed = max(0, Int((next.duration(to: clock.now) / interval).rounded(.down)))
                next += interval * (missed + 1)
            }
        }
    }

    func scheduleCheckpoints(every interval: Duration, action: @escaping @MainActor () -> Void) -> any RefreshTask {
        scheduleRepeating(after: interval, every: interval, action: action)
    }

    func scheduleDeadline(after duration: Duration, action: @escaping @MainActor () -> Void) -> any RefreshTask {
        ScheduledTask {
            guard (try? await Task.sleep(for: duration)) != nil else { return }
            guard !Task.isCancelled else { return }
            await action()
        }
    }
}

private final class ScheduledTask: RefreshTask {
    private let task: Task<Void, Never>

    init(operation: @escaping @Sendable () async -> Void) { task = Task(operation: operation) }
    func cancel() { task.cancel() }
}

enum AppModelError: Error, Equatable {
    case activeSessionAlreadyExists
    case activityNotFound
    case noActiveSession
    case invalidSessionDuration
    case sessionEndsInTheFuture
}

@MainActor
protocol AppPreferences: AnyObject {
    var notesTargetName: String { get set }
    var notionDataSourceID: String { get set }
}

@MainActor
final class UserDefaultsAppPreferences: AppPreferences {
    static let defaultNotesTargetName = "Productivity Time Sessions"

    private enum Key {
        static let notesTargetName = "notesTargetName"
        static let notionDataSourceID = "notionDataSourceID"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var notesTargetName: String {
        get {
            let trimmed = defaults.string(forKey: Key.notesTargetName)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? Self.defaultNotesTargetName : trimmed
        }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.notesTargetName) }
    }

    var notionDataSourceID: String {
        get { defaults.string(forKey: Key.notionDataSourceID)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.notionDataSourceID) }
    }
}

struct ActiveSessionPresentation: Equatable, Identifiable {
    let id: UUID
    let activityID: UUID
    let title: String
    let mode: SessionMode
    let state: TimerState
    let configuredDuration: Duration?
    /// Time the Mac slept during this stopwatch, offered for taking out. Zero when there is nothing to offer.
    var offeredSleep: Duration = .zero
}

enum ConnectionTestState: Equatable { case idle, testing, succeeded, failed }

/// The time on the clock of the active session.
///
/// It changes every second, so it is apart from the model. Only the views that show it are updated then.
@MainActor
final class SessionCounter: ObservableObject {
    @Published fileprivate(set) var duration: Duration = .zero
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var activeSession: ActiveSessionPresentation?
    @Published private(set) var activities: [Activity] = []
    @Published private(set) var completedSessions: [CompletedSession] = []
    @Published private(set) var restorableSession: ActiveSessionSnapshot?
    @Published private(set) var lastError: String?
    @Published private(set) var selectedActivityID: UUID?
    @Published private(set) var deliveryRecordsBySessionID: [UUID: [DeliveryDestination: DestinationDelivery]] = [:]
    @Published private(set) var notesTargetName: String
    @Published private(set) var notionDataSourceID: String
    @Published private(set) var isNotionTokenConfigured = false
    @Published private(set) var notesConnectionTestState: ConnectionTestState = .idle
    @Published private(set) var notionConnectionTestState: ConnectionTestState = .idle
    @Published private(set) var notificationAuthorizationState: NotificationAuthorizationState = .notDetermined

    let counter = SessionCounter()
    /// Views that show this have to observe `counter`.
    var displayedDuration: Duration { counter.duration }

    private let repository: any SessionRepository
    private let clock: any MonotonicClock
    private let refreshScheduler: any RefreshScheduling
    private let deliveryCoordinator: any DeliveryCoordinating
    private let notificationScheduler: any NotificationScheduling
    private let preferences: any AppPreferences
    private let credentialStore: any NotionCredentialStore
    private let notesSink: any NotesSessionSink
    private let notionSink: any NotionSessionSink
    private var runtime: ActiveRuntime?
    private var sleepStart: SleepStart?
    private var counterVisible = true
    private var menuBarCounterEnabled = false
    private var counterTask: (any RefreshTask)?
    private var deadlineTask: (any RefreshTask)?
    private var checkpointTask: (any RefreshTask)?
    private var didRecoverInterruptedDeliveries = false
    private var notificationGeneration = 0
    private var notificationChangesInProgress = 0
    private var notesConnectionTestTask: Task<Void, Never>?
    private var notionConnectionTestTask: Task<Void, Never>?
    private var notesConnectionTestGeneration = 0
    private var notionConnectionTestGeneration = 0

    init() {
        do {
            repository = try SwiftDataStore(container: SwiftDataStore.makeInMemoryContainer())
        } catch {
            fatalError("Unable to initialize the in-memory session store: \(error)")
        }
        clock = ContinuousMonotonicClock()
        refreshScheduler = TaskRefreshScheduler()
        let preferences = UserDefaultsAppPreferences()
        self.preferences = preferences
        notesTargetName = preferences.notesTargetName
        notionDataSourceID = preferences.notionDataSourceID
        let credentials = KeychainNotionCredentialStore()
        credentialStore = credentials
        notesSink = AppleNotesAdapter()
        notionSink = NotionAPIClient(credentials: credentials)
        notificationScheduler = UserNotificationScheduler()
        deliveryCoordinator = DeliveryCoordinator(
            repository: repository,
            notes: notesSink,
            notion: notionSink,
            notesTarget: { NotesTarget(noteName: preferences.notesTargetName) },
            notionConfiguration: { NotionConfiguration(dataSourceID: preferences.notionDataSourceID) },
            isNotionSetUp: { !preferences.notionDataSourceID.isEmpty && Self.hasStoredToken(credentials) }
        )
        isNotionTokenConfigured = Self.hasStoredToken(credentials)
    }

    init(
        repository: any SessionRepository,
        clock: any MonotonicClock,
        refreshScheduler: any RefreshScheduling,
        deliveryCoordinator: (any DeliveryCoordinating)? = nil,
        notificationScheduler: any NotificationScheduling = UserNotificationScheduler(),
        preferences: any AppPreferences = UserDefaultsAppPreferences(),
        credentialStore: any NotionCredentialStore = KeychainNotionCredentialStore(),
        notesSink: any NotesSessionSink = AppleNotesAdapter(),
        notionSink: any NotionSessionSink = NotionAPIClient()
    ) {
        self.repository = repository
        self.clock = clock
        self.refreshScheduler = refreshScheduler
        self.preferences = preferences
        self.credentialStore = credentialStore
        self.notesSink = notesSink
        self.notionSink = notionSink
        self.notificationScheduler = notificationScheduler
        self.deliveryCoordinator = deliveryCoordinator ?? DeliveryCoordinator(
            repository: repository,
            notes: notesSink,
            notion: notionSink,
            notesTarget: { NotesTarget(noteName: preferences.notesTargetName) },
            notionConfiguration: { NotionConfiguration(dataSourceID: preferences.notionDataSourceID) },
            isNotionSetUp: { !preferences.notionDataSourceID.isEmpty && Self.hasStoredToken(credentialStore) }
        )
        notesTargetName = preferences.notesTargetName
        notionDataSourceID = preferences.notionDataSourceID
        isNotionTokenConfigured = Self.hasStoredToken(credentialStore)
    }

    static func applicationModel() -> AppModel {
#if DEBUG
        do {
            if let fixture = try UITestAppModelFactory.makeIfRequested() {
                return fixture
            }
        } catch {
            fatalError("Unable to initialize the UI test fixture: \(error)")
        }
#endif
        do {
            let repository = try SwiftDataStore(container: SwiftDataStore.makeApplicationContainer())
            let preferences = UserDefaultsAppPreferences()
            let credentials = KeychainNotionCredentialStore()
            let notes = AppleNotesAdapter()
            let notion = NotionAPIClient(credentials: credentials)
            return AppModel(
                repository: repository,
                clock: ContinuousMonotonicClock(),
                refreshScheduler: TaskRefreshScheduler(),
                notificationScheduler: UserNotificationScheduler(),
                preferences: preferences,
                credentialStore: credentials,
                notesSink: notes,
                notionSink: notion
            )
        } catch {
            fatalError("Unable to initialize the local session store: \(error)")
        }
    }

    func recoverInterruptedDeliveriesOnce() throws {
        guard !didRecoverInterruptedDeliveries else { return }
        try repository.recoverInterruptedDeliveries()
        didRecoverInterruptedDeliveries = true
    }

    func loadPersistedState() throws {
        activities = try repository.activities()
        completedSessions = try repository.completedSessions()
        try refreshDeliveryRecords()
        restorableSession = try repository.loadActive()
        // The stored session is paused, but after a crash its notification is still scheduled.
        if let restorableSession, restorableSession.mode == .timer {
            removeTimerNotification(identifier: restorableSession.id)
        }
    }

    /// Lifecycle calls this exactly once after interrupted-delivery recovery and state loading.
    func deliverAllPendingInBackground() {
        Task { [weak self] in
            guard let self else { return }
            _ = await self.deliveryCoordinator.deliverAllPending()
            self.refreshDeliveryStateAfterDelivery()
        }
    }

    func createActivity(named rawName: String) throws -> Activity {
        let activity = try repository.createActivity(named: ActivityName(rawName), createdAt: clock.date)
        activities = try repository.activities()
        clearError()
        return activity
    }

    func renameActivity(_ id: UUID, to rawName: String) throws {
        _ = try repository.renameActivity(id, to: ActivityName(rawName))
        activities = try repository.activities()
        clearError()
    }

    func deleteActivity(_ id: UUID) throws {
        guard activeSession?.activityID != id else {
            throw SessionRepositoryError.activityHasActiveSession
        }
        try repository.deleteActivity(id)
        activities = try repository.activities()
        if selectedActivityID == id {
            selectedActivityID = nil
        }
        clearError()
    }

    func setActivityPinned(_ id: UUID, isPinned: Bool) throws {
        try repository.setActivityPinned(id, isPinned: isPinned)
        activities = try repository.activities()
        clearError()
    }

    func moveActivity(_ id: UUID, toPlaceOf otherID: UUID) throws {
        try repository.moveActivity(id, toPlaceOf: otherID)
        activities = try repository.activities()
        clearError()
    }

    func selectActivity(_ activityID: UUID?) {
        selectedActivityID = activityID
        clearError()
    }

    func startStopwatch(for activityID: UUID) throws { try start(for: activityID, mode: .stopwatch) }
    func startTimer(for activityID: UUID, duration: Duration) throws { try start(for: activityID, mode: .timer(configured: duration)) }

    func pause() throws {
        guard let runtime else { throw AppModelError.noActiveSession }
        clearError()
        try apply(runtime.engine.pause())
    }

    func resume() throws {
        guard let runtime else { throw AppModelError.noActiveSession }
        clearError()
        try apply(runtime.engine.resume())
    }

    func reset() throws {
        guard let runtime else { throw AppModelError.noActiveSession }
        clearError()
        try apply(runtime.engine.reset())
        if self.runtime != nil, runtime.engine.state == .idle {
            clearRuntime()
            saveCheckpoint()
        }
    }

    func cancel() throws {
        guard let runtime else { throw AppModelError.noActiveSession }
        clearError()
        try apply(runtime.engine.cancel())
        if self.runtime != nil, runtime.engine.state == .idle { clearRuntime() }
    }

    /// Remembers where a running stopwatch stands, to tell after waking how much of it was sleep.
    func macWillSleep() {
        guard let runtime, runtime.engine.mode == .stopwatch, runtime.engine.state == .running else {
            sleepStart = nil
            return
        }
        // The Mac can wake for background work and sleep again without the user, which is one sleep.
        // If it has not slept since the last start, that sleep was called off, and a new one begins.
        if let sleepStart, sleepStart.sessionID == runtime.id, hasSlept(since: sleepStart) { return }
        sleepStart = SleepStart(sessionID: runtime.id, stopwatch: runtime.engine.displayDuration, asleep: clock.asleep)
    }

    func macDidWake() {
        guard let start = sleepStart else { return }
        sleepStart = nil
        guard let runtime, runtime.id == start.sessionID, hasSlept(since: start) else { return }
        // Measured on the stopwatch itself, so that time it was paused is never taken out.
        let slept = max(.zero, runtime.engine.displayDuration - start.stopwatch)
        self.runtime?.undecidedSleep += slept
        self.runtime?.undecidedSleepPeriods.append(DateInterval(slept, before: clock.date))
        publishRuntime()
        saveCheckpoint()
    }

    private func hasSlept(since start: SleepStart) -> Bool { clock.asleep - start.asleep > .seconds(1) }

    /// Answers the offer to take the time the Mac slept out of the stopwatch.
    func decideSleep(takeOut: Bool) throws {
        guard let runtime else { throw AppModelError.noActiveSession }
        clearError()
        if takeOut { runtime.engine.takeOut(runtime.undecidedSleep, during: runtime.undecidedSleepPeriods) }
        self.runtime?.undecidedSleep = .zero
        self.runtime?.undecidedSleepPeriods = []
        publishRuntime()
        // The clock now changes at another moment within each second.
        rescheduleTasks()
        saveCheckpoint()
    }

    func setCounterVisible(_ isVisible: Bool) {
        updateCounterRefresh { counterVisible = isVisible }
    }

    /// The menu bar item needs the counter even when the window is hidden.
    func setMenuBarCounterEnabled(_ isEnabled: Bool) {
        updateCounterRefresh { menuBarCounterEnabled = isEnabled }
    }

    func snapshotForGracefulQuit() throws {
        // Without a session there is nothing to save, and a stored one is still waiting for an answer.
        guard let runtime else { return }
        // Save the paused representation before cancelling in-memory work so a
        // graceful termination never loses a running session between commands.
        guard let snapshot = makeSnapshot() else { return }
        try repository.saveActive(snapshot)
        try apply(runtime.engine.pause())
    }

    var hasNotificationChangesInProgress: Bool { notificationChangesInProgress > 0 }

    /// Lets the app finish cancelling a notification before it quits. The limit is for changes that
    /// wait for the user, such as an unanswered permission request.
    func finishNotificationChanges(within limit: Duration = .seconds(1)) async {
        let clock = ContinuousClock()
        let deadline = clock.now + limit
        while hasNotificationChangesInProgress, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func resumeRestoredSession() throws {
        guard let snapshot = restorableSession else { return }
        let mode: TimerMode = switch snapshot.mode {
        case .stopwatch: .stopwatch
        case .timer: .timer(configured: snapshot.configuredDuration ?? snapshot.duration)
        }
        let engine = TimerEngine(mode: mode, clock: clock, restoredDuration: snapshot.duration, workPeriods: snapshot.workPeriods, state: .paused)
        runtime = ActiveRuntime(id: snapshot.id, activityID: snapshot.activityID, title: snapshot.titleSnapshot, engine: engine, undecidedSleep: snapshot.undecidedSleep, undecidedSleepPeriods: snapshot.undecidedSleepPeriods)
        restorableSession = nil
        // This also replaces the stored session with the resumed one.
        try apply(engine.resume())
    }

    func discardRestoredSession() throws {
        restorableSession = nil
        try repository.saveActive(nil)
    }

    func refreshHistory() throws {
        completedSessions = try repository.completedSessions()
        try refreshDeliveryRecords()
    }

    /// Records a session that was not tracked. It is delivered like any other completed session.
    func addCompletedSession(for activityID: UUID, duration: Duration, completedAt: Date) throws {
        guard let activity = activities.first(where: { $0.id == activityID }) else { throw AppModelError.activityNotFound }
        try validate(duration: duration, completedAt: completedAt)
        try repository.saveCompleted(CompletedSession(id: UUID(), activityID: activity.id, titleSnapshot: activity.name.value, mode: .stopwatch, duration: duration, completedAt: completedAt, deliveryState: .pending, workPeriods: [DateInterval(duration, before: completedAt)]))
        try refreshHistory()
        clearError()
        deliverAllPendingInBackground()
    }

    /// Copies that already reached Apple Notes or Notion keep the old time.
    func updateCompletedSession(_ id: UUID, duration: Duration, completedAt: Date) throws {
        try validate(duration: duration, completedAt: completedAt)
        try repository.updateCompletedSession(id, duration: duration, completedAt: completedAt)
        try refreshHistory()
        clearError()
    }

    private func validate(duration: Duration, completedAt: Date) throws {
        guard duration > .zero else { throw AppModelError.invalidSessionDuration }
        guard completedAt <= clock.date else { throw AppModelError.sessionEndsInTheFuture }
    }

    /// Copies that already reached Apple Notes or Notion stay there.
    func deleteCompletedSession(_ id: UUID) throws {
        try repository.deleteCompletedSession(id)
        try refreshHistory()
        clearError()
    }

    func deliveryRecord(for sessionID: UUID, destination: DeliveryDestination) -> DestinationDelivery? {
        deliveryRecordsBySessionID[sessionID]?[destination]
    }

    func retryDelivery(sessionID: UUID, destination: DeliveryDestination) {
        guard deliveryRecord(for: sessionID, destination: destination)?.phase == .failed else { return }
        Task { [weak self] in
            guard let self else { return }
            _ = await self.deliveryCoordinator.retry(sessionID: sessionID, destination: destination)
            self.refreshDeliveryStateAfterDelivery()
        }
    }

    func updateNotesTarget(_ rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? UserDefaultsAppPreferences.defaultNotesTargetName : trimmed
        preferences.notesTargetName = value
        notesTargetName = value
        resetNotesConnectionTestState()
    }

    func updateNotionDataSourceID(_ rawValue: String) {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        preferences.notionDataSourceID = value
        notionDataSourceID = value
        resetNotionConnectionTestState()
    }

    func updateNotionToken(_ rawValue: String) throws {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        do {
            try credentialStore.writeToken(Data(value.utf8))
            isNotionTokenConfigured = true
            clearError()
            resetNotionConnectionTestState()
        } catch {
            lastError = "Notion token could not be updated. Check Keychain access and try again."
            throw error
        }
    }

    func removeNotionToken() throws {
        do {
            try credentialStore.removeToken()
            isNotionTokenConfigured = false
            clearError()
            resetNotionConnectionTestState()
        } catch {
            lastError = "Notion token could not be updated. Check Keychain access and try again."
            throw error
        }
    }

    func testNotesConnection() -> Task<Void, Never> {
        if let notesConnectionTestTask, notesConnectionTestState == .testing {
            return notesConnectionTestTask
        }
        notesConnectionTestState = .testing
        notesConnectionTestGeneration += 1
        let generation = notesConnectionTestGeneration
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.notesSink.testConnection(to: NotesTarget(noteName: self.notesTargetName))
                _ = await self.deliveryCoordinator.deliverPending(destination: .appleNotes)
                self.refreshDeliveryStateAfterDelivery()
                guard self.notesConnectionTestGeneration == generation else { return }
                self.notesConnectionTestState = .succeeded
                self.clearError()
                self.notesConnectionTestTask = nil
            } catch {
                guard self.notesConnectionTestGeneration == generation else { return }
                self.notesConnectionTestState = .failed
                self.recordIntegrationError(for: .appleNotes)
                self.notesConnectionTestTask = nil
            }
        }
        notesConnectionTestTask = task
        return task
    }

    func testNotionConnection() -> Task<Void, Never> {
        if let notionConnectionTestTask, notionConnectionTestState == .testing {
            return notionConnectionTestTask
        }
        notionConnectionTestState = .testing
        notionConnectionTestGeneration += 1
        let generation = notionConnectionTestGeneration
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.notionSink.testConnection(configuration: NotionConfiguration(dataSourceID: self.notionDataSourceID))
                _ = await self.deliveryCoordinator.deliverPending(destination: .notion)
                self.refreshDeliveryStateAfterDelivery()
                guard self.notionConnectionTestGeneration == generation else { return }
                self.notionConnectionTestState = .succeeded
                self.clearError()
                self.notionConnectionTestTask = nil
            } catch {
                guard self.notionConnectionTestGeneration == generation else { return }
                self.notionConnectionTestState = .failed
                self.recordIntegrationError(for: .notion)
                self.notionConnectionTestTask = nil
            }
        }
        notionConnectionTestTask = task
        return task
    }

    func refreshNotificationAuthorizationState() -> Task<Void, Never> {
        let scheduler = notificationScheduler
        return Task { @MainActor [weak self] in
            let state = await scheduler.authorizationState()
            self?.notificationAuthorizationState = state
        }
    }

    private func start(for activityID: UUID, mode: TimerMode) throws {
        guard runtime == nil else { throw AppModelError.activeSessionAlreadyExists }
        let storedActivities = try repository.activities()
        guard let activity = activities.first(where: { $0.id == activityID }) ?? storedActivities.first(where: { $0.id == activityID }) else {
            throw AppModelError.activityNotFound
        }
        let engine = TimerEngine(mode: mode, clock: clock)
        runtime = ActiveRuntime(id: UUID(), activityID: activity.id, title: activity.name.value, engine: engine)
        // Before the change, so that a failure to store the session stays on screen.
        clearError()
        try apply(engine.start())
    }

    private func apply(_ transition: TimerTransition) throws {
        switch transition {
        case .none:
            publishRuntime()
        case .stateChanged:
            publishRuntime()
            rescheduleTasks()
            saveCheckpoint()
            updateTimerNotificationForCurrentState()
        case let .completion(completion):
            do {
                try persist(completion: completion)
            } catch {
                clearRuntime(shouldRemoveTimerNotification: false)
                record(error)
                throw error
            }
            // The notification stays, because it is due at this very moment.
            clearRuntime(shouldRemoveTimerNotification: false)
        }
    }

    func record(_ error: Error) {
        lastError = Self.message(for: error)
    }

    private func clearError() {
        if lastError != nil { lastError = nil }
    }

    private static func message(for error: Error) -> String {
        switch error {
        case SessionRepositoryError.activityNameConflict:
            "An activity with this name already exists."
        case SessionRepositoryError.activityNotFound, AppModelError.activityNotFound:
            "This activity no longer exists."
        case SessionRepositoryError.activityHasActiveSession:
            "This activity has an active session. End the session before you delete the activity."
        case SessionRepositoryError.sessionNotFound:
            "This session no longer exists."
        case ActivityName.ValidationError.empty:
            "Enter a name for the activity."
        case ActivityName.ValidationError.tooLong:
            "The activity name is too long. Use 80 characters or fewer."
        case AppModelError.activeSessionAlreadyExists:
            "Another session is already active. End it before you start a new one."
        case AppModelError.noActiveSession:
            "There is no active session."
        case AppModelError.invalidSessionDuration:
            "Enter a duration longer than zero."
        case AppModelError.sessionEndsInTheFuture:
            "A session cannot finish in the future."
        default:
            "Your changes could not be saved. \(error.localizedDescription)"
        }
    }

    private func persist(completion: TimerCompletion) throws {
        guard let runtime else { return }
        let session = CompletedSession(id: UUID(), activityID: runtime.activityID, titleSnapshot: runtime.title, mode: runtime.engine.mode == .stopwatch ? .stopwatch : .timer, duration: completion.duration, completedAt: completion.completedAt, deliveryState: .pending, workPeriods: runtime.engine.workPeriods)
        try repository.saveCompleted(session)
        // Right after the save, so that a recorded session is never offered for resuming.
        saveCheckpoint()
        completedSessions = try repository.completedSessions()
        try refreshDeliveryRecords()
        deliverAllPendingInBackground()
    }

    /// Stores the session as it is now, or nothing once it has ended, so that a crash or a power loss costs only the time since.
    private func saveCheckpoint() {
        do {
            try repository.saveActive(makeSnapshot())
        } catch {
            record(error)
        }
    }

    private func makeSnapshot() -> ActiveSessionSnapshot? {
        guard let runtime, runtime.engine.state != .idle else { return nil }
        let configuredDuration: Duration? = switch runtime.engine.mode {
        case .stopwatch: nil
        case let .timer(configured): configured
        }
        return ActiveSessionSnapshot(id: runtime.id, activityID: runtime.activityID, titleSnapshot: runtime.title, mode: runtime.engine.mode == .stopwatch ? .stopwatch : .timer, configuredDuration: configuredDuration, duration: runtime.engine.displayDuration, state: .paused, undecidedSleep: runtime.undecidedSleep, undecidedSleepPeriods: runtime.undecidedSleepPeriods, workPeriods: runtime.engine.workPeriods)
    }

    private func publishRuntime() {
        guard let runtime else {
            if activeSession != nil { activeSession = nil }
            if counter.duration != .zero { counter.duration = .zero }
            return
        }
        let configuredDuration: Duration? = switch runtime.engine.mode {
        case .stopwatch: nil
        case let .timer(configured): configured
        }
        let session = ActiveSessionPresentation(id: runtime.id, activityID: runtime.activityID, title: runtime.title, mode: runtime.engine.mode == .stopwatch ? .stopwatch : .timer, state: runtime.engine.state, configuredDuration: configuredDuration, offeredSleep: runtime.undecidedSleep >= Self.shortestOfferedSleep ? runtime.undecidedSleep : .zero)
        // Setting it would update every view, even when nothing has changed.
        if activeSession != session { activeSession = session }
        counter.duration = Self.shownDuration(runtime.engine.displayDuration, countsDown: runtime.engine.mode != .stopwatch)
    }

    private func clearRuntime(shouldRemoveTimerNotification: Bool = true) {
        if shouldRemoveTimerNotification, let runtime, runtime.engine.mode != .stopwatch {
            removeTimerNotification(identifier: runtime.id)
        }
        counterTask?.cancel()
        deadlineTask?.cancel()
        checkpointTask?.cancel()
        counterTask = nil
        deadlineTask = nil
        checkpointTask = nil
        runtime = nil
        publishRuntime()
    }

    private var needsCounterRefresh: Bool { counterVisible || menuBarCounterEnabled }

    /// Restarts the refresh only when the need for it changes, so that window focus changes
    /// do not shift the one-second rhythm of the menu bar counter.
    private func updateCounterRefresh(_ change: () -> Void) {
        let neededRefresh = needsCounterRefresh
        change()
        guard needsCounterRefresh != neededRefresh else { return }
        if needsCounterRefresh, runtime != nil { publishRuntime() }
        rescheduleTasks()
    }

    private func rescheduleTasks() {
        counterTask?.cancel()
        deadlineTask?.cancel()
        counterTask = nil
        deadlineTask = nil
        guard let runtime, runtime.engine.state == .running else {
            checkpointTask?.cancel()
            checkpointTask = nil
            return
        }
        if needsCounterRefresh {
            let runtimeID = runtime.id
            let first = Self.timeToNextSecond(of: runtime.engine.displayDuration, countsDown: runtime.engine.mode != .stopwatch)
            counterTask = refreshScheduler.scheduleRepeating(after: first, every: .seconds(1)) { [weak self] in self?.refreshDisplay(for: runtimeID) }
        }
        if checkpointTask == nil {
            let runtimeID = runtime.id
            checkpointTask = refreshScheduler.scheduleCheckpoints(every: Self.checkpointInterval) { [weak self] in
                guard let self, self.runtime?.id == runtimeID else { return }
                self.saveCheckpoint()
            }
        }
        if runtime.engine.mode != .stopwatch {
            let runtimeID = runtime.id
            deadlineTask = refreshScheduler.scheduleDeadline(after: runtime.engine.displayDuration) { [weak self] in self?.completeTimerAtDeadline(for: runtimeID) }
        }
    }

    private static let checkpointInterval = Duration.seconds(15)
    /// Shorter sleeps are not worth a question. They add up until they are.
    private static let shortestOfferedSleep = Duration.seconds(60)

    /// How long until the shown whole second changes. Refreshing right after each change keeps
    /// the clock from skipping a second.
    static func timeToNextSecond(of duration: Duration, countsDown: Bool) -> Duration {
        let fraction = duration - .seconds(duration.components.seconds)
        return countsDown ? max(fraction, .milliseconds(1)) : .seconds(1) - fraction
    }

    /// A countdown rounds up, so that it starts at the full duration and reaches zero only at the end.
    static func shownDuration(_ duration: Duration, countsDown: Bool) -> Duration {
        let whole = Duration.seconds(duration.components.seconds)
        return countsDown && duration > whole ? whole + .seconds(1) : duration
    }

    private func refreshDisplay(for runtimeID: UUID) {
        guard runtime?.id == runtimeID else { return }
        // This is presentation-only; persistence happens on transitions, checkpoints and lifecycle events.
        publishRuntime()
    }

    private func completeTimerAtDeadline(for runtimeID: UUID) {
        guard let runtime, runtime.id == runtimeID else { return }
        do {
            try apply(runtime.engine.completeIfDue())
        } catch {
            record(error)
        }
    }

    // Used by deterministic composition tests; production timer completion always enters here via the deadline task.
    func completeTimerIfDueForTesting() throws {
        guard let runtime else { throw AppModelError.noActiveSession }
        try apply(runtime.engine.completeIfDue())
    }

    private func updateTimerNotificationForCurrentState() {
        guard let runtime, runtime.engine.mode != .stopwatch else { return }
        switch runtime.engine.state {
        case .running:
            scheduleTimerNotification(for: runtime)
        case .paused, .idle:
            removeTimerNotification(identifier: runtime.id)
        }
    }

    private func scheduleTimerNotification(for runtime: ActiveRuntime) {
        notificationGeneration += 1
        let generation = notificationGeneration
        let identifier = runtime.id.uuidString
        let deadline = clock.date.addingTimeInterval(runtime.engine.displayDuration.timeInterval)
        let title = runtime.title
        let scheduler = notificationScheduler
        notificationChangesInProgress += 1
        Task { [weak self] in
            defer { self?.notificationChangesInProgress -= 1 }
            do {
                let isAuthorized = try await scheduler.requestAuthorization()
                self?.notificationAuthorizationState = isAuthorized ? .authorized : .denied
                guard isAuthorized else {
                    self?.recordNotificationError()
                    return
                }
                guard self?.isCurrentRunningTimer(id: runtime.id, generation: generation) == true else { return }
                try await scheduler.schedule(identifier: identifier, at: deadline, title: title)
                if self?.isCurrentRunningTimer(id: runtime.id, generation: generation) != true {
                    await scheduler.remove(identifier: identifier)
                }
            } catch {
                self?.recordNotificationError()
            }
        }
    }

    private func removeTimerNotification(identifier: UUID) {
        notificationGeneration += 1
        let scheduler = notificationScheduler
        notificationChangesInProgress += 1
        Task { [weak self] in
            await scheduler.remove(identifier: identifier.uuidString)
            self?.notificationChangesInProgress -= 1
        }
    }

    private func isCurrentRunningTimer(id: UUID, generation: Int) -> Bool {
        notificationGeneration == generation && runtime?.id == id && runtime?.engine.state == .running && runtime?.engine.mode != .stopwatch
    }

    private func refreshDeliveryRecords() throws {
        var values = [UUID: [DeliveryDestination: DestinationDelivery]]()
        for record in try repository.deliveryRecords(for: completedSessions) {
            values[record.sessionID, default: [:]][record.destination] = record
        }
        deliveryRecordsBySessionID = values
    }

    private func refreshDeliveryStateAfterDelivery() {
        do {
            completedSessions = try repository.completedSessions()
            try refreshDeliveryRecords()
        } catch {
            record(error)
        }
    }

    private func recordNotificationError() {
        lastError = "Timer notification could not be scheduled. Enable notifications in System Settings and try again."
    }

    private func recordIntegrationError(for destination: DeliveryDestination) {
        switch destination {
        case .appleNotes:
            lastError = "Apple Notes connection failed. Check Automation permission and the target note, then try again."
        case .notion:
            lastError = "Notion connection failed. Check the token, data source, and schema, then try again."
        }
    }

    private func resetNotesConnectionTestState() {
        notesConnectionTestGeneration += 1
        notesConnectionTestState = .idle
        notesConnectionTestTask = nil
    }

    private func resetNotionConnectionTestState() {
        notionConnectionTestGeneration += 1
        notionConnectionTestState = .idle
        notionConnectionTestTask = nil
    }

    private static func hasStoredToken(_ credentials: any NotionCredentialStore) -> Bool {
        do {
            return try credentials.readToken()?.isEmpty == false
        } catch {
            return false
        }
    }
}

private struct ActiveRuntime {
    let id: UUID
    let activityID: UUID
    let title: String
    let engine: TimerEngine
    var undecidedSleep: Duration = .zero
    var undecidedSleepPeriods: [DateInterval] = []
}

private struct SleepStart {
    let sessionID: UUID
    let stopwatch: Duration
    let asleep: Duration
}
