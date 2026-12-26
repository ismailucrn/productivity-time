import AppKit
import SwiftUI

@main
struct ProductivityTimeApp: App {
    @StateObject private var model = AppModel.applicationModel()
    @NSApplicationDelegateAdaptor(AppLifecycleController.self) private var lifecycle
    @Environment(\.openWindow) private var openWindow

    private static let mainWindowID = "main"

    var body: some Scene {
        Window("Productivity Time", id: Self.mainWindowID) {
            ContentView()
                .environmentObject(model)
                .task { startLifecycleIfNeeded() }
        }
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
        openWindow(id: Self.mainWindowID)
        NSApp.windows
            .filter { $0.isMiniaturized && $0.identifier?.rawValue.hasPrefix(Self.mainWindowID) == true }
            .forEach { $0.deminiaturize(nil) }
    }
}
