import AppKit
import Combine
import Foundation
import XCTest
@testable import ProductivityTime

@MainActor
final class AppModelTests: XCTestCase {
    func testRenameRefreshesActivitiesAndPreservesSelection() throws {
        let repository = InMemorySessionRepository()
        let model = AppModel(repository: repository, clock: TestClock(date: .now), refreshScheduler: TestRefreshScheduler())
        let activity = try model.createActivity(named: "Writing")
        model.selectActivity(activity.id)

        try model.renameActivity(activity.id, to: "Research")

        XCTAssertEqual(model.activities.first?.name.value, "Research")
        XCTAssertEqual(model.selectedActivityID, activity.id)
    }

    // Would fail if pinning reached persistence but AppModel left its published
    // activity list stale for SwiftUI.
    func testSettingActivityPinnedRefreshesActivities() throws {
        let repository = InMemorySessionRepository()
        let model = AppModel(repository: repository, clock: TestClock(date: .now), refreshScheduler: TestRefreshScheduler())
        let activity = try model.createActivity(named: "Writing")

        try model.setActivityPinned(activity.id, isPinned: true)

        XCTAssertEqual(model.activities.map(\.id), [activity.id])
        XCTAssertEqual(model.activities.first?.isPinned, true)
    }

    func testMovingAnActivityRefreshesActivitiesAndKeepsTheSelection() throws {
        let store = try SwiftDataStore(container: SwiftDataStore.makeInMemoryContainer())
        let model = AppModel(repository: store, clock: TestClock(date: .now), refreshScheduler: TestRefreshScheduler())
        _ = try model.createActivity(named: "Master")
        _ = try model.createActivity(named: "Book")
        let first = model.activities[0]
        let second = model.activities[1]
        model.selectActivity(first.id)

        try model.moveActivity(second.id, toPlaceOf: first.id)

        XCTAssertEqual(model.activities.map(\.id), [second.id, first.id])
        XCTAssertEqual(model.selectedActivityID, first.id)
    }

    func testDeleteClearsSelectionAndRejectsTheActiveActivity() throws {
        let repository = InMemorySessionRepository()
        let model = AppModel(repository: repository, clock: TestClock(date: .now), refreshScheduler: TestRefreshScheduler())
        let first = try model.createActivity(named: "Writing")
        let second = try model.createActivity(named: "Reading")
        model.selectActivity(first.id)

        try model.deleteActivity(first.id)

        XCTAssertNil(model.selectedActivityID)
        XCTAssertEqual(model.activities.map(\.id), [second.id])

        model.selectActivity(second.id)
        try model.startStopwatch(for: second.id)

        XCTAssertThrowsError(try model.deleteActivity(second.id)) { error in
            XCTAssertEqual(error as? SessionRepositoryError, .activityHasActiveSession)
        }
        XCTAssertEqual(model.activities.map(\.id), [second.id])
        XCTAssertEqual(model.selectedActivityID, second.id)
    }

