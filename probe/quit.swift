import AppKit
let out = CommandLine.arguments[1]
@MainActor final class D: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { DispatchQueue.main.async { NSApp.terminate(nil) } }
    func applicationWillTerminate(_ n: Notification) {
        try? "sync\n".write(toFile: out, atomically: false, encoding: .utf8)
        Task { let h = FileHandle(forWritingAtPath: out)!; h.seekToEndOfFile(); h.write(Data("task ran\n".utf8)) }
    }
}
@main struct M { @MainActor static func main() { let d = D(); NSApplication.shared.delegate = d; NSApp.setActivationPolicy(.accessory); withExtendedLifetime(d) { NSApp.run() } } }
