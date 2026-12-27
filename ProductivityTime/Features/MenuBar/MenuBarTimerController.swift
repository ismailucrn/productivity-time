import AppKit
import Combine

/// Shows the active session in the macOS menu bar.
///
/// This uses `NSStatusItem` rather than `MenuBarExtra` so that the title keeps fixed-width digits
/// and an open menu is not rebuilt each time the counter changes.
@MainActor
final class MenuBarTimerController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let openMainWindow: () -> Void
    private let menu = NSMenu()
    private var statusItem: NSStatusItem?
    private var presentation: MenuBarPresentation?
    private var subscription: AnyCancellable?
    private var backgroundActivity: (any NSObjectProtocol)?

    var isShowingItem: Bool { statusItem != nil }
    var itemTitle: String? { statusItem?.button?.title }

    init(model: AppModel, openMainWindow: @escaping () -> Void) {
        self.model = model
        self.openMainWindow = openMainWindow
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        model.setMenuBarCounterEnabled(true)
        subscription = model.$activeSession
            .combineLatest(model.$displayedDuration)
            .sink { [weak self] session, duration in
                self?.update(session: session, duration: duration)
            }
    }

    isolated deinit {
        endBackgroundActivity()
        removeStatusItem()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let presentation else { return }

        let header = NSMenuItem(title: presentation.header, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        for action in presentation.actions {
            let item = NSMenuItem(title: action.title, action: #selector(performMenuAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = MenuBarCommand(sessionID: presentation.sessionID, action: action)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let open = NSMenuItem(title: "Open Productivity Time", action: #selector(openApp(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
    }

    private func update(session: ActiveSessionPresentation?, duration: Duration) {
        updateBackgroundActivity(isRunning: session?.state == .running)
        let updated = MenuBarPresentation.make(session: session, duration: duration)
        guard updated != presentation else { return }
        let previousImage = presentation?.systemImage
        presentation = updated

        guard let updated else {
            removeStatusItem()
            return
        }
        let isNewItem = statusItem == nil
        let item = statusItem ?? makeStatusItem()
        guard let button = item.button else { return }
        if isNewItem || previousImage != updated.systemImage {
            let image = NSImage(systemSymbolName: updated.systemImage, accessibilityDescription: nil)
            image?.isTemplate = true
            button.image = image
        }
        button.title = updated.clockText
        button.setAccessibilityLabel(updated.accessibilityLabel)
    }

    private func makeStatusItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "ActiveSession"
        item.menu = menu
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        statusItem = item
        return item
    }

    private func removeStatusItem() {
        guard let statusItem else { return }
        menu.cancelTracking()
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
    }

    /// App Nap would otherwise delay the counter while the app has no visible window.
    private func updateBackgroundActivity(isRunning: Bool) {
        if isRunning, backgroundActivity == nil {
            backgroundActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Showing the running session in the menu bar"
            )
        } else if !isRunning {
            endBackgroundActivity()
        }
    }

    private func endBackgroundActivity() {
        guard let backgroundActivity else { return }
        ProcessInfo.processInfo.endActivity(backgroundActivity)
        self.backgroundActivity = nil
    }

    @objc private func performMenuAction(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? MenuBarCommand else { return }
        // The session can end while its menu is open.
        guard model.activeSession?.id == command.sessionID else { return }
        do {
            switch command.action {
            case .pause: try model.pause()
            case .resume: try model.resume()
            case .completeSession: try model.reset()
            case .completeWithoutSleep:
                try model.decideSleep(takeOut: true)
                try model.reset()
            case .completeWithSleep:
                try model.decideSleep(takeOut: false)
                try model.reset()
            case .discard, .cancelTimer: try model.cancel()
            }
        } catch {
            model.record(error)
        }
    }

    @objc private func openApp(_ sender: NSMenuItem) {
        openMainWindow()
    }
}

private final class MenuBarCommand: NSObject {
    let sessionID: UUID
    let action: MenuBarAction

    init(sessionID: UUID, action: MenuBarAction) {
        self.sessionID = sessionID
        self.action = action
    }
}
