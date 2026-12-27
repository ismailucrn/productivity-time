import AppKit
import XCTest
@testable import ProductivityTime

@MainActor
final class MenuBarTimerTests: XCTestCase {
    func testClockTextShowsHoursOnlyWhenNeededAndClampsNegativeValues() {
        XCTAssertEqual(MenuBarPresentation.clockText(for: .seconds(1_500)), "25:00")
        XCTAssertEqual(MenuBarPresentation.clockText(for: .seconds(65)), "1:05")
        XCTAssertEqual(MenuBarPresentation.clockText(for: .seconds(3_661)), "1:01:01")
        XCTAssertEqual(MenuBarPresentation.clockText(for: .seconds(-4)), "0:00")
    }

    func testPresentationExistsOnlyForAnActiveSession() {
        XCTAssertNil(MenuBarPresentation.make(session: nil, duration: .zero))
        XCTAssertNil(MenuBarPresentation.make(session: session(mode: .timer, state: .idle), duration: .zero))
    }

    func testPresentationOffersTheActionsForModeAndState() {
        let timer = MenuBarPresentation.make(session: session(mode: .timer, state: .running), duration: .seconds(60))
        XCTAssertEqual(timer?.actions, [.pause, .cancelTimer])
        XCTAssertEqual(timer?.systemImage, "timer")
        XCTAssertEqual(timer?.header, "Writing (Timer, Running)")

        let stopwatch = MenuBarPresentation.make(session: session(mode: .stopwatch, state: .paused), duration: .seconds(60))
        XCTAssertEqual(stopwatch?.actions, [.resume, .completeSession, .discard])
        XCTAssertEqual(stopwatch?.systemImage, "pause.fill")
    }

    func testMenuAsksAboutSleepWhenCompleting() throws {
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = try makeModel(clock: clock)
        let activity = try model.createActivity(named: "Writing")
        let controller = MenuBarTimerController(model: model, openMainWindow: {})
        for (title, expected) in [("Complete Without 47 min of Sleep", Duration.seconds(600)), ("Complete With 47 min of Sleep", .seconds(3_420))] {
            try model.startStopwatch(for: activity.id)
            clock.advance(by: .seconds(600))
            model.macWillSleep()
            clock.sleep(for: .seconds(2_820))
            model.macDidWake()

            let menu = NSMenu()
            controller.menuNeedsUpdate(menu)
            XCTAssertNil(menu.item(withTitle: "Complete Session"))
            try choose(title, in: menu)

            XCTAssertNil(model.activeSession)
            XCTAssertTrue(model.completedSessions.contains { $0.duration == expected })
        }
    }

    func testItemFollowsTheTimerWhileTheWindowIsHiddenAndDisappearsOnCancel() async throws {
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_000))
        let model = try makeModel(clock: clock)
        let activity = try model.createActivity(named: "Writing")
        let controller = MenuBarTimerController(model: model, openMainWindow: {})
        model.setCounterVisible(false)
        XCTAssertFalse(controller.isShowingItem)

        try model.startTimer(for: activity.id, duration: .seconds(1_500))
        XCTAssertEqual(controller.itemTitle, "25:00")

        clock.advance(by: .seconds(61))
        let deadline = ContinuousClock.now + .seconds(5)
        while controller.itemTitle != "23:59", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(controller.itemTitle, "23:59")

        try model.pause()
        XCTAssertTrue(controller.isShowingItem)

        try model.cancel()
        XCTAssertFalse(controller.isShowingItem)
    }

    func testMenuActionsControlTheSessionAndIgnoreAnEndedOne() throws {
        let model = try makeModel(clock: TestClock(date: Date(timeIntervalSince1970: 1_000)))
        let activity = try model.createActivity(named: "Writing")
        let controller = MenuBarTimerController(model: model, openMainWindow: {})
        try model.startTimer(for: activity.id, duration: .seconds(60))

        let menu = NSMenu()
        controller.menuNeedsUpdate(menu)
        try choose("Pause", in: menu)
        XCTAssertEqual(model.activeSession?.state, .paused)

        controller.menuNeedsUpdate(menu)
        try choose("Resume", in: menu)
        XCTAssertEqual(model.activeSession?.state, .running)

        controller.menuNeedsUpdate(menu)
        try choose("Cancel Timer", in: menu)
        XCTAssertNil(model.activeSession)

        try model.startTimer(for: activity.id, duration: .seconds(60))
        try choose("Cancel Timer", in: menu)
        XCTAssertNotNil(model.activeSession)
        XCTAssertNil(model.lastError)
    }

    func testOpenItemRequestsTheMainWindow() throws {
        let model = try makeModel(clock: TestClock(date: Date(timeIntervalSince1970: 1_000)))
        let activity = try model.createActivity(named: "Writing")
        var openCount = 0
        let controller = MenuBarTimerController(model: model, openMainWindow: { openCount += 1 })
        try model.startStopwatch(for: activity.id)

        let menu = NSMenu()
        controller.menuNeedsUpdate(menu)
        try choose("Open Productivity Time", in: menu)

        XCTAssertEqual(openCount, 1)
    }

    func testClosingTheWindowKeepsTheAppOpenOnlyDuringASession() throws {
        let model = try makeModel(clock: TestClock(date: Date(timeIntervalSince1970: 1_000)))
        let activity = try model.createActivity(named: "Writing")
        let lifecycle = AppLifecycleController()
        try lifecycle.start(model: model)
        try model.startStopwatch(for: activity.id)
        lifecycle.mainWindowWillClose()
        XCTAssertFalse(lifecycle.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))

        // AppKit asks again when the menu bar item goes away.
        try model.cancel()
        XCTAssertFalse(lifecycle.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))

        lifecycle.mainWindowDidOpen()
        lifecycle.mainWindowWillClose()
        XCTAssertTrue(lifecycle.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
    }

    private func choose(_ title: String, in menu: NSMenu) throws {
        let item = try XCTUnwrap(menu.items.first { $0.title == title })
        let target = try XCTUnwrap(item.target as? NSObject)
        _ = target.perform(try XCTUnwrap(item.action), with: item)
    }

    private func makeModel(clock: TestClock) throws -> AppModel {
        AppModel(
            repository: try SwiftDataStore(container: SwiftDataStore.makeInMemoryContainer()),
            clock: clock,
            refreshScheduler: TaskRefreshScheduler(),
            deliveryCoordinator: IdleDeliveryCoordinator(),
            notificationScheduler: IdleNotificationScheduler()
        )
    }

    private func session(mode: SessionMode, state: TimerState) -> ActiveSessionPresentation {
        ActiveSessionPresentation(id: UUID(), activityID: UUID(), title: "Writing", mode: mode, state: state, configuredDuration: nil)
    }
}

@MainActor
private final class IdleDeliveryCoordinator: DeliveryCoordinating {
    func deliverPending(destination: DeliveryDestination) async -> [DeliveryAttemptResult] { [] }
    func deliverAllPending() async -> [DeliveryAttemptResult] { [] }
    func retry(sessionID: UUID, destination: DeliveryDestination) async -> DeliveryAttemptResult {
        DeliveryAttemptResult(sessionID: sessionID, destination: destination, outcome: .skipped)
    }
}

private actor IdleNotificationScheduler: NotificationScheduling {
    func authorizationState() async -> NotificationAuthorizationState { .authorized }
    func requestAuthorization() async throws -> Bool { true }
    func schedule(identifier: String, at deadline: Date, title: String) async throws {}
    func remove(identifier: String) async {}
}
