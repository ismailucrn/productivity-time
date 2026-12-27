"""Temporary: lets a measured build start in a given state. Never merged."""
import pathlib, re, sys
root = pathlib.Path(sys.argv[1]) / "ProductivityTime"

def edit(path, pairs):
    file = root / path
    text = file.read_text()
    for old, new, needed in pairs:
        if needed and old not in text: sys.exit(f"{path}: not found: {old}")
        text = text.replace(old, new)
    file.write_text(text)

edit("App/ContentView.swift", [("@State private var openPanel: SidePanelKind?\n", "@State private var openPanel: SidePanelKind? = PerfScenario.panel\n", True)])
for file in root.rglob("*.swift"):
    text = file.read_text()
    changed = text.replace(r"@Environment(\.accessibilityReduceMotion) private var reduceMotion", "private let reduceMotion = false").replace(r"@Environment(\.displayScale) private var displayScale", "private let displayScale = 2.0")
    if changed != text: print("motion on in", file.name); file.write_text(changed)
edit("Debug/UITestAppModelFactory.swift", [
    ("SwiftDataStore(container: SwiftDataStore.makeInMemoryContainer())", "SwiftDataStore(container: SwiftDataStore.makeApplicationContainer())", True),
    ("let model = AppModel(\n", "try PerfScenario.seed(store)\n        let model = AppModel(\n", True),
    ("deliveryCoordinator: UITestNoopDeliveryCoordinator(),\n", "deliveryCoordinator: UITestNoopDeliveryCoordinator(),\n            notificationScheduler: PerfNoNotifications(),\n", True),
    ("        try model.loadPersistedState()\n", "", True),
])
edit("App/AppLifecycleController.swift", [("try model.loadPersistedState()\n", "try model.loadPersistedState()\n        try PerfScenario.begin(model)\n", True)])
with (root / "Debug/UITestAppModelFactory.swift").open("a") as f: f.write('''
import AppKit
import SwiftUI

@MainActor enum PerfScenario {
    static let arguments = ProcessInfo.processInfo.arguments
    static func number(_ name: String) -> Int? {
        arguments.first { $0.hasPrefix(name + "=") }.flatMap { Int($0.dropFirst(name.count + 1)) }
    }
    static var panel: SidePanelKind? {
        arguments.contains("perf-summary") ? .summary : arguments.contains("perf-history") ? .history : nil
    }
    static func seed(_ store: SwiftDataStore) throws {
        guard let count = number("perf-sessions") else { return }
        let activity = try store.activities().first ?? store.createActivity(named: ActivityName("Writing"), createdAt: .now)
        for index in 0..<count {
            try store.saveCompleted(CompletedSession(id: UUID(), activityID: activity.id, titleSnapshot: "Writing", mode: .stopwatch,
                duration: .seconds(1_800), completedAt: Date.now.addingTimeInterval(Double(-index) * 7_200), deliveryState: .pending))
        }
    }
    static func begin(_ model: AppModel) throws {
        if model.restorableSession != nil { try model.resumeRestoredSession() }
        if let seconds = number("perf-timer") {
            let activity = try model.activities.first ?? model.createActivity(named: "Writing")
            try model.startTimer(for: activity.id, duration: .seconds(seconds))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { MainActor.assumeIsolated { arrange() } }
    }
    static var cover: NSWindow?
    static func arrange() {
        NSApp.activate(ignoringOtherApps: true)
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) else { return print("no window") }
        window.setFrame(NSRect(x: 40, y: 160, width: 1080, height: 700), display: true)
        window.makeKeyAndOrderFront(nil)
        if arguments.contains("perf-closed") { window.close() }
        // Back again after 4 seconds: does the movement go on? The jump back shows the catching up.
        if arguments.contains("perf-reopened") {
            window.close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { MainActor.assumeIsolated { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil) } }
        }
        if arguments.contains("perf-uncovered") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { MainActor.assumeIsolated { cover?.orderOut(nil) } }
        }
        if arguments.contains("perf-covered") || arguments.contains("perf-uncovered") {
            let cover = NSWindow(contentRect: window.frame.insetBy(dx: -30, dy: -30), styleMask: [.borderless], backing: .buffered, defer: false)
            cover.isOpaque = true
            cover.backgroundColor = .gray
            cover.level = .floating
            cover.orderFront(nil)
            Self.cover = cover
        }
    }
}

private struct PerfNoNotifications: NotificationScheduling {
    func authorizationState() async -> NotificationAuthorizationState { .authorized }
    func requestAuthorization() async throws -> Bool { true }
    func schedule(identifier: String, at deadline: Date, title: String) async throws {}
    func remove(identifier: String) async {}
}
''')
# imports must not be in the middle only for style; Swift accepts them at file scope.