    func testDeletingACompletedSessionRemovesOnlyThatSessionAndKeepsTheRunningOne() throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler(), deliveryCoordinator: RecordingDeliveryCoordinator())
        let activity = try model.createActivity(named: "Writing")
        for id in [UUID(), UUID()] {
            try repository.saveCompleted(CompletedSession(id: id, activityID: activity.id, titleSnapshot: "Writing", mode: .stopwatch, duration: .seconds(5), completedAt: clock.date, deliveryState: .pending))
        }
        try model.refreshHistory()
        try model.startStopwatch(for: activity.id)
        let deleted = model.completedSessions[0].id
        let kept = model.completedSessions[1].id

        try model.deleteCompletedSession(deleted)

        XCTAssertEqual(model.completedSessions.map(\.id), [kept])
        XCTAssertNil(model.deliveryRecordsBySessionID[deleted])
        XCTAssertNotNil(model.deliveryRecordsBySessionID[kept])
        XCTAssertEqual(model.activeSession?.state, .running)
        XCTAssertThrowsError(try model.deleteCompletedSession(deleted)) { error in
            XCTAssertEqual(error as? SessionRepositoryError, .sessionNotFound)
        }
    }

    func testAddingAForgottenSessionRecordsAndDeliversItWithoutTouchingTheRunningOne() async throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 100_000))
        let coordinator = RecordingDeliveryCoordinator()
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler(), deliveryCoordinator: coordinator)
        let activity = try model.createActivity(named: "Writing")
        try model.startStopwatch(for: activity.id)
        let finished = Date(timeIntervalSince1970: 50_000)

        try model.addCompletedSession(for: activity.id, duration: .seconds(5_400), completedAt: finished)

        XCTAssertEqual(model.completedSessions.map(\.titleSnapshot), ["Writing"])
        XCTAssertEqual(model.completedSessions.map(\.duration), [.seconds(5_400)])
        XCTAssertEqual(model.completedSessions.map(\.completedAt), [finished])
        XCTAssertEqual(model.activeSession?.state, .running)
        let delivered = await coordinator.waitForDeliverAllCallCount(1)
        XCTAssertTrue(delivered)
    }

    func testImpossibleSessionTimesAreRejected() throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler(), deliveryCoordinator: RecordingDeliveryCoordinator())
        let activity = try model.createActivity(named: "Writing")

        XCTAssertThrowsError(try model.addCompletedSession(for: activity.id, duration: .zero, completedAt: clock.date)) { error in
            XCTAssertEqual(error as? AppModelError, .invalidSessionDuration)
        }
        XCTAssertThrowsError(try model.addCompletedSession(for: activity.id, duration: .seconds(60), completedAt: clock.date.addingTimeInterval(1))) { error in
            XCTAssertEqual(error as? AppModelError, .sessionEndsInTheFuture)
        }
        XCTAssertThrowsError(try model.addCompletedSession(for: UUID(), duration: .seconds(60), completedAt: clock.date)) { error in
            XCTAssertEqual(error as? AppModelError, .activityNotFound)
        }
        XCTAssertTrue(repository.savedCompletedSessions.isEmpty)
    }

    func testCorrectingASessionPublishesTheNewTime() throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 100_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler(), deliveryCoordinator: RecordingDeliveryCoordinator())
        let activity = try model.createActivity(named: "Writing")
        try model.addCompletedSession(for: activity.id, duration: .seconds(18_000), completedAt: clock.date)
        let id = model.completedSessions[0].id
        let finished = Date(timeIntervalSince1970: 90_000)

        try model.updateCompletedSession(id, duration: .seconds(3_600), completedAt: finished)

        XCTAssertEqual(model.completedSessions.map(\.id), [id])
        XCTAssertEqual(model.completedSessions.map(\.duration), [.seconds(3_600)])
        XCTAssertEqual(model.completedSessions.map(\.completedAt), [finished])
        XCTAssertThrowsError(try model.updateCompletedSession(id, duration: .zero, completedAt: finished))
        XCTAssertEqual(model.completedSessions.map(\.duration), [.seconds(3_600)])
    }

    func testStartingSecondActivityWhileOneIsActiveIsRejected() throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler())
        let first = try model.createActivity(named: "Writing")
        let second = try model.createActivity(named: "Reading")

        try model.startStopwatch(for: first.id)

        XCTAssertThrowsError(try model.startStopwatch(for: second.id)) { error in
            XCTAssertEqual(error as? AppModelError, .activeSessionAlreadyExists)
        }
        XCTAssertEqual(model.activeSession?.activityID, first.id)
    }

    func testPausingStopwatchDoesNotSaveCompletedSession() throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler())
        let activity = try model.createActivity(named: "Writing")
        try model.startStopwatch(for: activity.id)
        clock.advance(by: .seconds(25))

        try model.pause()

        XCTAssertTrue(repository.savedCompletedSessions.isEmpty)
        XCTAssertEqual(model.activeSession?.state, .paused)
    }

    func testResettingStopwatchSavesCompletedSession() throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler())
        let activity = try model.createActivity(named: "Writing")
        try model.startStopwatch(for: activity.id)
        clock.advance(by: .seconds(25))

        try model.reset()

        XCTAssertEqual(repository.savedCompletedSessions.map(\.duration), [.seconds(25)])
        XCTAssertEqual(repository.savedCompletedSessions.map(\.mode), [.stopwatch])
        XCTAssertNil(model.activeSession)
    }

    private func makeStopwatchModel() throws -> (AppModel, TestClock, InMemorySessionRepository) {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler(), deliveryCoordinator: RecordingDeliveryCoordinator())
        try model.startStopwatch(for: model.createActivity(named: "Writing").id)
        clock.advance(by: .seconds(600))
        return (model, clock, repository)
    }

    func testSleepIsOfferedAndTakenOutOnlyWhenChosen() throws {
        for takeOut in [true, false] {
            let (model, clock, repository) = try makeStopwatchModel()
            model.macWillSleep()
            clock.sleep(for: .seconds(1_800))
            model.macDidWake()

            XCTAssertEqual(model.activeSession?.offeredSleep, .seconds(1_800))
            XCTAssertEqual(model.activeSession?.state, .running)
            XCTAssertEqual(model.displayedDuration, .seconds(2_400))

            clock.advance(by: .seconds(60))
            try model.decideSleep(takeOut: takeOut)
            XCTAssertEqual(model.activeSession?.offeredSleep, .zero)
            clock.advance(by: .seconds(60))
            try model.reset()

            XCTAssertEqual(repository.savedCompletedSessions.map(\.duration), [.seconds(takeOut ? 720 : 2_520)])
        }
    }

    func testSessionKeepsItsBreaksAcrossRelaunchAndTakenOutSleep() throws {
        let (model, clock, repository) = try makeStopwatchModel()
        let start = Date(timeIntervalSince1970: 1_000)
        try model.pause()
        clock.advance(by: .seconds(400))
        try model.resume()
        clock.advance(by: .seconds(100))
        model.macWillSleep()
        clock.sleep(for: .seconds(900))
        model.macDidWake()
        try model.snapshotForGracefulQuit()
        clock.advance(by: .seconds(1_000))

        let relaunched = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler(), deliveryCoordinator: RecordingDeliveryCoordinator())
        try relaunched.loadPersistedState()
        try relaunched.resumeRestoredSession()
        try relaunched.decideSleep(takeOut: true)
        clock.advance(by: .seconds(50))
        try relaunched.reset()

        let session = try XCTUnwrap(repository.savedCompletedSessions.first)
        XCTAssertEqual(session.duration, .seconds(750))
        XCTAssertEqual(session.workPeriods, [
            DateInterval(start: start, duration: 600),
            DateInterval(start: start.addingTimeInterval(1_000), duration: 100),
            DateInterval(start: start.addingTimeInterval(3_000), duration: 50)
        ])
    }

    func testSleepCanBeTakenOutWhilePaused() throws {
        let (model, clock, _) = try makeStopwatchModel()
        model.macWillSleep()
        clock.sleep(for: .seconds(1_800))
        model.macDidWake()
        try model.pause()

        try model.decideSleep(takeOut: true)

        XCTAssertEqual(model.displayedDuration, .seconds(600))
        XCTAssertEqual(model.activeSession?.state, .paused)
    }

    func testSleepWhilePausedIsNotOffered() throws {
        let (model, clock, _) = try makeStopwatchModel()
        try model.pause()
        model.macWillSleep()
        clock.sleep(for: .seconds(1_800))
        model.macDidWake()

        XCTAssertEqual(model.activeSession?.offeredSleep, .zero)
        XCTAssertEqual(model.displayedDuration, .seconds(600))
    }

    func testShortSleepsAreOfferedOnceTheyAddUp() throws {
        let (model, clock, _) = try makeStopwatchModel()
        for expected in [Duration.zero, .seconds(80)] {
            model.macWillSleep()
            clock.sleep(for: .seconds(40))
            model.macDidWake()
            XCTAssertEqual(model.activeSession?.offeredSleep, expected)
        }
    }

    func testBackgroundWakeCountsAsSleepButACalledOffSleepDoesNot() throws {
        let (model, clock, _) = try makeStopwatchModel()
        model.macWillSleep()
        clock.advance(by: .seconds(300)) // Called off: the Mac stayed awake.
        model.macWillSleep()
        clock.sleep(for: .seconds(1_000))
        clock.advance(by: .seconds(50)) // Awake in the background, without a wake notification.
        model.macWillSleep()
        clock.sleep(for: .seconds(1_000))
        model.macDidWake()

        XCTAssertEqual(model.activeSession?.offeredSleep, .seconds(2_050))
    }

    func testWakeWithoutSleepOffersNothing() throws {
        let (model, clock, _) = try makeStopwatchModel()
        model.macWillSleep()
        clock.advance(by: .seconds(300))
        model.macDidWake()

        XCTAssertEqual(model.activeSession?.offeredSleep, .zero)
    }

    func testUnansweredSleepOfferSurvivesQuitting() throws {
        let (model, clock, repository) = try makeStopwatchModel()
        model.macWillSleep()
        clock.sleep(for: .seconds(1_800))
        model.macDidWake()
        try model.snapshotForGracefulQuit()

        let relaunched = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler(), deliveryCoordinator: RecordingDeliveryCoordinator())
        try relaunched.loadPersistedState()
        try relaunched.resumeRestoredSession()

        XCTAssertEqual(relaunched.activeSession?.offeredSleep, .seconds(1_800))
        try relaunched.decideSleep(takeOut: true)
        XCTAssertEqual(relaunched.displayedDuration, .seconds(600))
    }

    func testResettingTimerBeforeZeroDoesNotSaveCompletedSession() throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler())
        let activity = try model.createActivity(named: "Writing")
        try model.startTimer(for: activity.id, duration: .seconds(60))
        clock.advance(by: .seconds(25))

        try model.reset()

        XCTAssertTrue(repository.savedCompletedSessions.isEmpty)
        XCTAssertNil(model.activeSession)
    }

    func testVisibleCounterSchedulesOneSecondRefresh() throws {
        let repository = InMemorySessionRepository()
        let scheduler = TestRefreshScheduler()
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: scheduler)
        let activity = try model.createActivity(named: "Writing")

        try model.startStopwatch(for: activity.id)

        XCTAssertEqual(scheduler.activeRepeatingIntervals, [.seconds(1)])
        XCTAssertTrue(scheduler.activeDeadlineDurations.isEmpty)
    }

    func testHiddenStopwatchDoesNotScheduleARefresh() throws {
        let repository = InMemorySessionRepository()
        let scheduler = TestRefreshScheduler()
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: scheduler)
        let activity = try model.createActivity(named: "Writing")
        model.setCounterVisible(false)

        try model.startStopwatch(for: activity.id)

        XCTAssertTrue(scheduler.activeRepeatingIntervals.isEmpty)
        XCTAssertTrue(scheduler.activeDeadlineDurations.isEmpty)
    }

    func testHiddenTimerKeepsOnlyItsDeadlineTask() throws {
        let repository = InMemorySessionRepository()
        let scheduler = TestRefreshScheduler()
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: scheduler)
        let activity = try model.createActivity(named: "Writing")
        model.setCounterVisible(false)

        try model.startTimer(for: activity.id, duration: .seconds(60))

        XCTAssertTrue(scheduler.activeRepeatingIntervals.isEmpty)
        XCTAssertEqual(scheduler.activeDeadlineDurations, [.seconds(60)])
    }

    func testCounterRefreshDoesNotWritePersistence() throws {
        let repository = InMemorySessionRepository()
        let scheduler = TestRefreshScheduler()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: scheduler)
        let activity = try model.createActivity(named: "Writing")
        try model.startStopwatch(for: activity.id)
        clock.advance(by: .seconds(5))

        scheduler.fireActiveRepeatingTasks()

        XCTAssertTrue(repository.savedCompletedSessions.isEmpty)
        XCTAssertEqual(repository.savedActiveSnapshot?.duration, .zero)
    }

    func testRunningSessionIsStoredForRecoveryAfterACrash() throws {
        let repository = InMemorySessionRepository()
        let scheduler = TestRefreshScheduler()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: scheduler)
        let activity = try model.createActivity(named: "Writing")
        model.setCounterVisible(false)
        try model.startStopwatch(for: activity.id)
        clock.advance(by: .seconds(15))

        scheduler.fireActiveCheckpoints()

        // A new model on the same store stands for the launch after the crash.
        let relaunched = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler())
        try relaunched.loadPersistedState()
        XCTAssertEqual(relaunched.restorableSession?.duration, .seconds(15))
        XCTAssertEqual(relaunched.restorableSession?.state, .paused)
        XCTAssertEqual(relaunched.restorableSession?.workPeriods, [DateInterval(start: Date(timeIntervalSince1970: 1_000), duration: 15)])

        try model.pause()
        XCTAssertFalse(scheduler.hasActiveCheckpoints)
        try model.resume()
        XCTAssertTrue(scheduler.hasActiveCheckpoints)
        try model.reset()
        XCTAssertFalse(scheduler.hasActiveCheckpoints)
        XCTAssertNil(repository.savedActiveSnapshot)
    }

    func testEndingASessionInAnyWayRemovesItsStoredCopy() throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler())
        let activity = try model.createActivity(named: "Writing")

        try model.startStopwatch(for: activity.id)
        try model.reset()
        XCTAssertNil(repository.savedActiveSnapshot)

        try model.startTimer(for: activity.id, duration: .seconds(60))
        try model.cancel()
        XCTAssertNil(repository.savedActiveSnapshot)

        try model.startTimer(for: activity.id, duration: .seconds(60))
        XCTAssertNotNil(repository.savedActiveSnapshot)
        clock.advance(by: .seconds(60))
        try model.completeTimerIfDueForTesting()
        XCTAssertNil(repository.savedActiveSnapshot)
        XCTAssertEqual(repository.savedCompletedSessions.count, 1)
    }

    func testQuittingBeforeAnsweringKeepsTheRestorableSession() throws {
        let repository = InMemorySessionRepository()
        try repository.saveActive(ActiveSessionSnapshot(id: UUID(), activityID: UUID(), titleSnapshot: "Writing", mode: .stopwatch, configuredDuration: nil, duration: .seconds(25), state: .paused))
        let model = AppModel(repository: repository, clock: TestClock(date: .now), refreshScheduler: TestRefreshScheduler())
        try model.loadPersistedState()

        try model.snapshotForGracefulQuit()

        XCTAssertNotNil(repository.savedActiveSnapshot)
    }

    func testErrorsNameTheProblemAndGoAwayAfterTheNextSuccess() throws {
        let store = try SwiftDataStore(container: SwiftDataStore.makeInMemoryContainer())
        let model = AppModel(repository: store, clock: TestClock(date: .now), refreshScheduler: TestRefreshScheduler())
        _ = try model.createActivity(named: "Writing")
        XCTAssertThrowsError(try model.createActivity(named: "writing")) { model.record($0) }
        XCTAssertEqual(model.lastError, "An activity with this name already exists.")

        _ = try model.createActivity(named: "Reading")

        XCTAssertNil(model.lastError)
    }

    func testFailureToStoreTheRunningSessionStaysOnScreen() throws {
        let repository = InMemorySessionRepository()
        let model = AppModel(repository: repository, clock: TestClock(date: .now), refreshScheduler: TestRefreshScheduler())
        let activity = try model.createActivity(named: "Writing")
        repository.shouldFailSavingActiveSession = true

        try model.startStopwatch(for: activity.id)
        XCTAssertNotNil(model.lastError)
        try model.pause()
        XCTAssertNotNil(model.lastError)

        repository.shouldFailSavingActiveSession = false
        try model.resume()
        XCTAssertNil(model.lastError)
    }

    func testQuittingWaitsUntilTheTimerNotificationIsCancelled() async throws {
        let notifications = RecordingNotificationScheduler()
        let model = AppModel(repository: InMemorySessionRepository(), clock: TestClock(date: .now), refreshScheduler: TestRefreshScheduler(), notificationScheduler: notifications)
        let lifecycle = AppLifecycleController()
        try lifecycle.start(model: model)
        let activity = try model.createActivity(named: "Writing")
        try model.startTimer(for: activity.id, duration: .seconds(60))
        let scheduled = await notifications.waitForRequestCount(1)
        XCTAssertTrue(scheduled)
        await model.finishNotificationChanges()

        try lifecycle.snapshotForTermination(model: model)
        XCTAssertTrue(model.hasNotificationChangesInProgress)
        await model.finishNotificationChanges()

        XCTAssertFalse(model.hasNotificationChangesInProgress)
        let removed = await notifications.removed
        let requests = await notifications.requests
        XCTAssertEqual(removed, requests.map(\.identifier))
    }

    func testAnUnansweredPermissionRequestDoesNotBlockQuitting() async throws {
        let model = AppModel(repository: InMemorySessionRepository(), clock: TestClock(date: .now), refreshScheduler: TestRefreshScheduler(), notificationScheduler: UnansweredNotificationScheduler())
        let activity = try model.createActivity(named: "Writing")
        try model.startTimer(for: activity.id, duration: .seconds(60))
        let clock = ContinuousClock()
        let start = clock.now

        await model.finishNotificationChanges(within: .milliseconds(50))

        XCTAssertTrue(model.hasNotificationChangesInProgress)
        XCTAssertLessThan(start.duration(to: clock.now), .seconds(2))
    }

    func testRelaunchAfterACrashCancelsTheNotificationOfTheStoredTimer() async throws {
        let repository = InMemorySessionRepository()
        let id = UUID()
        try repository.saveActive(ActiveSessionSnapshot(id: id, activityID: UUID(), titleSnapshot: "Writing", mode: .timer, configuredDuration: .seconds(60), duration: .seconds(25), state: .paused))
        let notifications = RecordingNotificationScheduler()
        let model = AppModel(repository: repository, clock: TestClock(date: .now), refreshScheduler: TestRefreshScheduler(), notificationScheduler: notifications)

        try model.loadPersistedState()
        await model.finishNotificationChanges()

        let removed = await notifications.removed
        XCTAssertEqual(removed, [id.uuidString])
    }

    func testCountdownRoundsUpAndStopwatchDoesNot() throws {
        XCTAssertEqual(AppModel.shownDuration(.milliseconds(1_499_999), countsDown: true), .seconds(1_500))
        XCTAssertEqual(AppModel.shownDuration(.seconds(1_499), countsDown: true), .seconds(1_499))
        XCTAssertEqual(AppModel.shownDuration(.milliseconds(1), countsDown: true), .seconds(1))
        XCTAssertEqual(AppModel.shownDuration(.zero, countsDown: true), .zero)
        XCTAssertEqual(AppModel.shownDuration(.milliseconds(3_700), countsDown: false), .milliseconds(3_700))

        let model = AppModel(repository: InMemorySessionRepository(), clock: ContinuousMonotonicClock(), refreshScheduler: TestRefreshScheduler(), notificationScheduler: RecordingNotificationScheduler())
        let activity = try model.createActivity(named: "Writing")
        try model.startTimer(for: activity.id, duration: .seconds(1_500))
        XCTAssertEqual(SessionPresentation.largeClockText(for: model.displayedDuration), "25:00")
    }

    func testCounterRefreshIsTimedToTheNextWholeSecond() {
        XCTAssertEqual(AppModel.timeToNextSecond(of: .milliseconds(3_700), countsDown: false), .milliseconds(300))
        XCTAssertEqual(AppModel.timeToNextSecond(of: .milliseconds(3_700), countsDown: true), .milliseconds(700))
        XCTAssertEqual(AppModel.timeToNextSecond(of: .seconds(3), countsDown: false), .seconds(1))
    }

    func testRepeatingScheduleDoesNotDrift() async throws {
        let clock = ContinuousClock()
        let start = clock.now
        var runs = 0
        let task = TaskRefreshScheduler().scheduleRepeating(after: .milliseconds(50), every: .milliseconds(50)) {
            runs += 1
            // Slow work must not push the later runs back.
            Thread.sleep(forTimeInterval: 0.02)
        }
        defer { task.cancel() }
        while runs < 20, start.duration(to: clock.now) < .seconds(10) { try await Task.sleep(for: .milliseconds(2)) }

        XCTAssertGreaterThanOrEqual(runs, 20)
        XCTAssertLessThan(start.duration(to: clock.now), .milliseconds(1_250))
    }

    func testLifecycleRecoversInterruptedDeliveriesOnlyOnceAtLaunch() throws {
        let repository = InMemorySessionRepository()
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: TestRefreshScheduler())
        let lifecycle = AppLifecycleController()

        try lifecycle.start(model: model)
        try lifecycle.start(model: model)

        XCTAssertEqual(repository.recoveryCallCount, 1)
    }

    func testConstructingAppModelDoesNotRecoverInterruptedDeliveries() {
        let repository = InMemorySessionRepository()
        _ = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: TestRefreshScheduler())

        XCTAssertEqual(repository.recoveryCallCount, 0)
    }

    func testLifecycleTerminationSnapshotsPausedMonotonicDuration() throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler())
        let activity = try model.createActivity(named: "Writing")
        try model.startStopwatch(for: activity.id)
        clock.advance(by: .seconds(25))

        try AppLifecycleController().snapshotForTermination(model: model)

        XCTAssertEqual(repository.savedActiveSnapshot?.duration, .seconds(25))
        XCTAssertEqual(repository.savedActiveSnapshot?.state, .paused)
        XCTAssertTrue(repository.savedCompletedSessions.isEmpty)
    }

    func testRestoredSessionResumesFromStoredPausedDuration() throws {
        let repository = InMemorySessionRepository()
        let activityID = UUID()
        let snapshot = ActiveSessionSnapshot(id: UUID(), activityID: activityID, titleSnapshot: "Writing", mode: .stopwatch, configuredDuration: nil, duration: .seconds(25), state: .paused)
        try repository.saveActive(snapshot)
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: TestRefreshScheduler())
        try model.loadPersistedState()

        try model.resumeRestoredSession()

        XCTAssertEqual(model.activeSession?.state, .running)
        XCTAssertEqual(model.displayedDuration, .seconds(25))
        XCTAssertNil(model.restorableSession)
        XCTAssertEqual(repository.savedActiveSnapshot?.id, snapshot.id)
    }

    func testDiscardingRestoredSessionCreatesNoCompletedSession() throws {
        let repository = InMemorySessionRepository()
        let snapshot = ActiveSessionSnapshot(id: UUID(), activityID: UUID(), titleSnapshot: "Writing", mode: .stopwatch, configuredDuration: nil, duration: .seconds(25), state: .paused)
        try repository.saveActive(snapshot)
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: TestRefreshScheduler())
        try model.loadPersistedState()

        try model.discardRestoredSession()

        XCTAssertNil(model.restorableSession)
        XCTAssertNil(repository.savedActiveSnapshot)
        XCTAssertTrue(repository.savedCompletedSessions.isEmpty)
    }

    func testOverdueTimerDeadlinePersistsNaturalCompletion() throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let scheduler = TestRefreshScheduler()
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: scheduler)
        let activity = try model.createActivity(named: "Writing")
        try model.startTimer(for: activity.id, duration: .seconds(60))
        clock.advance(by: .seconds(60))

        scheduler.fireActiveDeadlineTasks()

        XCTAssertEqual(repository.savedCompletedSessions.map(\.duration), [.seconds(60)])
        XCTAssertNil(model.activeSession)
    }

    func testStopwatchResetPersistenceFailureClearsRuntimeTasksAndReportsError() throws {
        let repository = InMemorySessionRepository()
        repository.shouldFailSavingCompletedSession = true
        let scheduler = TestRefreshScheduler()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: scheduler)
        let activity = try model.createActivity(named: "Writing")
        try model.startStopwatch(for: activity.id)
        clock.advance(by: .seconds(25))

        XCTAssertThrowsError(try model.reset())

        XCTAssertNil(model.activeSession)
        XCTAssertTrue(scheduler.activeRepeatingIntervals.isEmpty)
        XCTAssertTrue(scheduler.activeDeadlineDurations.isEmpty)
        XCTAssertNotNil(model.lastError)
    }

    func testTimerDeadlineReloadFailureClearsRuntimeTasksAndReportsError() throws {
        let repository = InMemorySessionRepository()
        repository.shouldFailLoadingCompletedSessions = true
        let scheduler = TestRefreshScheduler()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: scheduler)
        let activity = try model.createActivity(named: "Writing")
        try model.startTimer(for: activity.id, duration: .seconds(60))
        clock.advance(by: .seconds(60))

        scheduler.fireActiveDeadlineTasks()

        XCTAssertNil(model.activeSession)
        XCTAssertTrue(scheduler.activeRepeatingIntervals.isEmpty)
        XCTAssertTrue(scheduler.activeDeadlineDurations.isEmpty)
        XCTAssertNotNil(model.lastError)
    }

    func testTicksUpdateTheCounterButNotTheRestOfTheWindow() throws {
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let scheduler = TestRefreshScheduler()
        let model = AppModel(repository: InMemorySessionRepository(), clock: clock, refreshScheduler: scheduler)
        let activity = try model.createActivity(named: "Writing")
        try model.startStopwatch(for: activity.id)
        var modelChanges = 0
        var counterChanges = 0
        let subscriptions = [
            model.objectWillChange.sink { modelChanges += 1 },
            model.counter.objectWillChange.sink { counterChanges += 1 }
        ]

        for _ in 0..<3 {
            clock.advance(by: .seconds(1))
            scheduler.fireActiveRepeatingTasks()
        }

        XCTAssertEqual(model.displayedDuration, .seconds(3))
        XCTAssertEqual(counterChanges, 3)
        XCTAssertEqual(modelChanges, 0)
        try model.pause()
        XCTAssertGreaterThan(modelChanges, 0)
        withExtendedLifetime(subscriptions) { }
    }

    func testWindowCountsAsOnScreenWhileAnyPartOfItCanBeSeen() {
        let observer = WindowVisibilityObserver()
        observer.update(state: .hidden)
        XCTAssertFalse(observer.isOnScreen)
        // Beside another app, the window goes on moving.
        observer.update(state: .inactive)
        XCTAssertTrue(observer.isOnScreen)
        observer.update(state: .occluded)
        XCTAssertFalse(observer.isOnScreen)
        observer.update(state: .visible)
        XCTAssertTrue(observer.isOnScreen)
    }

    func testWindowVisibilityObserverStopsStopwatchRefreshWhenWindowBecomesInactive() throws {
        let repository = InMemorySessionRepository()
        let scheduler = TestRefreshScheduler()
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: scheduler)
        let observer = WindowVisibilityObserver()
        observer.bind(model: model)
        observer.update(state: .visible)
        let activity = try model.createActivity(named: "Writing")
        try model.startStopwatch(for: activity.id)

        observer.update(state: .inactive)

        XCTAssertTrue(scheduler.activeRepeatingIntervals.isEmpty)
        XCTAssertTrue(scheduler.activeDeadlineDurations.isEmpty)
    }

    func testWindowVisibilityObserverKeepsOnlyTimerDeadlineWhenWindowIsOccluded() throws {
        let repository = InMemorySessionRepository()
        let scheduler = TestRefreshScheduler()
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: scheduler)
        let observer = WindowVisibilityObserver()
        observer.bind(model: model)
        observer.update(state: .visible)
        let activity = try model.createActivity(named: "Writing")
        try model.startTimer(for: activity.id, duration: .seconds(60))

        observer.update(state: .occluded)

        XCTAssertTrue(scheduler.activeRepeatingIntervals.isEmpty)
        XCTAssertEqual(scheduler.activeDeadlineDurations, [.seconds(60)])
    }

    func testWindowVisibilityObserverKeepsOnlyTimerDeadlineWhenMinimizedOrSheetObscured() throws {
        let repository = InMemorySessionRepository()
        let scheduler = TestRefreshScheduler()
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: scheduler)
        let observer = WindowVisibilityObserver()
        observer.bind(model: model)
        observer.update(state: .visible)
        let activity = try model.createActivity(named: "Writing")
        try model.startTimer(for: activity.id, duration: .seconds(60))

        observer.update(state: WindowVisibilityState(appIsActive: true, windowIsKey: true, windowIsVisible: true, windowIsMiniaturized: true, windowIsOccluded: false, isObscuredBySheet: false))
        XCTAssertTrue(scheduler.activeRepeatingIntervals.isEmpty)
        XCTAssertEqual(scheduler.activeDeadlineDurations, [.seconds(60)])

        observer.update(state: WindowVisibilityState(appIsActive: true, windowIsKey: false, windowIsVisible: true, windowIsMiniaturized: false, windowIsOccluded: false, isObscuredBySheet: true))
        XCTAssertTrue(scheduler.activeRepeatingIntervals.isEmpty)
        XCTAssertEqual(scheduler.activeDeadlineDurations, [.seconds(60)])
    }

    func testBeginSheetNotificationImmediatelyStopsStopwatchRefreshAndEndSheetRestoresIt() async throws {
        var state = WindowVisibilityState.visible
        let observer = WindowVisibilityObserver { _ in state }
        let repository = InMemorySessionRepository()
        let scheduler = TestRefreshScheduler()
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: scheduler)
        let window = NSWindow()
        observer.bind(model: model)
        observer.attach(to: window)
        let activity = try model.createActivity(named: "Writing")
        try model.startStopwatch(for: activity.id)

        state = WindowVisibilityState(appIsActive: true, windowIsKey: true, windowIsVisible: true, windowIsMiniaturized: false, windowIsOccluded: false, isObscuredBySheet: true)
        NotificationCenter.default.post(name: NSWindow.willBeginSheetNotification, object: window)
        await Task.yield()

        XCTAssertTrue(scheduler.activeRepeatingIntervals.isEmpty)
        XCTAssertTrue(scheduler.activeDeadlineDurations.isEmpty)

        state = .visible
        NotificationCenter.default.post(name: NSWindow.didEndSheetNotification, object: window)
        await Task.yield()

        XCTAssertEqual(scheduler.activeRepeatingIntervals, [.seconds(1)])
    }

    func testEndSheetNotificationKeepsOnlyTimerDeadlineWhenAppRemainsInactive() async throws {
        var state = WindowVisibilityState.visible
        let observer = WindowVisibilityObserver { _ in state }
        let repository = InMemorySessionRepository()
        let scheduler = TestRefreshScheduler()
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: scheduler)
        let window = NSWindow()
        observer.bind(model: model)
        observer.attach(to: window)
        let activity = try model.createActivity(named: "Writing")
        try model.startTimer(for: activity.id, duration: .seconds(60))

        state = WindowVisibilityState(appIsActive: true, windowIsKey: true, windowIsVisible: true, windowIsMiniaturized: false, windowIsOccluded: false, isObscuredBySheet: true)
        NotificationCenter.default.post(name: NSWindow.willBeginSheetNotification, object: window)
        await Task.yield()

        XCTAssertTrue(scheduler.activeRepeatingIntervals.isEmpty)
        XCTAssertEqual(scheduler.activeDeadlineDurations, [.seconds(60)])

        state = .inactive
        NotificationCenter.default.post(name: NSWindow.didEndSheetNotification, object: window)
        await Task.yield()

        XCTAssertTrue(scheduler.activeRepeatingIntervals.isEmpty)
        XCTAssertEqual(scheduler.activeDeadlineDurations, [.seconds(60)])
    }

    func testNaturalTimerCompletionPersistsBothDestinationJobsBeforeStartingDelivery() async throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let delivery = RecordingDeliveryCoordinator()
        let model = AppModel(
            repository: repository,
            clock: clock,
            refreshScheduler: TestRefreshScheduler(),
            deliveryCoordinator: delivery,
            notificationScheduler: RecordingNotificationScheduler()
        )
        let activity = try model.createActivity(named: "Writing")
        try model.startTimer(for: activity.id, duration: .seconds(60))
        clock.advance(by: .seconds(60))

        try model.completeTimerIfDueForTesting()
        let deliveryStarted = await delivery.waitForDeliverAllCallCount(1)
        XCTAssertTrue(deliveryStarted)

        XCTAssertEqual(repository.savedCompletedSessions.count, 1)
        XCTAssertEqual(Set(repository.jobs.map(\.destination)), Set(DeliveryDestination.allCases))
        let deliveryCalls = await delivery.deliverAllCallCount
        XCTAssertEqual(deliveryCalls, 1)
    }

    func testTimerNotificationUsesStableRuntimeIdentifierAndPauseResumeReplacesDeadline() async throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let notifications = RecordingNotificationScheduler()
        let model = AppModel(
            repository: repository,
            clock: clock,
            refreshScheduler: TestRefreshScheduler(),
            deliveryCoordinator: RecordingDeliveryCoordinator(),
            notificationScheduler: notifications
        )
        let activity = try model.createActivity(named: "Writing")

        try model.startTimer(for: activity.id, duration: .seconds(60))
        let firstRequestScheduled = await notifications.waitForRequestCount(1)
        XCTAssertTrue(firstRequestScheduled)
        let first = await notifications.requests
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first[0].deadline, Date(timeIntervalSince1970: 1_060))
        let identifier = first[0].identifier

        clock.advance(by: .seconds(10))
        try model.pause()
        let pauseRemovalCompleted = await notifications.waitForRemovalCount(1)
        XCTAssertTrue(pauseRemovalCompleted)
        let removed = await notifications.removed
        XCTAssertFalse(removed.isEmpty)
        XCTAssertTrue(removed.allSatisfy { $0 == identifier })

        try model.resume()
        let resumedRequestScheduled = await notifications.waitForRequestCount(2)
        XCTAssertTrue(resumedRequestScheduled)
        let requests = await notifications.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[1].identifier, identifier)
        XCTAssertEqual(requests[1].deadline, Date(timeIntervalSince1970: 1_060))
    }

    func testCompletionPersistenceFailureDoesNotStartDeliveryOrTouchNotificationBoundary() async throws {
        let repository = InMemorySessionRepository()
        repository.shouldFailSavingCompletedSession = true
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let delivery = RecordingDeliveryCoordinator()
        let notifications = RecordingNotificationScheduler()
        let model = AppModel(
            repository: repository,
            clock: clock,
            refreshScheduler: TestRefreshScheduler(),
            deliveryCoordinator: delivery,
            notificationScheduler: notifications
        )
        let activity = try model.createActivity(named: "Writing")
        try model.startStopwatch(for: activity.id)
        clock.advance(by: .seconds(5))

        XCTAssertThrowsError(try model.reset())
        XCTAssertEqual(delivery.deliverAllCallCountSynchronously, 0)
        let notificationOperations = await notifications.operationCount
        XCTAssertEqual(notificationOperations, 0)
    }

    func testTimerCancelRemovesItsNotificationButNaturalCompletionKeepsIt() async throws {
        let repository = InMemorySessionRepository()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let notifications = RecordingNotificationScheduler()
        let model = AppModel(repository: repository, clock: clock, refreshScheduler: TestRefreshScheduler(), deliveryCoordinator: RecordingDeliveryCoordinator(), notificationScheduler: notifications)
        let activity = try model.createActivity(named: "Writing")

        try model.startStopwatch(for: activity.id)
        let stopwatchRequests = await notifications.requests
        XCTAssertTrue(stopwatchRequests.isEmpty)
        try model.cancel()
        let removedAfterStopwatchCancel = await notifications.removed
        XCTAssertTrue(removedAfterStopwatchCancel.isEmpty)

        try model.startTimer(for: activity.id, duration: .seconds(60))
        let firstTimerRequestScheduled = await notifications.waitForRequestCount(1)
        XCTAssertTrue(firstTimerRequestScheduled)
        let timerRequests = await notifications.requests
        let identifier = try XCTUnwrap(timerRequests.first?.identifier)
        try model.cancel()
        let cancellationRemovalCompleted = await notifications.waitForRemovalCount(1)
        XCTAssertTrue(cancellationRemovalCompleted)
        let removedAfterCancel = await notifications.removed
        XCTAssertFalse(removedAfterCancel.isEmpty)
        XCTAssertTrue(removedAfterCancel.allSatisfy { $0 == identifier })
        let cancellationRemovalCount = removedAfterCancel.count

        try model.startTimer(for: activity.id, duration: .seconds(60))
        let secondTimerRequestScheduled = await notifications.waitForRequestCount(2)
        XCTAssertTrue(secondTimerRequestScheduled)
        let secondTimerRequests = await notifications.requests
        XCTAssertEqual(secondTimerRequests.count, 2)
        clock.advance(by: .seconds(60))
        try model.completeTimerIfDueForTesting()
        try await Task.sleep(for: .milliseconds(100))
        let removed = await notifications.removed
        XCTAssertEqual(removed.count, cancellationRemovalCount)
    }

    func testDeniedTimerNotificationAuthorizationLeavesTimerRunningAndReportsSanitizedError() async throws {
        let repository = InMemorySessionRepository()
        let notifications = RecordingNotificationScheduler(granted: false)
        let model = AppModel(repository: repository, clock: TestClock(date: Date(timeIntervalSince1970: 1_000)), refreshScheduler: TestRefreshScheduler(), deliveryCoordinator: RecordingDeliveryCoordinator(), notificationScheduler: notifications)
        let activity = try model.createActivity(named: "Writing")

        try model.startTimer(for: activity.id, duration: .seconds(60))
        await Task.yield()

        XCTAssertEqual(model.activeSession?.state, .running)
        let deniedRequests = await notifications.requests
        XCTAssertTrue(deniedRequests.isEmpty)
        XCTAssertEqual(model.lastError, "Timer notification could not be scheduled. Enable notifications in System Settings and try again.")
    }

    func testRefreshingNotificationAuthorizationPublishesDeniedState() async {
        let notifications = RecordingNotificationScheduler(granted: false)
        let model = AppModel(
            repository: InMemorySessionRepository(),
            clock: TestClock(date: .now),
            refreshScheduler: TestRefreshScheduler(),
            notificationScheduler: notifications
        )

        await model.refreshNotificationAuthorizationState().value

        XCTAssertEqual(model.notificationAuthorizationState, .denied)
    }

}

