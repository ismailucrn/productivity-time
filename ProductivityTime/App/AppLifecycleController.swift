import AppKit
import UserNotifications

@MainActor
final class AppLifecycleController: NSObject, NSApplicationDelegate {
    static let mainWindowID = "main"

    private weak var model: AppModel?
    private let notificationPresenter = ForegroundNotificationPresenter()
    /// Whether the main window was closed while no session was active.
    private var quitsWithoutWindows = false
    private var didStart = false
    private var menuBarTimer: MenuBarTimerController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = notificationPresenter
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(windowWillClose(_:)), name: NSWindow.willCloseNotification, object: nil)
        center.addObserver(self, selector: #selector(windowDidBecomeKey(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(self, selector: #selector(macWillSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspaceCenter.addObserver(self, selector: #selector(macDidWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func macWillSleep(_ notification: Notification) { model?.macWillSleep() }
    @objc private func macDidWake(_ notification: Notification) { model?.macDidWake() }

    @objc private func windowWillClose(_ notification: Notification) {
        if isMainWindow(notification.object) { mainWindowWillClose() }
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
        if isMainWindow(notification.object) { mainWindowDidOpen() }
    }

    private func isMainWindow(_ object: Any?) -> Bool {
        (object as? NSWindow)?.identifier?.rawValue.hasPrefix(Self.mainWindowID) == true
    }

    func mainWindowWillClose() { quitsWithoutWindows = model?.activeSession == nil }
    func mainWindowDidOpen() { quitsWithoutWindows = false }

    func start(model: AppModel, openMainWindow: @escaping () -> Void = {}) throws {
        self.model = model
        if menuBarTimer == nil {
            menuBarTimer = MenuBarTimerController(model: model, openMainWindow: openMainWindow)
        }
        guard !didStart else { return }
        // Recovery is lifecycle-owned so ordinary model construction never begins delivery recovery.
        try model.recoverInterruptedDeliveriesOnce()
        try model.loadPersistedState()
        didStart = true
        model.deliverAllPendingInBackground()
    }

    func snapshotForTermination(model: AppModel) throws {
        try model.snapshotForGracefulQuit()
    }

    /// Closing the main window quits the app only when no session is active. AppKit also asks when
    /// the menu bar item of an ended session goes away. The app stays open then, because it still
    /// has to deliver the session.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        quitsWithoutWindows
    }

    /// Quitting pauses a running timer, so its notification has to be cancelled before the app is gone.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        do {
            try snapshotForTermination(model: model)
        } catch {
            model.record(error)
        }
        guard model.hasNotificationChangesInProgress else { return .terminateNow }
        Task {
            await model.finishNotificationChanges()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard let model else { return }
        do {
            try snapshotForTermination(model: model)
        } catch {
            model.record(error)
        }
    }
}
