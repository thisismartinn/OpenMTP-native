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
        // The native title area cannot sit after Back/Forward, so the
        // visible title is a toolbar item; the window title stays for
        // VoiceOver, the Window menu and window restoration.
        window.title = "OpenMTP Native"
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 560, height: 360)
        // Setting contentViewController can resize the window to the
        // controller's fitting size; explicitly restore the intended frame.
        window.setFrame(NSRect(x: 0, y: 0, width: 800, height: 520), display: true)
        window.center()
        self.window = window

        let toolbar = NSToolbar(identifier: "OpenMTPToolbar")
        toolbar.delegate = main
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // MARK: Main menu

    private func buildMainMenu() {
        let mainMenu = NSMenu()
        mainMenu.addItem(applicationMenuItem())
        mainMenu.addItem(fileMenuItem())
        mainMenu.addItem(editMenuItem())
        mainMenu.addItem(viewMenuItem())
        mainMenu.addItem(goMenuItem())
        mainMenu.addItem(windowMenuItem())
        mainMenu.addItem(helpMenuItem())
        NSApplication.shared.mainMenu = mainMenu
    }

    private func applicationMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "OpenMTP Native")
        menu.addItem(withTitle: "About OpenMTP Native",
                     action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())

        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        servicesItem.submenu = servicesMenu
        menu.addItem(servicesItem)
        NSApp.servicesMenu = servicesMenu

        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide OpenMTP Native",
                     action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = menu.addItem(withTitle: "Hide Others",
                                      action: #selector(NSApplication.hideOtherApplications(_:)),
                                      keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: "Show All",
                     action: #selector(NSApplication.unhideAllApplications(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit OpenMTP Native",
                     action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = menu
        return item
    }

    private func fileMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "File")
        menu.addItem(withTitle: "Connect Device",
                     action: #selector(MainViewController.menuConnectDevice(_:)),
                     keyEquivalent: "")
        menu.addItem(withTitle: "Upload…",
                     action: #selector(MainViewController.menuUpload(_:)),
                     keyEquivalent: "u")
        menu.addItem(withTitle: "Download",
                     action: #selector(MainViewController.menuDownload(_:)),
                     keyEquivalent: "")
        menu.addItem(withTitle: "Choose Download Folder…",
                     action: #selector(MainViewController.menuChooseDownloadFolder(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())

        let newFolder = menu.addItem(withTitle: "New Folder",
                                     action: #selector(MainViewController.menuNewFolder(_:)),
                                     keyEquivalent: "n")
        newFolder.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(withTitle: "Rename",
                     action: #selector(MainViewController.menuRename(_:)),
                     keyEquivalent: "")
        menu.addItem(withTitle: "Delete Immediately…",
                     action: #selector(MainViewController.menuDelete(_:)),
                     keyEquivalent: "\u{7f}")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Get Info",
                     action: #selector(MainViewController.menuGetInfo(_:)),
                     keyEquivalent: "i")
        menu.addItem(withTitle: "Refresh",
                     action: #selector(MainViewController.menuRefresh(_:)),
                     keyEquivalent: "r")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Close",
                     action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        item.submenu = menu
        return item
    }

    private func editMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = menu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Find",
                     action: #selector(MainViewController.performFind(_:)),
                     keyEquivalent: "f")
        item.submenu = menu
        return item
    }

    private func viewMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "View")

        let sortItem = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: "")
        let sortMenu = NSMenu(title: "Sort By")
        sortMenu.addItem(withTitle: "Name",
                         action: #selector(MainViewController.sortByName(_:)),
                         keyEquivalent: "")
        sortMenu.addItem(withTitle: "Date Modified",
                         action: #selector(MainViewController.sortByDateModified(_:)),
                         keyEquivalent: "")
        sortMenu.addItem(withTitle: "Size",
                         action: #selector(MainViewController.sortBySize(_:)),
                         keyEquivalent: "")
        sortMenu.addItem(withTitle: "Kind",
                         action: #selector(MainViewController.sortByKind(_:)),
                         keyEquivalent: "")
        sortItem.submenu = sortMenu
        menu.addItem(sortItem)
        menu.addItem(.separator())

        let fullScreen = menu.addItem(withTitle: "Enter Full Screen",
                                      action: #selector(NSWindow.toggleFullScreen(_:)),
                                      keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        item.submenu = menu
        return item
    }

    private func goMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Go")
        menu.addItem(withTitle: "Back",
                     action: #selector(MainViewController.menuBack(_:)),
                     keyEquivalent: "[")
        menu.addItem(withTitle: "Forward",
                     action: #selector(MainViewController.menuForward(_:)),
                     keyEquivalent: "]")
        menu.addItem(.separator())
        let up = menu.addItem(withTitle: "Enclosing Folder",
                              action: #selector(MainViewController.menuUp(_:)),
                              keyEquivalent: "\u{F700}")
        up.keyEquivalentModifierMask = [.command]
        item.submenu = menu
        return item
    }

    private func windowMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Window")
        menu.addItem(withTitle: "Minimize",
                     action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: "Zoom",
                     action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Bring All to Front",
                     action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        item.submenu = menu
        NSApp.windowsMenu = menu
        return item
    }

    private func helpMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Help")
        let github = menu.addItem(withTitle: "OpenMTP Native on GitHub",
                                  action: #selector(openProjectPage(_:)), keyEquivalent: "")
        github.target = self
        let issues = menu.addItem(withTitle: "Report an Issue…",
                                  action: #selector(openIssuePage(_:)), keyEquivalent: "")
        issues.target = self
        item.submenu = menu
        NSApp.helpMenu = menu
        return item
    }

    @objc private func openProjectPage(_ sender: Any?) {
        guard let url = URL(string: "https://github.com/thisismartinn/OpenMTP-native") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func openIssuePage(_ sender: Any?) {
        guard let url = URL(string: "https://github.com/thisismartinn/OpenMTP-native/issues") else { return }
        NSWorkspace.shared.open(url)
    }
}