@MainActor
private final class InMemorySessionRepository: SessionRepository {
    private(set) var savedCompletedSessions: [CompletedSession] = []
    private var storedActivities: [Activity] = []
    private var activeSnapshot: ActiveSessionSnapshot?
    var savedActiveSnapshot: ActiveSessionSnapshot? { activeSnapshot }
    private(set) var recoveryCallCount = 0
    private(set) var jobs: [DestinationDelivery] = []
    var shouldFailSavingCompletedSession = false
    var shouldFailLoadingCompletedSessions = false
    var shouldFailSavingActiveSession = false

    func createActivity(named name: ActivityName, createdAt: Date) throws -> Activity {
        let activity = Activity(id: UUID(), name: name, createdAt: createdAt, isPinned: false)
        storedActivities.append(activity)
        return activity
    }

    func renameActivity(_ id: UUID, to name: ActivityName) throws -> Activity {
        guard let index = storedActivities.firstIndex(where: { $0.id == id }) else {
            throw SessionRepositoryError.activityNotFound
        }
        guard !storedActivities.contains(where: { $0.id != id && $0.name == name }) else {
            throw SessionRepositoryError.activityNameConflict
        }
        let activity = Activity(id: id, name: name, createdAt: storedActivities[index].createdAt, isPinned: storedActivities[index].isPinned)
        storedActivities[index] = activity
        return activity
    }

