import AppKit

// Temporary stub — replaced by the full AppKit UI in Phase 3.
@main
struct OpenMTPNativeApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate(ignoringOtherApps: true)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.center()
        window.title = "OpenMTP Native"
        window.makeKeyAndOrderFront(nil)
        app.run()
    }
}
