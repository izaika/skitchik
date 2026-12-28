import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController!
    /// `--no-autopaste` starts empty, for checking the app without touching the clipboard.
    private let autoPaste = !CommandLine.arguments.contains("--no-autopaste")

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = AppController()
        controller.canvas.onCopied = { NSApp.terminate(nil) }
        NSApp.mainMenu = controller.makeMenu()
        controller.show()
        NSApp.activate()
        // After the window is up, so a system clipboard prompt has something to sit over.
        DispatchQueue.main.async { self.refresh() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        DispatchQueue.main.async { self.refresh() }
    }

    /// Launching again from Spotlight while the window is still open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller.window.makeKeyAndOrderFront(nil)
        refresh()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func refresh() {
        if autoPaste { controller?.takeFromClipboardIfUntouched() }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
