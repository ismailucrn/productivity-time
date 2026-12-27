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
        let add = app.buttons["activity.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        let field = app.textFields["activity.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(name)
        add.click()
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

    func testActivitiesAreRearrangedByDragging() {
        let app = emptyFixtureApp()
        app.launch()
        let names = ["Master", "Study", "Research", "Book"]
        for name in names { addActivity(named: name, in: app) }
        let window = app.windows.firstMatch
        func order() -> [String] {
            names.sorted { activityRow(named: $0, in: app).frame.minX < activityRow(named: $1, in: app).frame.minX }
        }
        func drag(_ name: String, onto other: String, at place: CGFloat) {
            let start = activityRow(named: name, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = activityRow(named: other, in: app).coordinate(withNormalizedOffset: CGVector(dx: place, dy: 0.5))
            start.click(forDuration: 0.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 0.6)
        }
        XCTAssertEqual(order(), names)

        // Book is selected, because it was added last.
        drag("Book", onto: "Master", at: 0.2)
        XCTAssertEqual(order(), ["Book", "Master", "Study", "Research"])
        keepScreenshot(of: window, named: "25-activities-rearranged")

        // Also during a session, and without selecting the dragged activity.
        app.buttons["timer.primary"].click()
        XCTAssertTrue(app.buttons["timer.complete"].waitForExistence(timeout: 5))
        drag("Master", onto: "Research", at: 0.8)
        XCTAssertEqual(order(), ["Book", "Study", "Research", "Master"])
        XCTAssertTrue(activityRow(named: "Book", in: app).isSelected)
        app.buttons["timer.discard"].click()

        // A click still selects.
        activityRow(named: "Study", in: app).click()
        XCTAssertTrue(activityRow(named: "Study", in: app).isSelected)
    }

    func testNewActivityFieldOpensOnlyFromTheAddButton() {
        let app = emptyFixtureApp()
        app.launch()
        let window = app.windows.firstMatch
        let add = app.buttons["activity.add"]
        let field = app.textFields["activity.name"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertFalse(field.exists)
        keepScreenshot(of: window, named: "26-no-activities")

        // The field is ready to type in, and Return adds the activity.
        add.click()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.5)
        keepScreenshot(of: window, named: "27-field-open")
        app.typeText("Reading\r")
        XCTAssertTrue(activityRow(named: "Reading", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        keepScreenshot(of: window, named: "28-field-closed")

        // A click elsewhere, the button and Escape close it without adding anything.
        add.click()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeText("Wri")
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))

        add.click()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        add.click()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))

        app.buttons["history.show"].click()
        let history = app.descendants(matching: .any)["history.card"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        add.click()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(history.exists)
        XCTAssertFalse(activityRow(named: "Wri", in: app).exists)

        // A name that is taken keeps the field open, so that it can be changed.
        add.click()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeText("Reading\r")
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(field.exists)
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

    func testSummaryShowsDaysWeeksAndMonths() {
        let app = emptyFixtureApp()
        app.launchArguments.append("summary-sessions")
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        activityRow(named: "Reading", in: app).click()
        app.buttons["timer.primary"].click()

        app.buttons["summary.show"].click()
        let total = app.descendants(matching: .any)["summary.total"]
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(text(of: total), "2 hr 50 min")
        XCTAssertEqual(text(of: app.descendants(matching: .any)["summary.caption"]), "3 sessions")
        let rows = app.descendants(matching: .any).matching(identifier: "summary.activity")
        XCTAssertEqual(rows.allElementsBoundByIndex.map { text(of: $0) }, ["Deep Work, 1 hr 35 min", "Writing, 50 min", "Reading, 25 min"])
        XCTAssertTrue(app.descendants(matching: .any)["summary.timeline"].exists)
        keepScreenshot(of: window, named: "7-summary-today")

        app.buttons["summary.period.week"].click()
        let today = app.buttons["summary.day.today"]
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        keepScreenshot(of: window, named: "8-summary-week")

        today.click()
        XCTAssertEqual(text(of: total), "2 hr 50 min")
        keepScreenshot(of: window, named: "9-summary-day")
        today.click()
        app.buttons["summary.previous"].click()
        XCTAssertTrue(app.buttons["summary.current"].waitForExistence(timeout: 5))
        keepScreenshot(of: window, named: "23-summary-past-week")

        app.buttons["summary.period.month"].click()
        let period = app.descendants(matching: .any)["summary.period"]
        let currentMonth = text(of: period)
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["summary.next"].isEnabled)
        XCTAssertFalse(app.buttons["summary.current"].exists)
        keepScreenshot(of: window, named: "20-summary-month")

        app.buttons["summary.previous"].click()
        XCTAssertTrue(app.buttons["summary.current"].waitForExistence(timeout: 5))
        XCTAssertTrue(today.waitForNonExistence(timeout: 5))
        XCTAssertNotEqual(text(of: period), currentMonth)
        XCTAssertTrue(app.descendants(matching: .any)["summary.comparison"].exists)
        XCTAssertTrue(text(of: app.descendants(matching: .any)["summary.chart.title"]).hasPrefix("Mostly "))
        keepScreenshot(of: window, named: "21-summary-past-month")
        app.buttons.matching(identifier: "summary.day").element(boundBy: 9).click()
        keepScreenshot(of: window, named: "22-summary-past-month-day")

        // Only the wide panel has room for the trend, one click away.
        if app.buttons["summary.trend.show"].exists {
            app.buttons["summary.trend.show"].click()
            XCTAssertTrue(app.buttons["summary.hours.show"].waitForExistence(timeout: 5))
            keepScreenshot(of: window, named: "24-summary-trend")
            app.buttons["summary.hours.show"].click()
        }

        // The history starts two months ago.
        app.buttons["summary.previous"].click()
        XCTAssertFalse(app.buttons["summary.previous"].isEnabled)
        app.buttons["summary.current"].click()
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        XCTAssertEqual(text(of: period), currentMonth)

        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.click(forDuration: 0.3, thenDragTo: corner.withOffset(CGVector(dx: -600, dy: -400)))
        keepScreenshot(of: window, named: "10-summary-smallest-window")
    }

    func testSummaryAndHistoryReplaceEachOtherAndEscapeCloses() {
        let app = emptyFixtureApp()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        let summary = app.descendants(matching: .any)["summary.card"]
        let history = app.descendants(matching: .any)["history.card"]

        app.buttons["summary.show"].click()
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertEqual(text(of: app.descendants(matching: .any)["summary.total"]), "0 min")
        keepScreenshot(of: app.windows.firstMatch, named: "11-summary-empty")

        app.buttons["history.show"].click()
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.waitForNonExistence(timeout: 5))

        app.buttons["summary.show"].click()
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(history.waitForNonExistence(timeout: 5))

        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        XCTAssertTrue(summary.waitForNonExistence(timeout: 5))
    }

    func testStopwatchRingsForDesignReview() {
        for (seconds, waitFor, name) in [(2_000, "33:22", "rings-first-hour"), (3_592, "1:00:03", "rings-full-hour"), (5_300, "1:28:22", "rings-second-hour")] {
            let app = emptyFixtureApp()
            app.launchArguments.append("paused-stopwatch=\(seconds)")
            app.launch()
            let resume = app.sheets.buttons["Resume"]
            XCTAssertTrue(resume.waitForExistence(timeout: 5))
            resume.click()
            let clock = app.staticTexts["timer.duration.display"]
            XCTAssertTrue(clock.waitForExistence(timeout: 5))
            let deadline = Date.now.addingTimeInterval(30)
            while text(of: clock) != waitFor, Date.now < deadline { Thread.sleep(forTimeInterval: 0.2) }
            XCTAssertEqual(text(of: clock), waitFor)
            keepScreenshot(of: app.windows.firstMatch, named: name)
            app.buttons["timer.discard"].click()
            app.terminate()
        }
    }

    func testSleepOfferTakesTheTimeOutOrAsksOnCompletion() {
        let app = emptyFixtureApp()
        app.launchArguments += ["paused-stopwatch=5300", "slept=2820"]
        app.launch()
        let window = app.windows.firstMatch
        let resume = app.sheets.buttons["Resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        resume.click()
        let takeOut = app.buttons["sleep.takeOut"]
        XCTAssertTrue(takeOut.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["sleep.keep"].exists)
        keepScreenshot(of: window, named: "sleep-1-offer")

        app.buttons["timer.complete"].click()
        let question = app.sheets.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        XCTAssertTrue(question.buttons["Keep"].exists)
        keepScreenshot(of: window, named: "sleep-2-question")
        question.buttons["Cancel"].click()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))

        app.buttons["history.show"].click()
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.click(forDuration: 0.3, thenDragTo: corner.withOffset(CGVector(dx: -600, dy: -400)))
        keepScreenshot(of: window, named: "sleep-3-smallest-window")
        app.buttons["history.close"].click()

        takeOut.click()
        XCTAssertTrue(takeOut.waitForNonExistence(timeout: 5))
        // Under an hour is left, so the clock no longer shows hours.
        XCTAssertEqual(text(of: app.staticTexts["timer.duration.display"]).count, 5)
        Thread.sleep(forTimeInterval: 2)
        keepScreenshot(of: window, named: "sleep-4-taken-out")
        app.buttons["timer.discard"].click()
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

    private var runningApps: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.ismailucrn.ProductivityTime").filter { !$0.isTerminated }
    }

    func testAppStaysOpenWhenASessionEndsWithoutTheWindow() throws {
        let app = emptyFixtureApp()
        app.launch()
        addActivity(named: "Closed Window", in: app)
        app.buttons["timer.primary"].click()
        let statusItem = app.statusItems.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))
        let bundleURL = try XCTUnwrap(runningApps.first?.bundleURL)

        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.buttons["timer.primary"].waitForNonExistence(timeout: 5))
        statusItem.click()
        app.menuItems["Complete Session"].click()
        Thread.sleep(forTimeInterval: 3)
        XCTAssertEqual(runningApps.count, 1)

        // Like a click on the Dock icon.
        NSWorkspace.shared.open(bundleURL)
        XCTAssertTrue(app.buttons["timer.primary"].waitForExistence(timeout: 10))

        app.typeKey("w", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(runningApps.isEmpty)
    }

    func testQuittingDuringATimerClosesTheAppAndKeepsTheSession() {
        let app = XCUIApplication()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        addActivity(named: "Quit \(UUID().uuidString)", in: app)
        app.buttons["timer.mode.timer"].click()
        app.buttons["timer.primary"].click()
        XCTAssertTrue(app.buttons["timer.cancel"].waitForExistence(timeout: 5))

        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch()

        XCTAssertTrue(app.sheets.buttons["Resume"].waitForExistence(timeout: 5))
        app.sheets.buttons["Discard"].click()
    }

    func testRunningSessionIsOfferedAfterACrash() {
        let app = XCUIApplication()
        app.launch()
        discardRestorableSessionIfNeeded(in: app)
        addActivity(named: "Crash \(UUID().uuidString)", in: app)
        app.buttons["timer.primary"].click()
        XCTAssertTrue(app.buttons["timer.complete"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)

        runningApps.forEach { kill($0.processIdentifier, SIGKILL) }
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch()

        XCTAssertTrue(app.sheets.buttons["Resume"].waitForExistence(timeout: 5))
        app.sheets.buttons["Discard"].click()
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

    func testHistoryContextMenuDeletesASessionAfterConfirmation() {
        let app = emptyFixtureApp()
        app.launchArguments.append("mixed-history")
        app.launch()
        app.buttons["history.show"].click()
        let session = app.descendants(matching: .any)["history.card"].staticTexts["Writing"]
        XCTAssertTrue(session.waitForExistence(timeout: 5))
        keepScreenshot(of: app.windows.firstMatch, named: "12-history")

        chooseMenuItem("Delete", for: session, in: app)
        let confirmation = app.sheets.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        keepScreenshot(of: app.windows.firstMatch, named: "13-history-delete-question")
        confirmation.buttons["Cancel"].click()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        XCTAssertTrue(session.exists)

        chooseMenuItem("Delete", for: session, in: app)
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Delete"].click()
        XCTAssertTrue(session.waitForNonExistence(timeout: 5))
        // The activity itself stays.
        XCTAssertTrue(activityRow(named: "Writing", in: app).exists)
    }

    func testHistorySessionCanBeSwipedToDelete() {
        let app = emptyFixtureApp()
        app.launchArguments.append("mixed-history")
        app.launch()
        app.buttons["history.show"].click()
        let session = app.descendants(matching: .any)["history.card"].staticTexts["Writing"]
        XCTAssertTrue(session.waitForExistence(timeout: 5))

        session.swipeLeft()
        keepScreenshot(of: app.windows.firstMatch, named: "14-history-swipe")
        app.descendants(matching: .any)["history.card"].buttons["Delete"].click()
        let confirmation = app.sheets.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Delete"].click()
        XCTAssertTrue(session.waitForNonExistence(timeout: 5))
    }

    func testForgottenSessionCanBeAddedFromHistory() {
        let app = emptyFixtureApp()
        app.launch()
        app.buttons["history.show"].click()
        XCTAssertTrue(app.buttons["history.add"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["history.add"].isEnabled)
        addActivity(named: "Reading", in: app)
        addActivity(named: "Writing", in: app)

        app.buttons["history.add"].click()
        let hours = app.textFields["session-editor.hours"]
        XCTAssertTrue(hours.waitForExistence(timeout: 5))
        replaceText(of: hours, with: "1")
        replaceText(of: app.textFields["session-editor.minutes"], with: "20")
        keepScreenshot(of: app.windows.firstMatch, named: "16-session-add")
        let activityMenus = app.descendants(matching: .any).matching(identifier: "session-editor.activity")
        XCTAssertEqual(activityMenus.count, 1)
        activityMenus.firstMatch.click()
        app.menuItems["Reading"].click()
        app.buttons["session-editor.save"].click()

        let history = app.descendants(matching: .any)["history.card"]
        XCTAssertTrue(history.staticTexts["1 hr 20 min"].waitForExistence(timeout: 5))
        XCTAssertTrue(history.staticTexts["Reading"].exists)
        keepScreenshot(of: app.windows.firstMatch, named: "17-session-added")
    }

    func testRecordedSessionTimeCanBeCorrected() {
        let app = emptyFixtureApp()
        app.launchArguments.append("mixed-history")
        app.launch()
        app.buttons["history.show"].click()
        let history = app.descendants(matching: .any)["history.card"]
        let session = history.staticTexts["Writing"]
        XCTAssertTrue(session.waitForExistence(timeout: 5))

        chooseMenuItem("Edit", for: session, in: app)
        let minutes = app.textFields["session-editor.minutes"]
        XCTAssertTrue(minutes.waitForExistence(timeout: 5))
        XCTAssertEqual(minutes.value as? String, "25")
        replaceText(of: minutes, with: "10")
        XCTAssertEqual(text(of: app.staticTexts["session-editor.note"]), "The copy in Apple Notes keeps the old time.")
        keepScreenshot(of: app.windows.firstMatch, named: "18-session-edit")

        // Escape goes back to the history without saving.
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        XCTAssertTrue(history.staticTexts["25 min"].waitForExistence(timeout: 5))

        session.swipeLeft()
        keepScreenshot(of: app.windows.firstMatch, named: "19-session-swipe")
        history.buttons["Edit"].click()
        XCTAssertTrue(minutes.waitForExistence(timeout: 5))
        replaceText(of: minutes, with: "10")
        app.buttons["session-editor.save"].click()
        XCTAssertTrue(history.staticTexts["10 min"].waitForExistence(timeout: 5))
    }

    private func replaceText(of field: XCUIElement, with text: String) {
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
    }

    func testVisibleActionsMenuDeletesTheSelectedActivity() {
        let app = emptyFixtureApp()
        app.launch()
        addActivity(named: "Opened by mistake", in: app)
        let actions = app.descendants(matching: .any)["activity.actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        keepScreenshot(of: app.windows.firstMatch, named: "15-activity-actions")

        actions.click()
        let items = app.menuItems.matching(NSPredicate(format: "title == %@", "Delete"))
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 5))
        (items.allElementsBoundByIndex.first { $0.isHittable } ?? items.firstMatch).click()
        let confirmation = app.sheets.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Delete"].click()
        XCTAssertTrue(activityRow(named: "Opened by mistake", in: app).waitForNonExistence(timeout: 5))
    }

    /// The window redraws every second during a session, which must not break an open menu.
    func testContextMenuDeletesAnotherActivityWhileASessionRuns() {
        let app = emptyFixtureApp()
        app.launch()
        addActivity(named: "Other", in: app)
        addActivity(named: "Running", in: app)
        app.buttons["timer.primary"].click()
        XCTAssertTrue(app.buttons["timer.complete"].waitForExistence(timeout: 5))

        let other = activityRow(named: "Other", in: app)
        let delete = openContextMenuItem("Delete", for: other, in: app)
        Thread.sleep(forTimeInterval: 3)
        delete.click()
        let confirmation = app.sheets.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Delete"].click()
        XCTAssertTrue(other.waitForNonExistence(timeout: 5))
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
