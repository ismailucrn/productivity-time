import SwiftData
import XCTest
@testable import ProductivityTime

@MainActor
final class SwiftDataStoreTests: XCTestCase {
    private var container: ModelContainer!
    private var store: SwiftDataStore!

    override func setUpWithError() throws {
        container = try SwiftDataStore.makeInMemoryContainer()
        store = try SwiftDataStore(container: container)
    }

    func testCreatingCaseInsensitiveDuplicateActivityIsRejected() throws {
        _ = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))

        XCTAssertThrowsError(
            try store.createActivity(named: ActivityName("reading"), createdAt: Date(timeIntervalSince1970: 101))
        ) { error in
            XCTAssertEqual(error as? SessionRepositoryError, .activityNameConflict)
        }
    }

    func testStableActivityNormalizationKeepsTurkishDotlessISeparateFromLatinI() {
        XCTAssertEqual(ActivityName.stableCaseInsensitiveKey("I"), "i")
        XCTAssertEqual(ActivityName.stableCaseInsensitiveKey("ı"), "ı")
    }

    func testRenamingToCaseInsensitiveDuplicateIsRejected() throws {
        let first = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        _ = try store.createActivity(named: ActivityName("Writing"), createdAt: Date(timeIntervalSince1970: 101))

        XCTAssertThrowsError(try store.renameActivity(first.id, to: ActivityName("writing"))) { error in
            XCTAssertEqual(error as? SessionRepositoryError, .activityNameConflict)
        }
    }

    // Would fail if pinning did not persist, or if the repository lost the
    // createdAt/id ordering within either the pinned or unpinned group.
    func testPinningAndUnpinningActivitiesPersistsAndSortsPinnedFirst() throws {
        let oldest = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let middle = try store.createActivity(named: ActivityName("Writing"), createdAt: Date(timeIntervalSince1970: 200))
        let newest = try store.createActivity(named: ActivityName("Planning"), createdAt: Date(timeIntervalSince1970: 300))

        try store.setActivityPinned(newest.id, isPinned: true)
        try store.setActivityPinned(middle.id, isPinned: true)

        let restartedStore = try SwiftDataStore(container: container)
        XCTAssertEqual(try restartedStore.activities().map(\.id), [middle.id, newest.id, oldest.id])
        XCTAssertEqual(try restartedStore.activities().map(\.isPinned), [true, true, false])

        try restartedStore.setActivityPinned(middle.id, isPinned: false)

        let reloadedStore = try SwiftDataStore(container: container)
        XCTAssertEqual(try reloadedStore.activities().map(\.id), [newest.id, oldest.id, middle.id])
        XCTAssertEqual(try reloadedStore.activities().map(\.isPinned), [true, false, false])
    }

    func testMovedActivitiesKeepTheirOrderAndNewOnesComeLast() throws {
        let ids = try addActivities(["Master", "Study", "Research", "Book"])

        try store.moveActivity(ids[3], toPlaceOf: ids[0])
        XCTAssertEqual(try store.activities().map(\.name.value), ["Book", "Master", "Study", "Research"])
        try store.moveActivity(ids[0], toPlaceOf: ids[2])

        let restartedStore = try SwiftDataStore(container: container)
        XCTAssertEqual(try restartedStore.activities().map(\.name.value), ["Book", "Study", "Research", "Master"])
        XCTAssertEqual(try restartedStore.activities().map(\.colorIndex), [3, 1, 2, 0])
        _ = try restartedStore.createActivity(named: ActivityName("Design"), createdAt: Date(timeIntervalSince1970: 50))
        XCTAssertEqual(try restartedStore.activities().last?.name.value, "Design")
    }

    func testMovingStaysAmongPinnedOrUnpinnedActivities() throws {
        let ids = try addActivities(["Master", "Study", "Research", "Book"])
        try store.setActivityPinned(ids[2], isPinned: true)

        try store.moveActivity(ids[3], toPlaceOf: ids[2])
        XCTAssertEqual(try store.activities().map(\.name.value), ["Research", "Master", "Study", "Book"])

        try store.moveActivity(ids[3], toPlaceOf: ids[0])
        XCTAssertEqual(try store.activities().map(\.name.value), ["Research", "Book", "Master", "Study"])

        // Goes back to its own place, the third.
        try store.setActivityPinned(ids[2], isPinned: false)
        XCTAssertEqual(try store.activities().map(\.name.value), ["Book", "Master", "Research", "Study"])
    }

    private func addActivities(_ names: [String]) throws -> [UUID] {
        try names.enumerated().map { index, name in
            try store.createActivity(named: ActivityName(name), createdAt: Date(timeIntervalSince1970: 100 + Double(index))).id
        }
    }

    func testActivitiesGetDifferentColorsThatSurvivePinningAndDeletion() throws {
        let first = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let second = try store.createActivity(named: ActivityName("Writing"), createdAt: Date(timeIntervalSince1970: 200))
        let third = try store.createActivity(named: ActivityName("Planning"), createdAt: Date(timeIntervalSince1970: 300))
        XCTAssertEqual([first, second, third].map(\.colorIndex), [0, 1, 2])

        try store.setActivityPinned(third.id, isPinned: true)
        try store.deleteActivity(first.id)

        let restartedStore = try SwiftDataStore(container: container)
        XCTAssertEqual(try restartedStore.activities().map(\.colorIndex), [2, 1])
        let replacement = try restartedStore.createActivity(named: ActivityName("Design"), createdAt: Date(timeIntervalSince1970: 400))
        XCTAssertEqual(replacement.colorIndex, 0)
    }

    func testActivitiesStoredBeforeColorsReceiveAPersistentColor() throws {
        let legacyContext = ModelContext(container)
        legacyContext.insert(ActivityRecord(id: UUID(), name: "Reading", createdAt: Date(timeIntervalSince1970: 100)))
        legacyContext.insert(ActivityRecord(id: UUID(), name: "Writing", createdAt: Date(timeIntervalSince1970: 200)))
        try legacyContext.save()

        XCTAssertEqual(try store.activities().map(\.colorIndex), [0, 1])

        let stored = try ModelContext(container).fetch(FetchDescriptor<ActivityRecord>())
        XCTAssertEqual(Set(stored.map(\.colorIndex)), [0, 1])
    }

    func testColorsRepeatOnlyAfterAllAreUsed() {
        XCTAssertEqual(ActivityColorAssignment.nextIndex(used: []), 0)
        XCTAssertEqual(ActivityColorAssignment.nextIndex(used: [0, 2]), 1)
        XCTAssertEqual(ActivityColorAssignment.nextIndex(used: Array(0..<ActivityColorAssignment.colorCount) + [0]), 1)
    }

    func testDeletingActivityWithActiveSnapshotIsRejected() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        try store.saveActive(makeSnapshot(activity: activity))

        XCTAssertThrowsError(try store.deleteActivity(activity.id)) { error in
            XCTAssertEqual(error as? SessionRepositoryError, .activityHasActiveSession)
        }
    }

    func testCompletedSessionRetainsTitleAfterActivityIsRenamed() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let session = makeSession(activity: activity, title: "Reading")
        try store.saveCompleted(session)
        _ = try store.renameActivity(activity.id, to: ActivityName("Research"))

        XCTAssertEqual(try store.completedSessions().first?.titleSnapshot, "Reading")
    }

    func testCompletedSessionRetainsTitleAfterActivityIsDeleted() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        try store.saveCompleted(makeSession(activity: activity, title: "Reading"))
        try store.deleteActivity(activity.id)

        XCTAssertEqual(try store.completedSessions().first?.titleSnapshot, "Reading")
    }

    func testSavingDuplicateStableSessionIdentifierIsRejected() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let session = makeSession(activity: activity, id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
        try store.saveCompleted(session)

        XCTAssertThrowsError(try store.saveCompleted(session)) { error in
            XCTAssertEqual(error as? SessionRepositoryError, .sessionIDConflict)
        }
    }

    func testSavedCompletedSessionDefaultsToPendingDelivery() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        try store.saveCompleted(makeSession(activity: activity, deliveryState: .delivered))

        XCTAssertEqual(try store.completedSessions().first?.deliveryState, .pending)
    }

    func testDeliveryStateOnlyAllowsOutboxTransitions() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let session = makeSession(activity: activity)
        try store.saveCompleted(session)
        try store.updateDeliveryState(sessionID: session.id, to: .delivering)
        try store.updateDeliveryState(sessionID: session.id, to: .failed(errorCategory: "permissionDenied"))
        try store.updateDeliveryState(sessionID: session.id, to: .delivering)
        try store.updateDeliveryState(sessionID: session.id, to: .delivered)

        XCTAssertThrowsError(try store.updateDeliveryState(sessionID: session.id, to: .pending)) { error in
            XCTAssertEqual(error as? SessionRepositoryError, .invalidDeliveryStateTransition)
        }
    }

    func testRestartFetchesPendingAndFailedSessionsButNotDeliveredSessions() throws {
        let container = try SwiftDataStore.makeInMemoryContainer()
        let firstStore = try SwiftDataStore(container: container)
        let activity = try firstStore.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let pending = makeSession(activity: activity, id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
        let failed = makeSession(activity: activity, id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)
        let delivered = makeSession(activity: activity, id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!)
        try firstStore.saveCompleted(pending)
        try firstStore.saveCompleted(failed)
        try firstStore.saveCompleted(delivered)
        try firstStore.updateDeliveryState(sessionID: failed.id, to: .delivering)
        try firstStore.updateDeliveryState(sessionID: failed.id, to: .failed(errorCategory: "notesUnavailable"))
        try firstStore.updateDeliveryState(sessionID: delivered.id, to: .delivering)
        try firstStore.updateDeliveryState(sessionID: delivered.id, to: .delivered)
        let restartedStore = try SwiftDataStore(container: container)

        XCTAssertEqual(Set(try restartedStore.pendingDeliverySessions().map(\.id)), [pending.id, failed.id])
    }

    func testReplacementStoreRequeuesInterruptedDeliveriesAsPending() throws {
        let container = try SwiftDataStore.makeInMemoryContainer()
        let firstStore = try SwiftDataStore(container: container)
        let activity = try firstStore.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let interrupted = makeSession(activity: activity)
        try firstStore.saveCompleted(interrupted)
        try firstStore.updateDeliveryState(sessionID: interrupted.id, to: .delivering)

        let restartedStore = try SwiftDataStore(container: container)
        try restartedStore.recoverInterruptedDeliveries()

        XCTAssertEqual(try restartedStore.pendingDeliverySessions().map(\.id), [interrupted.id])
        XCTAssertEqual(try restartedStore.completedSessions().first?.deliveryState, .pending)
    }

    func testConstructingSecondStoreDoesNotRequeueAnInFlightDelivery() throws {
        let container = try SwiftDataStore.makeInMemoryContainer()
        let firstStore = try SwiftDataStore(container: container)
        let activity = try firstStore.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let inFlight = makeSession(activity: activity)
        try firstStore.saveCompleted(inFlight)
        try firstStore.updateDeliveryState(sessionID: inFlight.id, to: .delivering)

        let secondStore = try SwiftDataStore(container: container)

        XCTAssertEqual(try secondStore.completedSessions().first?.deliveryState, .delivering)
        XCTAssertTrue(try secondStore.pendingDeliverySessions().isEmpty)
    }

    func testSavingActiveSnapshotReplacesPriorSnapshotAndPreservesPausedDuration() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let first = makeSnapshot(activity: activity, duration: .seconds(10))
        let paused = ActiveSessionSnapshot(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!,
            activityID: activity.id,
            titleSnapshot: "Reading snapshot",
            mode: .timer,
            configuredDuration: .seconds(60),
            duration: .seconds(25),
            state: .paused,
            undecidedSleep: .seconds(10)
        )
        try store.saveActive(first)
        try store.saveActive(paused)
        let replacementStore = try SwiftDataStore(container: container)

        let restored = try XCTUnwrap(replacementStore.loadActive())
        XCTAssertEqual(restored.id, paused.id)
        XCTAssertEqual(restored.activityID, paused.activityID)
        XCTAssertEqual(restored.titleSnapshot, "Reading snapshot")
        XCTAssertEqual(restored.mode, .timer)
        XCTAssertEqual(restored.configuredDuration, .seconds(60))
        XCTAssertEqual(restored.duration, .seconds(25))
        XCTAssertEqual(restored.state, .paused)
        XCTAssertEqual(restored.undecidedSleep, .seconds(10))
    }

    func testWorkPeriodsAreStoredAndFollowCorrections() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let end = Date(timeIntervalSince1970: 10_000)
        let periods = [DateInterval(start: end.addingTimeInterval(-900), duration: 300), DateInterval(start: end.addingTimeInterval(-300), duration: 300)]
        let session = CompletedSession(id: UUID(), activityID: activity.id, titleSnapshot: "Reading", mode: .stopwatch, duration: .seconds(600), completedAt: end, deliveryState: .pending, workPeriods: periods)
        try store.saveCompleted(session)
        XCTAssertEqual(try store.completedSession(session.id)?.workPeriods, periods)

        try store.updateCompletedSession(session.id, duration: .seconds(600), completedAt: end.addingTimeInterval(-60))
        XCTAssertEqual(try store.completedSession(session.id)?.workPeriods, periods.map { DateInterval(start: $0.start.addingTimeInterval(-60), duration: $0.duration) })

        try store.updateCompletedSession(session.id, duration: .seconds(120), completedAt: end)
        XCTAssertEqual(try store.completedSession(session.id)?.workPeriods, [DateInterval(start: end.addingTimeInterval(-120), end: end)])

        var active = makeSnapshot(activity: activity, duration: .seconds(600))
        active.workPeriods = periods
        active.undecidedSleepPeriods = [periods[1]]
        try store.saveActive(active)
        XCTAssertEqual(try store.loadActive(), active)
    }

    func testSessionWithoutTimesStaysWithoutThemAfterACorrection() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let session = makeSession(activity: activity)
        try store.saveCompleted(session)
        try store.updateCompletedSession(session.id, duration: .seconds(60), completedAt: session.completedAt)

        XCTAssertNil(try XCTUnwrap(store.completedSession(session.id)).workPeriods)
    }

    func testSingleSessionLookupMatchesTheHistory() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let session = makeSession(activity: activity)
        try store.saveCompleted(session)
        try store.saveCompleted(makeSession(activity: activity))
        _ = try store.claimDelivery(sessionID: session.id, destination: .notion, at: .now)

        XCTAssertEqual(try store.completedSession(session.id), try store.completedSessions().first { $0.id == session.id })
        XCTAssertNil(try store.completedSession(UUID()))
        XCTAssertEqual(
            Set(try store.deliveryRecords(for: [session]).map(\.phase)),
            [.pending, .delivering]
        )
        XCTAssertEqual(try store.deliveryRecords(for: [session]).count, 2)
    }

    // Reading the history once ran several queries for each session, which froze the app for
    // seconds with 100 of them. The limit is generous, because the machine can be slow.
    func testLargeHistoryLoadsQuickly() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        let sessions = (0..<400).map { _ in makeSession(activity: activity) }
        try sessions.forEach(store.saveCompleted)
        let freshStore = try SwiftDataStore(container: container)

        let elapsed = try ContinuousClock().measure {
            let history = try freshStore.completedSessions()
            XCTAssertEqual(history.count, 400)
            XCTAssertEqual(try freshStore.deliveryRecords(for: history).count, 800)
        }

        print("Loaded 400 sessions in \(elapsed)")
        XCTAssertLessThan(elapsed, .seconds(1.5))
    }

    func testLoadingPausedSnapshotDoesNotCountClosedProcessTime() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        try store.saveActive(makeSnapshot(activity: activity, duration: .seconds(25)))

        XCTAssertEqual(try store.loadActive()?.duration, .seconds(25))
    }

    func testDiscardingActiveSnapshotCreatesNoCompletedSession() throws {
        let activity = try store.createActivity(named: ActivityName("Reading"), createdAt: Date(timeIntervalSince1970: 100))
        try store.saveActive(makeSnapshot(activity: activity))
        try store.saveActive(nil)

        XCTAssertNil(try store.loadActive())
        XCTAssertTrue(try store.completedSessions().isEmpty)
    }

    private func makeSession(
        activity: Activity,
        id: UUID = UUID(),
        title: String? = nil,
        deliveryState: DeliveryState = .pending
    ) -> CompletedSession {
        CompletedSession(
            id: id,
            activityID: activity.id,
            titleSnapshot: title ?? activity.name.value,
            mode: .stopwatch,
            duration: .seconds(25),
            completedAt: Date(timeIntervalSince1970: 200),
            deliveryState: deliveryState
        )
    }

    private func makeSnapshot(activity: Activity, duration: Duration = .seconds(25)) -> ActiveSessionSnapshot {
        ActiveSessionSnapshot(
            id: UUID(),
            activityID: activity.id,
            titleSnapshot: activity.name.value,
            mode: .stopwatch,
            configuredDuration: nil,
            duration: duration,
            state: .paused
        )
    }
}