    func deleteActivity(_ id: UUID) throws {
        guard let index = storedActivities.firstIndex(where: { $0.id == id }) else {
            throw SessionRepositoryError.activityNotFound
        }
        guard activeSnapshot?.activityID != id else {
            throw SessionRepositoryError.activityHasActiveSession
        }
        storedActivities.remove(at: index)
    }
    func setActivityPinned(_ id: UUID, isPinned: Bool) throws {
        guard let index = storedActivities.firstIndex(where: { $0.id == id }) else {
            throw SessionRepositoryError.activityNotFound
        }
        let activity = storedActivities[index]
        storedActivities[index] = Activity(id: activity.id, name: activity.name, createdAt: activity.createdAt, isPinned: isPinned)
    }
    func moveActivity(_ id: UUID, toPlaceOf otherID: UUID) throws {}
    func activities() throws -> [Activity] {
        storedActivities.sorted {
            if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
    func saveCompleted(_ session: CompletedSession) throws {
        guard !shouldFailSavingCompletedSession else { throw TestRepositoryError.persistenceFailed }
        savedCompletedSessions.append(session)
        jobs += DeliveryDestination.allCases.map {
            DestinationDelivery(sessionID: session.id, destination: $0, phase: .pending, errorCategory: nil, retryNotBefore: nil)
        }
    }
    func updateCompletedSession(_ id: UUID, duration: Duration, completedAt: Date) throws {
        guard let index = savedCompletedSessions.firstIndex(where: { $0.id == id }) else { throw SessionRepositoryError.sessionNotFound }
        let old = savedCompletedSessions[index]
        savedCompletedSessions[index] = CompletedSession(id: id, activityID: old.activityID, titleSnapshot: old.titleSnapshot, mode: old.mode, duration: duration, completedAt: completedAt, deliveryState: old.deliveryState)
    }
    func deleteCompletedSession(_ id: UUID) throws {
        guard savedCompletedSessions.contains(where: { $0.id == id }) else { throw SessionRepositoryError.sessionNotFound }
        savedCompletedSessions.removeAll { $0.id == id }
        jobs.removeAll { $0.sessionID == id }
    }
    func completedSessions() throws -> [CompletedSession] {
        guard !shouldFailLoadingCompletedSessions else { throw TestRepositoryError.persistenceFailed }
        return savedCompletedSessions
    }
    func pendingDeliverySessions() throws -> [CompletedSession] { [] }
    func deliveryRecords(for sessionID: UUID) throws -> [DestinationDelivery] { jobs.filter { $0.sessionID == sessionID } }
    func pendingDeliveryRecords(for destination: DeliveryDestination, at date: Date) throws -> [DestinationDelivery] { jobs.filter { $0.destination == destination && $0.phase == .pending } }
    func claimDelivery(sessionID: UUID, destination: DeliveryDestination, at date: Date) throws -> DestinationDelivery? { nil }
    func markDeliverySucceeded(sessionID: UUID, destination: DeliveryDestination) throws {}
    func markDeliveryFailed(sessionID: UUID, destination: DeliveryDestination, errorCategory: String, retryNotBefore: Date?) throws {}
    func retryDelivery(sessionID: UUID, destination: DeliveryDestination) throws {}
    func recoverInterruptedDeliveries() throws { recoveryCallCount += 1 }
    func updateDeliveryState(sessionID: UUID, to state: DeliveryState) throws { fatalError("unused") }
    func saveActive(_ snapshot: ActiveSessionSnapshot?) throws {
        guard !shouldFailSavingActiveSession else { throw TestRepositoryError.persistenceFailed }
        activeSnapshot = snapshot
    }
    func loadActive() throws -> ActiveSessionSnapshot? { activeSnapshot }
}

private enum TestRepositoryError: Error { case persistenceFailed }

@MainActor
private final class TestRefreshScheduler: RefreshScheduling {
    private var repeatingTasks: [(Duration, TestRefreshTask)] = []
    private var deadlineTasks: [(Duration, TestRefreshTask)] = []
    private var checkpointTasks: [TestRefreshTask] = []
    var hasActiveCheckpoints: Bool { checkpointTasks.contains { !$0.isCancelled } }

    var activeRepeatingIntervals: [Duration] { repeatingTasks.filter { !$0.1.isCancelled }.map(\.0) }
    var activeDeadlineDurations: [Duration] { deadlineTasks.filter { !$0.1.isCancelled }.map(\.0) }

    func scheduleCheckpoints(every interval: Duration, action: @escaping @MainActor () -> Void) -> any RefreshTask {
        let task = TestRefreshTask(action: action)
        checkpointTasks.append(task)
        return task
    }

    func scheduleRepeating(after first: Duration, every interval: Duration, action: @escaping @MainActor () -> Void) -> any RefreshTask {
        let task = TestRefreshTask(action: action)
        repeatingTasks.append((interval, task))
        return task
    }

    func scheduleDeadline(after duration: Duration, action: @escaping @MainActor () -> Void) -> any RefreshTask {
        let task = TestRefreshTask(action: action)
        deadlineTasks.append((duration, task))
        return task
    }

    func fireActiveRepeatingTasks() {
        repeatingTasks.filter { !$0.1.isCancelled }.forEach { $0.1.fire() }
    }

    func fireActiveCheckpoints() {
        checkpointTasks.filter { !$0.isCancelled }.forEach { $0.fire() }
    }

    func fireActiveDeadlineTasks() {
        deadlineTasks.filter { !$0.1.isCancelled }.forEach { $0.1.fire() }
    }
}

@MainActor
private final class TestRefreshTask: RefreshTask {
    private let action: @MainActor () -> Void
    private(set) var isCancelled = false

    init(action: @escaping @MainActor () -> Void = {}) { self.action = action }
    func cancel() { isCancelled = true }
    func fire() { action() }
}

@MainActor
private final class RecordingDeliveryCoordinator: DeliveryCoordinating {
    private(set) var deliverAllCallCountSynchronously = 0
    var deliverAllCallCount: Int { deliverAllCallCountSynchronously }

    func deliverAllPending() async -> [DeliveryAttemptResult] {
        deliverAllCallCountSynchronously += 1
        return []
    }

    func deliverPending(destination: DeliveryDestination) async -> [DeliveryAttemptResult] { [] }
    func retry(sessionID: UUID, destination: DeliveryDestination) async -> DeliveryAttemptResult {
        DeliveryAttemptResult(sessionID: sessionID, destination: destination, outcome: .skipped)
    }

    func waitForDeliverAllCallCount(_ count: Int) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while deliverAllCallCountSynchronously < count, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
        return deliverAllCallCountSynchronously >= count
    }
}

private struct UnansweredNotificationScheduler: NotificationScheduling {
    func authorizationState() async -> NotificationAuthorizationState { .notDetermined }
    func requestAuthorization() async throws -> Bool { try await Task.sleep(for: .seconds(5)); return false }
    func schedule(identifier: String, at deadline: Date, title: String) async throws {}
    func remove(identifier: String) async {}
}

private actor RecordingNotificationScheduler: NotificationScheduling {
    private(set) var requests = [TimerNotificationRequest]()
    private(set) var removed = [String]()
    var operationCount: Int { requests.count + removed.count }

    private let granted: Bool
    init(granted: Bool = true) { self.granted = granted }

    func authorizationState() async -> NotificationAuthorizationState { granted ? .authorized : .denied }
    func requestAuthorization() async throws -> Bool { granted }
    func schedule(identifier: String, at deadline: Date, title: String) async throws {
        requests.append(TimerNotificationRequest(identifier: identifier, deadline: deadline, title: title))
    }
    func remove(identifier: String) async { removed.append(identifier) }

    func waitForRequestCount(_ count: Int) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while requests.count < count, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
        return requests.count >= count
    }

    func waitForRemovalCount(_ count: Int) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while removed.count < count, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
        return removed.count >= count
    }
}
