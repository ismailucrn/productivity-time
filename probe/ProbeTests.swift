import XCTest
import SwiftData
@testable import ProductivityTime

@MainActor
extension AppModelTests {
    func testProbeQuitOnlyQueuesNotificationRemoval() async throws {
        let n = RecordingNotificationScheduler()
        let clock = TestClock(date: .now)
        let model = AppModel(repository: InMemorySessionRepository(), clock: clock, refreshScheduler: TestRefreshScheduler(), notificationScheduler: n)
        let a = try model.createActivity(named: "A")
        try model.startTimer(for: a.id, duration: .seconds(60))
        _ = await n.waitForRequestCount(1)
        try model.snapshotForGracefulQuit()
        let id = try XCTUnwrap(model.activeSession?.id)
        XCTAssertNotNil(id)
        print("PROBE quit: after snapshot state=\(String(describing: model.activeSession?.state))")
        let later = await n.waitForRemovalCount(1)
        print("PROBE quit: removal happens only if the app keeps running: \(later)")
    }
    func testProbeDiscardAfterCrashLeavesNotification() async throws {
        let n = RecordingNotificationScheduler(); let repo = InMemorySessionRepository()
        let clock = TestClock(date: .now)
        let model = AppModel(repository: repo, clock: clock, refreshScheduler: TestRefreshScheduler(), notificationScheduler: n)
        let a = try model.createActivity(named: "A")
        try model.startTimer(for: a.id, duration: .seconds(60))
        _ = await n.waitForRequestCount(1)
        let relaunched = AppModel(repository: repo, clock: clock, refreshScheduler: TestRefreshScheduler(), notificationScheduler: n)
        try relaunched.loadPersistedState()
        try relaunched.discardRestoredSession()
        try await Task.sleep(for: .milliseconds(300))
        let removed = await n.removed.count
        print("PROBE discard after crash: notifications removed=\(removed)")
    }
    func testProbeCheckpointErrorIsHidden() throws {
        let repo = FailingActiveRepository()
        let model = AppModel(repository: repo, clock: TestClock(date: .now), refreshScheduler: TestRefreshScheduler())
        let a = try model.createActivity(named: "A")
        repo.fail = true
        try model.startStopwatch(for: a.id)
        print("PROBE checkpoint: failures=\(repo.failures) lastError after start=\(model.lastError ?? "nil")")
        try model.pause()
        print("PROBE checkpoint: failures=\(repo.failures) lastError after pause=\(model.lastError ?? "nil")")
    }
    func testProbeNotionNotSetUp() async throws {
        for trial in 1...8 {
            let store = try SwiftDataStore(container: SwiftDataStore.makeInMemoryContainer())
            let a = try store.createActivity(named: ActivityName("A"), createdAt: .now)
            let c = DeliveryCoordinator(repository: store, notes: OKNotes(), notion: NotionAPIClient(), notesTarget: { NotesTarget(noteName: "x") }, notionConfiguration: { NotionConfiguration(dataSourceID: "") })
            for _ in 1...20 {
                try store.saveCompleted(CompletedSession(id: UUID(), activityID: a.id, titleSnapshot: "A", mode: .stopwatch, duration: .seconds(60), completedAt: .now, deliveryState: .pending))
                _ = await c.deliverAllPending()
            }
            let r = try store.deliveryRecords(for: store.completedSessions()).filter { $0.destination == .notion }
            print("PROBE notion trial \(trial): 20 sessions, failed=\(r.filter { $0.phase == .failed }.count) pending=\(r.filter { $0.phase == .pending }.count)")
        }
    }
    func testProbeInitialTimerDisplay() throws {
        let model = AppModel(repository: InMemorySessionRepository(), clock: ContinuousMonotonicClock(), refreshScheduler: TestRefreshScheduler(), notificationScheduler: RecordingNotificationScheduler())
        let a = try model.createActivity(named: "A")
        try model.startTimer(for: a.id, duration: .seconds(1500))
        print("PROBE timer 25 min first shows \(SessionPresentation.largeClockText(for: model.displayedDuration))")
    }
    func testProbeOldStoreOpens() throws {
        let url = URL(fileURLWithPath: "/tmp/probe-store/old.store")
        let container = try ModelContainer(for: ActivityRecord.self, SessionRecord.self, ActiveSessionRecord.self, DestinationDeliveryRecord.self, configurations: ModelConfiguration(url: url))
        let store = try SwiftDataStore(container: container)
        let t = ContinuousClock()
        var acts = [Activity](), sess = [CompletedSession]()
        let e = try t.measure { acts = try store.activities(); sess = try store.completedSessions() }
        print("PROBE migration: activities=\(acts.map { "\($0.name.value)/\($0.isPinned)/\($0.colorIndex)" }) sessions=\(sess.count) delivered=\(sess.filter { $0.deliveryState == .delivered }.count) active=\(String(describing: try store.loadActive()?.duration)) time=\(e)")
        XCTAssertEqual(acts.count, 3); XCTAssertEqual(sess.count, 1000)
    }
}
private struct OKNotes: NotesSessionSink {
    func deliver(_ session: CompletedSession, to target: NotesTarget) async throws -> DeliveryResult { .created }
    func testConnection(to target: NotesTarget) async throws {}
}
@MainActor private final class FailingActiveRepository: SessionRepository {
    let base = InMemorySessionRepository(); var fail = false; var failures = 0
    func createActivity(named name: ActivityName, createdAt: Date) throws -> Activity { try base.createActivity(named: name, createdAt: createdAt) }
    func renameActivity(_ id: UUID, to name: ActivityName) throws -> Activity { try base.renameActivity(id, to: name) }
    func deleteActivity(_ id: UUID) throws { try base.deleteActivity(id) }
    func setActivityPinned(_ id: UUID, isPinned: Bool) throws {}
    func activities() throws -> [Activity] { try base.activities() }
    func saveCompleted(_ session: CompletedSession) throws { try base.saveCompleted(session) }
    func completedSessions() throws -> [CompletedSession] { try base.completedSessions() }
    func pendingDeliverySessions() throws -> [CompletedSession] { [] }
    func deliveryRecords(for sessionID: UUID) throws -> [DestinationDelivery] { [] }
    func pendingDeliveryRecords(for destination: DeliveryDestination, at date: Date) throws -> [DestinationDelivery] { [] }
    func claimDelivery(sessionID: UUID, destination: DeliveryDestination, at date: Date) throws -> DestinationDelivery? { nil }
    func markDeliverySucceeded(sessionID: UUID, destination: DeliveryDestination) throws {}
    func markDeliveryFailed(sessionID: UUID, destination: DeliveryDestination, errorCategory: String, retryNotBefore: Date?) throws {}
    func retryDelivery(sessionID: UUID, destination: DeliveryDestination) throws {}
    func recoverInterruptedDeliveries() throws {}
    func updateDeliveryState(sessionID: UUID, to state: DeliveryState) throws {}
    func saveActive(_ snapshot: ActiveSessionSnapshot?) throws { if fail { failures += 1; throw TestRepositoryError.persistenceFailed }; try base.saveActive(snapshot) }
    func loadActive() throws -> ActiveSessionSnapshot? { try base.loadActive() }
}
