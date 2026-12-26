import AppKit

@MainActor
final class AppLifecycleController: NSObject, NSApplicationDelegate {
    private weak var model: AppModel?
    private var didStart = false
    private var menuBarTimer: MenuBarTimerController?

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

    /// A session in progress keeps the app, and so its menu bar item, alive without a window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        probeLog("shouldTerminateAfterLastWindowClosed session=\(model?.activeSession != nil)\n" + Thread.callStackSymbols.prefix(14).joined(separator: "\n"))
        return model?.activeSession == nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        probeLog("willTerminate")
        guard let model else { return }
        do {
            try snapshotForTermination(model: model)
        } catch {
            model.record(error)
        }
    }
}

private func probeLog(_ text: String) {
    let url = URL(fileURLWithPath: "/tmp/probe.txt")
    let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    try? (old + "\(Date()) \(text)\n").write(to: url, atomically: true, encoding: .utf8)
}
