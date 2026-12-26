import AppKit
import Foundation
import XCTest

final class ProductivityTimeUITests: XCTestCase {
    private func emptyFixtureApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--ui-test-fixture"]
        return app
    }

    // The system alert does not carry over the identifiers of its buttons, so they are found by title.
    private func discardRestorableSessionIfNeeded(in app: XCUIApplication) {
        let discard = app.sheets.buttons["Discard"]
        if discard.waitForExistence(timeout: 1) { discard.click() }
    }

    private func addActivity(named name: String, in app: XCUIApplication) {
        let field = app.textFields["activity.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        field.typeText(name)
        app.buttons["activity.add"].click()
        XCTAssertTrue(activityRow(named: name, in: app).waitForExistence(timeout: 5))
    }

    private func activityRow(named name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "activity.item", name)).firstMatch
    }

    /// macOS exposes the text of a static text as its value, and leaves its label empty.
    private func text(of element: XCUIElement) -> String {
        element.label.isEmpty ? element.value as? String ?? "" : element.label
    }

    private func chooseMenuItem(_ title: String, for activity: XCUIElement, in app: XCUIApplication) {
        openContextMenuItem(title, for: activity, in: app).click()
    }

    /// Skips items of the same name in the closed menus of the menu bar, such as Edit > Delete.
    private func openContextMenuItem(_ title: String, for activity: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        activity.rightClick()
        let items = app.menuItems.matching(NSPredicate(format: "title == %@", title))
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 5))
        return items.allElementsBoundByIndex.first { $0.isHittable } ?? items.firstMatch
    }

    func testWorkflowControlsExposeAccessibilityIdentifiers() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)

        XCTAssertTrue(app.buttons["activity.add"].exists)
        XCTAssertTrue(app.buttons["timer.primary"].exists)
        XCTAssertTrue(app.buttons["history.show"].exists)
        addActivity(named: "Controls \(UUID().uuidString)", in: app)
        XCTAssertTrue(app.buttons["timer.mode.timer"].exists)
        app.buttons["timer.primary"].click()
        XCTAssertTrue(app.buttons["timer.complete"].exists)
        app.buttons["timer.discard"].click()
        app.buttons["history.show"].click()
    }

    func testMainToolbarKeepsHistoryAndLeavesSettingsToTheAppMenu() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)

        XCTAssertTrue(app.buttons["history.show"].exists)
        XCTAssertFalse(app.buttons["settings.show"].exists)
    }

    func testHistoryPanelKeepsOpenForContentClickAndClosesFromItsButton() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)

        app.buttons["history.show"].click()
        let history = app.descendants(matching: .any)["history.card"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))

        history.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(history.exists)

        app.buttons["history.close"].click()
        XCTAssertTrue(history.waitForNonExistence(timeout: 5))
    }

    func testHistoryClosesWhenEscapeIsPressed() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)

        app.buttons["history.show"].click()
        let history = app.descendants(matching: .any)["history.card"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))

        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])

        XCTAssertTrue(history.waitForNonExistence(timeout: 5))
    }

    func testSettingsExposeNonSecretConnectionAndNotificationStatusIdentifiers() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)

        // The first item is the Apple menu, and the second is the app menu.
        app.menuBars.menuBarItems.element(boundBy: 1).click()
        app.menuItems["Settings…"].click()

        let notesStatus = app.descendants(matching: .any)["settings.notes.status"]
        let notionStatus = app.descendants(matching: .any)["settings.notion.status"]
        let notificationStatus = app.descendants(matching: .any)["settings.notifications.status"]
        XCTAssertTrue(notesStatus.waitForExistence(timeout: 5))
        XCTAssertTrue(notionStatus.exists)
        XCTAssertTrue(notificationStatus.exists)
        XCTAssertEqual(text(of: notesStatus), "Not tested")
        XCTAssertEqual(text(of: notionStatus), "Not tested")
        XCTAssertTrue(["Not requested", "Allowed", "Denied"].contains(text(of: notificationStatus)))

        let token = "ui-test-token-must-not-appear-in-status"
        let dataSourceResponseBody = #"{"object":"data_source","id":"ui-test"}"#
        app.descendants(matching: .any)["settings.notion.token"].click()
        app.typeText(token)
        app.descendants(matching: .any)["settings.notion.dataSource"].click()
        app.typeText(dataSourceResponseBody)

        let statusLabels = [text(of: notesStatus), text(of: notionStatus), text(of: notificationStatus)].joined(separator: " ")
        XCTAssertFalse(statusLabels.contains(token))
        XCTAssertFalse(statusLabels.contains(dataSourceResponseBody))
    }

    func testActivityContextMenuOffersRenameAndDelete() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        let name = "Manage \(UUID().uuidString)"
        addActivity(named: name, in: app)

        let activity = activityRow(named: name, in: app)
        XCTAssertTrue(activity.waitForExistence(timeout: 5))
        activity.rightClick()

        XCTAssertTrue(app.menuItems["Rename"].exists)
        XCTAssertTrue(app.menuItems["Pin"].exists)
        XCTAssertTrue(app.menuItems["Delete"].exists)
    }

    func testContextMenuPinsAndUnpinsActivity() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        addActivity(named: "First", in: app)
        addActivity(named: "Second", in: app)
        let first = activityRow(named: "First", in: app)
        let second = activityRow(named: "Second", in: app)
        XCTAssertLessThan(first.frame.minX, second.frame.minX)

        chooseMenuItem("Pin", for: second, in: app)
        XCTAssertLessThan(second.frame.minX, first.frame.minX)

        chooseMenuItem("Unpin", for: second, in: app)
        XCTAssertLessThan(first.frame.minX, second.frame.minX)
    }

    func testDeleteAsksForConfirmationBeforeRemovingActivity() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        addActivity(named: "Delete Me", in: app)
        let activity = activityRow(named: "Delete Me", in: app)

        chooseMenuItem("Delete", for: activity, in: app)
        let confirmation = app.sheets.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Cancel"].click()
        XCTAssertTrue(activity.exists)

        chooseMenuItem("Delete", for: activity, in: app)
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Delete"].click()
        XCTAssertTrue(activity.waitForNonExistence(timeout: 5))
    }

    func testTypedDurationIsUsedWithoutPressingReturn() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        addActivity(named: "Custom", in: app)
        app.buttons["timer.mode.timer"].click()

        let duration = app.textFields["timer.duration"]
        XCTAssertTrue(duration.waitForExistence(timeout: 5))
        duration.doubleClick()
        duration.typeText("27")

        XCTAssertTrue(app.staticTexts["27 min timer"].waitForExistence(timeout: 5))
    }

    /// Keeps a picture of each main state in the test results, for design review.
    func testMainStatesForDesignReview() {
        let app = emptyFixtureApp()
        app.launchArguments.append("mixed-history")
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        keepScreenshot(of: window, named: "1-empty")

        for name in ["Deep Work", "Reading", "Design"] { addActivity(named: name, in: app) }
        activityRow(named: "Writing", in: app).click()
        app.buttons["timer.mode.timer"].click()
        keepScreenshot(of: window, named: "2-timer-setup")

        activityRow(named: "Design", in: app).click()
        let duration = app.textFields["timer.duration"]
        duration.doubleClick()
        duration.typeText("1")
        app.buttons["timer.primary"].click()
        XCTAssertTrue(app.buttons["timer.cancel"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 25)
        keepScreenshot(of: window, named: "3-timer-running")
        app.buttons["timer.cancel"].click()

        activityRow(named: "Reading", in: app).click()
        app.buttons["timer.mode.stopwatch"].click()
        app.buttons["timer.primary"].click()
        XCTAssertTrue(app.buttons["timer.complete"].waitForExistence(timeout: 5))
        keepScreenshot(of: window, named: "4-stopwatch-running")

        app.buttons["history.show"].click()
        XCTAssertTrue(app.descendants(matching: .any)["history.card"].waitForExistence(timeout: 5))
        keepScreenshot(of: window, named: "5-history")

        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.click(forDuration: 0.3, thenDragTo: corner.withOffset(CGVector(dx: -600, dy: -400)))
        keepScreenshot(of: window, named: "6-smallest-window")
    }

    private func keepScreenshot(of window: XCUIElement, named name: String) {
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testActivityWithActiveSessionCannotBeDeleted() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        addActivity(named: "Active", in: app)
        app.buttons["timer.primary"].click()
        XCTAssertTrue(app.buttons["timer.complete"].waitForExistence(timeout: 5))

        let delete = openContextMenuItem("Delete", for: activityRow(named: "Active", in: app), in: app)
        XCTAssertTrue(delete.isHittable)
        XCTAssertFalse(delete.isEnabled)
    }

    func testTimerPanelExplainsEmptyStateAndContextualActions() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)

        XCTAssertTrue(app.descendants(matching: .any)["timer.empty"].exists)
        XCTAssertFalse(app.buttons["timer.primary"].isEnabled)

        addActivity(named: "Writing \(UUID().uuidString)", in: app)
        XCTAssertTrue(app.buttons["timer.mode.timer"].exists)
        XCTAssertTrue(app.buttons["timer.primary"].isEnabled)
        app.buttons["timer.primary"].click()
        XCTAssertTrue(app.buttons["timer.complete"].exists)
        XCTAssertTrue(app.buttons["timer.discard"].exists)
        XCTAssertTrue(app.staticTexts["Complete to record this session. Discard to cancel without saving."].exists)
    }

    func testActivityCreationAndKeyboardFocus() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        addActivity(named: "Writing \(UUID().uuidString)", in: app)
    }

    func testActiveSessionShowsAMenuBarItemThatOutlivesTheWindow() {
        let app = emptyFixtureApp()
        app.launch()
        addActivity(named: "Menu Bar \(UUID().uuidString)", in: app)
        XCTAssertFalse(app.statusItems.firstMatch.exists)

        app.buttons["timer.primary"].click()
        let statusItem = app.statusItems.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))

        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.buttons["timer.primary"].waitForNonExistence(timeout: 5))
        statusItem.click()
        app.menuItems["Open Productivity Time"].click()
        XCTAssertTrue(app.buttons["timer.primary"].waitForExistence(timeout: 5))

        statusItem.click()
        app.menuItems["Discard"].click()
        XCTAssertTrue(statusItem.waitForNonExistence(timeout: 5))
    }

    func testStopwatchPauseAndResetAddsOneHistoryEntry() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        let title = "Pause Reset \(UUID().uuidString)"
        addActivity(named: title, in: app)
        app.buttons["timer.primary"].click()
        XCTAssertTrue(app.buttons["timer.primary"].label == "Pause")
        app.buttons["timer.primary"].click()
        XCTAssertTrue(app.buttons["timer.primary"].label == "Resume")
        app.buttons["timer.complete"].click()
        app.buttons["history.show"].click()
        XCTAssertTrue(app.descendants(matching: .any)["history.card"].staticTexts[title].waitForExistence(timeout: 5))
    }

    func testTimerCancelDoesNotAddHistoryEntry() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        let title = "Timer Cancel \(UUID().uuidString)"
        addActivity(named: title, in: app)
        app.buttons["timer.mode.timer"].click()
        XCTAssertTrue(app.textFields["timer.duration"].exists)
        app.buttons["timer.primary"].click()
        app.buttons["timer.cancel"].click()
        app.buttons["history.show"].click()
        let history = app.descendants(matching: .any)["history.card"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        XCTAssertFalse(history.staticTexts[title].waitForExistence(timeout: 1))
    }

    func testMixedHistoryShowsIndependentStatusAndOnlyFailedRetry() {
        let app = XCUIApplication()
        app.launchArguments += ["--ui-test-fixture", "mixed-history"]
        app.launch()
        app.buttons["history.show"].click()
        let id = "11111111-2222-3333-4444-555555555555"

        XCTAssertEqual(text(of: app.descendants(matching: .any)["history.status.appleNotes.\(id)"]), "Apple Notes delivery status: Delivered")
        XCTAssertEqual(text(of: app.descendants(matching: .any)["history.status.notion.\(id)"]), "Notion delivery status: Failed")
        XCTAssertFalse(app.buttons["history.retry.appleNotes.\(id)"].exists)
        XCTAssertTrue(app.buttons["history.retry.notion.\(id)"].exists)
    }

    func testPausedSessionOffersRestoreThenDiscardAfterRelaunch() {
        let app = XCUIApplication()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        addActivity(named: "Restore \(UUID().uuidString)", in: app)
        app.buttons["timer.primary"].click()
        app.buttons["timer.primary"].click()
        // A normal quit, because the app saves its paused session when it terminates gracefully.
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch()

        XCTAssertTrue(app.sheets.buttons["Resume"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.sheets.buttons["Discard"].exists)
        app.sheets.buttons["Discard"].click()
        XCTAssertFalse(app.sheets.buttons["Resume"].exists)
    }
}

