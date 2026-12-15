import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var mainViewController: MainViewController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()

        let main = MainViewController()
        mainViewController = main

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.contentViewController = main
        window.title = "Android Device"
        // The visible title is a toolbar item (after Back/Forward, like
        // Finder); hide the titlebar's own title text. window.title is
        // still maintained for accessibility/proxy purposes.
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 560, height: 360)
        // Setting contentViewController can resize the window to the
        // controller's fitting size; explicitly restore the intended frame.
        window.setFrame(NSRect(x: 0, y: 0, width: 800, height: 520), display: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window

        let toolbar = NSToolbar(identifier: "OpenMTPToolbar")
        toolbar.delegate = main
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        window.toolbar = toolbar
        window.toolbarStyle = .unified
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About OpenMTP Native", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit OpenMTP Native", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // File menu: pane operations. Actions are nil-target, so they walk
        // the responder chain to the active pane (text fields still get
        // their standard Copy/Paste first, as they are earlier in the chain).
        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "File")
        // Every toolbar command is also a menu command
        // (toolbars.md › Desktop). Ellipsis = opens a panel/dialog.
        fileMenu.addItem(withTitle: "Connect Device", action: #selector(DevicePaneViewController.handleConnect), keyEquivalent: "")
        fileMenu.addItem(withTitle: "Upload…", action: #selector(DevicePaneViewController.handleUploadPanel), keyEquivalent: "")
        fileMenu.addItem(withTitle: "Download", action: #selector(DevicePaneViewController.handleDownload), keyEquivalent: "")
        fileMenu.addItem(withTitle: "Choose Download Folder…", action: #selector(DevicePaneViewController.handleChooseDownloadFolder), keyEquivalent: "")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "New Folder", action: #selector(BrowserPaneViewController.keyNewFolder(_:)), keyEquivalent: "n")
        fileMenu.addItem(withTitle: "Rename…", action: #selector(BrowserPaneViewController.keyRename(_:)), keyEquivalent: "d")
        fileMenu.addItem(withTitle: "Refresh", action: #selector(BrowserPaneViewController.keyRefreshPanel(_:)), keyEquivalent: "r")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Delete", action: #selector(BrowserPaneViewController.keyDelete(_:)), keyEquivalent: "\u{7f}")
        fileItem.submenu = fileMenu

        let goItem = NSMenuItem()
        mainMenu.addItem(goItem)
        let goMenu = NSMenu(title: "Go")
        goMenu.addItem(withTitle: "Back", action: #selector(DevicePaneViewController.handleBack), keyEquivalent: "[")
        goMenu.addItem(withTitle: "Forward", action: #selector(DevicePaneViewController.handleForward), keyEquivalent: "]")
        goMenu.addItem(.separator())
        let upItem = NSMenuItem(title: "Up Folder", action: #selector(BrowserPaneViewController.handleUp), keyEquivalent: "\u{F700}")
        goMenu.addItem(upItem)
        goItem.submenu = goMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: Selector(("cut:")), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(BrowserPaneViewController.keyCopySelection(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(BrowserPaneViewController.keyPasteSelection(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: Selector(("selectAll:")), keyEquivalent: "a")
        editItem.submenu = editMenu

        NSApplication.shared.mainMenu = mainMenu
    }
}
