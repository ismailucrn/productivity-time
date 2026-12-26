import AppKit
import SwiftUI

@main
struct ProductivityTimeApp: App {
    @StateObject private var model = AppModel.applicationModel()
    @NSApplicationDelegateAdaptor(AppLifecycleController.self) private var lifecycle
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Productivity Time", id: AppLifecycleController.mainWindowID) {
            ContentView()
                .environmentObject(model)
                .task { startLifecycleIfNeeded() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }

        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }

    private func startLifecycleIfNeeded() {
        do {
            try lifecycle.start(model: model, openMainWindow: showMainWindow)
        } catch {
            model.record(error)
        }
    }

    private func showMainWindow() {
        NSApp.activate()
        openWindow(id: AppLifecycleController.mainWindowID)
        NSApp.windows
            .filter { $0.isMiniaturized && $0.identifier?.rawValue.hasPrefix(AppLifecycleController.mainWindowID) == true }
            .forEach { $0.deminiaturize(nil) }
    }
}
