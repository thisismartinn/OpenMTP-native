import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindowController: MainWindowController?
    private let goMenu = NSMenu(title: "Go")

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()

        let controller = MainWindowController(goMenu: goMenu)
        mainWindowController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            mainWindowController?.showWindow(nil)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        mainWindowController?.browser.shutdown(waitForDispose: true)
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
                     action: #selector(MainWindowController.menuConnectDevice(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())

        menu.addItem(withTitle: "Open",
                     action: #selector(MainWindowController.menuOpenSelection(_:)),
                     keyEquivalent: "o")
        menu.addItem(withTitle: "Get Info",
                     action: #selector(MainWindowController.menuGetInfo(_:)),
                     keyEquivalent: "i")
        menu.addItem(.separator())

        let newFolder = menu.addItem(withTitle: "New Folder",
                                     action: #selector(MainWindowController.menuNewFolder(_:)),
                                     keyEquivalent: "n")
        newFolder.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(withTitle: "Rename",
                     action: #selector(MainWindowController.menuRename(_:)),
                     keyEquivalent: "")
        menu.addItem(withTitle: "Delete Immediately…",
                     action: #selector(MainWindowController.menuDelete(_:)),
                     keyEquivalent: "\u{7f}")
        menu.addItem(.separator())

        menu.addItem(withTitle: "Upload…",
                     action: #selector(MainWindowController.menuUpload(_:)),
                     keyEquivalent: "u")
        let download = menu.addItem(withTitle: "Download",
                                    action: #selector(MainWindowController.menuDownload(_:)),
                                    keyEquivalent: "d")
        download.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(withTitle: "Choose Download Folder…",
                     action: #selector(MainWindowController.menuChooseDownloadFolder(_:)),
                     keyEquivalent: "")
        menu.addItem(withTitle: "Reveal Download Folder in Finder",
                     action: #selector(MainWindowController.menuRevealDownloadFolder(_:)),
                     keyEquivalent: "")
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
        let copyPath = menu.addItem(withTitle: "Copy Path",
                                    action: #selector(MainWindowController.copyPath(_:)),
                                    keyEquivalent: "c")
        copyPath.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Find",
                     action: #selector(MainWindowController.performFind(_:)),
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
                         action: #selector(MainWindowController.sortByName(_:)),
                         keyEquivalent: "")
        sortMenu.addItem(withTitle: "Date Modified",
                         action: #selector(MainWindowController.sortByDateModified(_:)),
                         keyEquivalent: "")
        sortMenu.addItem(withTitle: "Size",
                         action: #selector(MainWindowController.sortBySize(_:)),
                         keyEquivalent: "")
        sortMenu.addItem(withTitle: "Kind",
                         action: #selector(MainWindowController.sortByKind(_:)),
                         keyEquivalent: "")
        sortMenu.addItem(.separator())
        sortMenu.addItem(withTitle: "Ascending",
                         action: #selector(MainWindowController.sortOrderAscending(_:)),
                         keyEquivalent: "")
        sortMenu.addItem(withTitle: "Descending",
                         action: #selector(MainWindowController.sortOrderDescending(_:)),
                         keyEquivalent: "")
        sortItem.submenu = sortMenu
        menu.addItem(sortItem)
        menu.addItem(.separator())

        let hiddenFiles = menu.addItem(withTitle: "Show Hidden Files",
                                       action: #selector(MainWindowController.menuToggleHiddenFiles(_:)),
                                       keyEquivalent: ".")
        hiddenFiles.keyEquivalentModifierMask = [.command, .shift]

        let pathBar = menu.addItem(withTitle: "Show Path Bar",
                                   action: #selector(MainWindowController.menuTogglePathBar(_:)),
                                   keyEquivalent: "p")
        pathBar.keyEquivalentModifierMask = [.command, .option]

        menu.addItem(withTitle: "Show Status Bar",
                     action: #selector(MainWindowController.menuToggleStatusBar(_:)),
                     keyEquivalent: "/")
        menu.addItem(.separator())

        menu.addItem(withTitle: "Hide Toolbar",
                     action: #selector(NSWindow.toggleToolbarShown(_:)),
                     keyEquivalent: "t").keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: "Customize Toolbar…",
                     action: #selector(NSWindow.runToolbarCustomizationPalette(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())

        menu.addItem(withTitle: "Refresh",
                     action: #selector(MainWindowController.menuRefresh(_:)),
                     keyEquivalent: "r")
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
        goMenu.addItem(withTitle: "Back",
                       action: #selector(MainWindowController.menuBack(_:)),
                       keyEquivalent: "[")
        goMenu.addItem(withTitle: "Forward",
                       action: #selector(MainWindowController.menuForward(_:)),
                       keyEquivalent: "]")
        goMenu.addItem(.separator())
        let up = goMenu.addItem(withTitle: "Enclosing Folder",
                                action: #selector(MainWindowController.menuUp(_:)),
                                keyEquivalent: "\u{F700}")
        up.keyEquivalentModifierMask = [.command]
        let goToFolder = goMenu.addItem(withTitle: "Go to Folder…",
                                        action: #selector(MainWindowController.menuGoToFolder(_:)),
                                        keyEquivalent: "g")
        goToFolder.keyEquivalentModifierMask = [.command, .shift]
        item.submenu = goMenu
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