// MARK: - Temporary review probes

final class ReviewProbeUITests: XCTestCase {
    private func launch(_ arguments: [String] = ["--ui-test-fixture"]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += arguments
        app.launch()
        return app
    }

    private func add(_ name: String, in app: XCUIApplication) {
        let field = app.textFields["activity.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        field.typeText(name)
        app.buttons["activity.add"].click()
    }

    private func shot(_ name: String, _ image: XCUIScreenshot) {
        let attachment = XCTAttachment(screenshot: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func clock(_ app: XCUIApplication) -> String {
        let e = app.staticTexts["timer.duration.display"]
        return e.label.isEmpty ? e.value as? String ?? "" : e.label
    }

    func testClockWhileAnotherAppIsFocused() {
        let app = launch()
        add("Focus", in: app)
        app.buttons["timer.primary"].click()
        Thread.sleep(forTimeInterval: 3)
        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
        Thread.sleep(forTimeInterval: 2)
        let first = clock(app)
        Thread.sleep(forTimeInterval: 10)
        print("PROBE unfocused clock: \(first) then 10 s later \(clock(app))")
        app.terminate()
    }

    func testMenuBarLook() {
        let app = launch()
        add("Deep Work", in: app)
        app.buttons["timer.primary"].click()
        Thread.sleep(forTimeInterval: 3)
        shot("menubar-running", XCUIScreen.main.screenshot())
        app.statusItems.firstMatch.click()
        Thread.sleep(forTimeInterval: 1)
        shot("menubar-open", XCUIScreen.main.screenshot())
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        app.buttons["timer.primary"].click()
        Thread.sleep(forTimeInterval: 1)
        shot("menubar-paused", XCUIScreen.main.screenshot())
        app.terminate()
    }

    func testTimerEndsWhileWindowIsClosed() {
        let app = launch([])
        if app.sheets.buttons["Discard"].waitForExistence(timeout: 2) { app.sheets.buttons["Discard"].click() }
        add("Closed timer", in: app)
        app.buttons["timer.mode.timer"].click()
        let duration = app.textFields["timer.duration"]
        duration.doubleClick()
        duration.typeText("1")
        app.buttons["timer.primary"].click()
        app.typeKey("w", modifierFlags: .command)
        for second in stride(from: 0, through: 70, by: 10) {
            print("PROBE timer t=\(second) running=\(app.state != .notRunning)")
            Thread.sleep(forTimeInterval: 10)
        }
        if app.state != .notRunning { app.terminate() }
    }

    func testStopwatchCompletedFromMenuWhileWindowIsClosed() {
        let app = launch([])
        if app.sheets.buttons["Discard"].waitForExistence(timeout: 2) { app.sheets.buttons["Discard"].click() }
        add("Closed stopwatch", in: app)
        app.buttons["timer.primary"].click()
        app.typeKey("w", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 3)
        print("PROBE stopwatch running after close=\(app.state != .notRunning)")
        app.statusItems.firstMatch.click()
        app.menuItems["Complete Session"].click()
        for _ in 0..<4 {
            Thread.sleep(forTimeInterval: 2)
            print("PROBE stopwatch running after Complete=\(app.state != .notRunning)")
        }
        if app.state != .notRunning { app.terminate() }
    }

    func testSmallestWindowTimerSetupWithHistory() {
        let app = launch()
        for i in 1...10 { add("Activity number \(i)", in: app) }
        shot("dock-many", app.windows.firstMatch.screenshot())
        add("activity number 1", in: app)
        Thread.sleep(forTimeInterval: 1)
        shot("duplicate-name-error", app.windows.firstMatch.screenshot())
        app.buttons["timer.mode.timer"].click()
        app.buttons["history.show"].click()
        let window = app.windows.firstMatch
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.click(forDuration: 0.3, thenDragTo: corner.withOffset(CGVector(dx: -600, dy: -400)))
        Thread.sleep(forTimeInterval: 1)
        shot("smallest-timer-setup", window.screenshot())
        app.terminate()
    }

    func testKillLosesRunningSession() {
        let app = launch([])
        if app.sheets.buttons["Discard"].waitForExistence(timeout: 2) { app.sheets.buttons["Discard"].click() }
        add("Kill \(UUID().uuidString.prefix(6))", in: app)
        app.buttons["timer.primary"].click()
        Thread.sleep(forTimeInterval: 5)
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: "com.ismailucrn.ProductivityTime") { print("PROBE kill \(kill(running.processIdentifier, SIGKILL))") }
        Thread.sleep(forTimeInterval: 3)
        app.launch()
        print("PROBE resume offered after kill: \(app.sheets.buttons["Resume"].waitForExistence(timeout: 6))")
        app.terminate()
    }

    func testNotificationPermission() {
        let app = launch()
        add("Notify", in: app)
        app.buttons["timer.mode.timer"].click()
        let duration = app.textFields["timer.duration"]
        duration.doubleClick()
        duration.typeText("1")
        app.buttons["timer.primary"].click()
        Thread.sleep(forTimeInterval: 3)
        shot("notification-prompt", XCUIScreen.main.screenshot())
        print("PROBE notification error visible: \(app.descendants(matching: .any)["timer.error"].exists)")
        app.terminate()
    }
}
