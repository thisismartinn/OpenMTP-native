import AppKit
import MTPDomain

/// Primary application window controller owning native window chrome,
/// native unified NSToolbar (with `isNavigational` Back/Forward and
/// `NSSearchToolbarItem`), window state persistence, and responder-chain menus.
@MainActor
final class MainWindowController: NSWindowController,
    NSWindowDelegate,
    NSToolbarDelegate,
    NSToolbarItemValidation,
    NSMenuItemValidation,
    NSMenuDelegate,
    NSSearchFieldDelegate
{
    let browser = DeviceBrowserViewController()
    private let goMenu: NSMenu

    private func makeMainToolbar() -> NSToolbar {
        let toolbar = NSToolbar(identifier: "OpenMTPMainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        return toolbar
    }

    private weak var searchToolbarItem: NSSearchToolbarItem?

    private static let backItemID = NSToolbarItem.Identifier("back")
    private static let forwardItemID = NSToolbarItem.Identifier("forward")
    private static let uploadItemID = NSToolbarItem.Identifier("upload")
    private static let downloadItemID = NSToolbarItem.Identifier("download")
    private static let deleteItemID = NSToolbarItem.Identifier("delete")
    private static let searchItemID = NSToolbarItem.Identifier("search")
    private static let newFolderItemID = NSToolbarItem.Identifier("newFolder")
    private static let refreshItemID = NSToolbarItem.Identifier("refresh")
    private static let upItemID = NSToolbarItem.Identifier("up")
    private static let downloadFolderItemID = NSToolbarItem.Identifier("downloadFolder")
    private static let connectItemID = NSToolbarItem.Identifier("connect")

    private static let disconnectedSize = NSSize(width: 520, height: 340)
    private static let disconnectedMinSize = NSSize(width: 460, height: 300)
    private static let defaultConnectedSize = NSSize(width: 860, height: 560)
    private static let connectedMinSize = NSSize(width: 580, height: 380)

    private enum DefaultsKey {
        static let connectedWidth = "OpenMTPNative.connectedWindowWidth"
        static let connectedHeight = "OpenMTPNative.connectedWindowHeight"
    }

    private var savedConnectedSize: NSSize
    private var userResizedWhileDisconnected = false
    private var pendingDisconnectedChromeOnExitFullScreen = false
    private var isProgrammaticResize = false
    private var allowCloseWithActiveTransfer = false

    init(goMenu: NSMenu) {
        self.goMenu = goMenu

        let defaults = UserDefaults.standard
        let savedW = defaults.double(forKey: DefaultsKey.connectedWidth)
        let savedH = defaults.double(forKey: DefaultsKey.connectedHeight)
        if savedW >= Self.connectedMinSize.width && savedH >= Self.connectedMinSize.height {
            self.savedConnectedSize = NSSize(width: savedW, height: savedH)
        } else {
            self.savedConnectedSize = Self.defaultConnectedSize
        }

        // Start directly in the compact disconnected/connecting geometry so there is
        // zero visible resize flash on launch.
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.disconnectedSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.title = "OpenMTP Native"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = Self.disconnectedMinSize
        window.setFrame(NSRect(origin: .zero, size: Self.disconnectedSize), display: false)
        window.center()

        super.init(window: window)

        goMenu.delegate = self

        browser.onConnectionStateChanged = { [weak self] connected in
            self?.applyChrome(connected: connected, animate: true)
        }
        browser.onBrowserStateChanged = { [weak self] in
            self?.syncWindowTitleAndValidation()
        }
        browser.onNavigationCommitted = { [weak self] in
            self?.clearSearchInteraction()
        }
        browser.onSearchRequested = { [weak self] in
            self?.beginSearchInteraction()
        }

        window.delegate = self
        window.contentViewController = browser
        window.setFrame(NSRect(origin: .zero, size: Self.disconnectedSize), display: true)
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: Window chrome & sizing

    private func applyChrome(connected: Bool, animate: Bool) {
        guard let window else { return }
        let shouldAnimate = animate && window.isVisible

        if window.styleMask.contains(.fullScreen) {
            if !connected {
                clearSearchInteraction()
                pendingDisconnectedChromeOnExitFullScreen = true
            } else {
                pendingDisconnectedChromeOnExitFullScreen = false
            }
            syncWindowTitleAndValidation()
            return
        }

        if connected {
            pendingDisconnectedChromeOnExitFullScreen = false
            window.titlebarAppearsTransparent = false
            window.titleVisibility = .visible
            window.styleMask.remove(.fullSizeContentView)
            window.minSize = Self.connectedMinSize

            var targetFrame: NSRect?
            if !userResizedWhileDisconnected {
                let frame = centeredTopAnchoredFrame(
                    size: savedConnectedSize,
                    around: window.frame,
                    screen: window.screen)
                targetFrame = frame
                isProgrammaticResize = true
                window.setFrame(frame, display: true, animate: shouldAnimate)
                isProgrammaticResize = false
            }
            if window.toolbar == nil {
                window.toolbar = makeMainToolbar()
                window.toolbarStyle = .unified
                if let targetFrame {
                    isProgrammaticResize = true
                    window.setFrame(targetFrame, display: true, animate: false)
                    isProgrammaticResize = false
                }
            }
            userResizedWhileDisconnected = false
        } else {
            if window.toolbar != nil {
                savedConnectedSize = NSSize(
                    width: max(window.frame.width, Self.connectedMinSize.width),
                    height: max(window.frame.height, Self.connectedMinSize.height))
                persistConnectedSize(savedConnectedSize)
            }
            clearSearchInteraction()
            window.toolbar = nil
            searchToolbarItem = nil
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.minSize = Self.disconnectedMinSize
            userResizedWhileDisconnected = false

            let targetFrame = centeredTopAnchoredFrame(
                size: Self.disconnectedSize,
                around: window.frame,
                screen: window.screen)
            isProgrammaticResize = true
            window.setFrame(targetFrame, display: true, animate: shouldAnimate)
            isProgrammaticResize = false
        }

        syncWindowTitleAndValidation()
    }

    private func syncWindowTitleAndValidation() {
        guard let window else { return }
        window.title = browser.displayTitle
        window.subtitle = browser.displaySubtitle

        searchToolbarItem?.isEnabled = browser.isConnected
        searchToolbarItem?.searchField.isEnabled = browser.isConnected
        window.toolbar?.validateVisibleItems()
    }

    private func persistConnectedSize(_ size: NSSize) {
        UserDefaults.standard.set(Double(size.width), forKey: DefaultsKey.connectedWidth)
        UserDefaults.standard.set(Double(size.height), forKey: DefaultsKey.connectedHeight)
    }

    private func centeredTopAnchoredFrame(size: NSSize, around current: NSRect, screen: NSScreen?) -> NSRect {
        var origin = NSPoint(
            x: round(current.midX - size.width / 2),
            y: round(current.maxY - size.height))
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - size.width))
            origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - size.height))
        }
        return NSRect(origin: origin, size: size)
    }

    // MARK: NSWindowDelegate

    func windowDidEndLiveResize(_ notification: Notification) {
        guard !isProgrammaticResize, let window else { return }
        if browser.isConnected {
            savedConnectedSize = NSSize(
                width: max(window.frame.width, Self.connectedMinSize.width),
                height: max(window.frame.height, Self.connectedMinSize.height))
            persistConnectedSize(savedConnectedSize)
        } else {
            let widthDiff = abs(window.frame.width - Self.disconnectedSize.width)
            let heightDiff = abs(window.frame.height - Self.disconnectedSize.height)
            if widthDiff > 2 || heightDiff > 2 {
                userResizedWhileDisconnected = true
            }
        }
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        if pendingDisconnectedChromeOnExitFullScreen && !browser.isConnected {
            pendingDisconnectedChromeOnExitFullScreen = false
            applyChrome(connected: false, animate: false)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if allowCloseWithActiveTransfer || !browser.hasActiveTransfer {
            return true
        }
        guard sender.attachedSheet == nil else { return false }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "A file transfer is in progress"
        alert.informativeText = "Closing this window will cancel remaining queued transfers and quit OpenMTP Native."
        let closeButton = alert.addButton(withTitle: "Close Anyway")
        closeButton.hasDestructiveAction = true
        closeButton.keyEquivalent = ""
        let keepButton = alert.addButton(withTitle: "Keep Open")
        keepButton.keyEquivalent = "\r"

        alert.beginSheetModal(for: sender) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            self.allowCloseWithActiveTransfer = true
            sender.close()
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        browser.shutdown(waitForDispose: true)
    }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            Self.backItemID,
            Self.forwardItemID,
            .flexibleSpace,
            Self.uploadItemID,
            Self.downloadItemID,
            Self.deleteItemID,
            Self.searchItemID,
        ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [
            Self.newFolderItemID,
            Self.refreshItemID,
            Self.upItemID,
            Self.downloadFolderItemID,
            Self.connectItemID,
        ]
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch itemIdentifier {
        case Self.backItemID:
            return makeToolbarButtonItem(
                itemIdentifier,
                label: "Back",
                symbol: "chevron.backward",
                toolTip: "Back (⌘[)",
                isNavigational: true,
                action: #selector(toolbarBack(_:)))

        case Self.forwardItemID:
            return makeToolbarButtonItem(
                itemIdentifier,
                label: "Forward",
                symbol: "chevron.forward",
                toolTip: "Forward (⌘])",
                isNavigational: true,
                action: #selector(toolbarForward(_:)))

        case Self.uploadItemID:
            return makeToolbarButtonItem(
                itemIdentifier,
                label: "Upload",
                symbol: "plus",
                toolTip: "Upload files from this Mac… (⌘U)",
                action: #selector(toolbarUpload(_:)))

        case Self.downloadItemID:
            return makeToolbarButtonItem(
                itemIdentifier,
                label: "Download",
                symbol: "square.and.arrow.down",
                toolTip: "Download selected items (⇧⌘D)",
                action: #selector(toolbarDownload(_:)))

        case Self.deleteItemID:
            return makeToolbarButtonItem(
                itemIdentifier,
                label: "Delete",
                symbol: "trash",
                toolTip: "Delete selected items immediately (⌘⌫)",
                action: #selector(toolbarDelete(_:)))

        case Self.newFolderItemID:
            return makeToolbarButtonItem(
                itemIdentifier,
                label: "New Folder",
                symbol: "folder.badge.plus",
                toolTip: "New Folder (⇧⌘N)",
                action: #selector(toolbarNewFolder(_:)))

        case Self.refreshItemID:
            return makeToolbarButtonItem(
                itemIdentifier,
                label: "Refresh",
                symbol: "arrow.clockwise",
                toolTip: "Refresh (⌘R)",
                action: #selector(toolbarRefresh(_:)))

        case Self.upItemID:
            return makeToolbarButtonItem(
                itemIdentifier,
                label: "Enclosing Folder",
                symbol: "chevron.up",
                toolTip: "Enclosing Folder (⌘↑)",
                action: #selector(toolbarUp(_:)))

        case Self.downloadFolderItemID:
            return makeToolbarButtonItem(
                itemIdentifier,
                label: "Download Folder",
                symbol: "folder",
                toolTip: "Choose Download Folder…",
                action: #selector(menuChooseDownloadFolder(_:)))

        case Self.connectItemID:
            return makeToolbarButtonItem(
                itemIdentifier,
                label: "Connect",
                symbol: "iphone",
                toolTip: "Reconnect to Android device",
                action: #selector(toolbarConnect(_:)))

        case Self.searchItemID:
            let item = NSSearchToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Search"
            item.paletteLabel = "Search"
            item.toolTip = "Search in current folder (⌘F)"
            item.preferredWidthForSearchField = 200
            item.resignsFirstResponderWithCancel = true
            item.searchField.placeholderString = "Search"
            item.searchField.setAccessibilityLabel("Search in current folder")
            if flag {
                item.searchField.delegate = self
                item.searchField.stringValue = browser.searchQuery
                item.isEnabled = browser.isConnected
                item.searchField.isEnabled = browser.isConnected
                searchToolbarItem = item
            }
            return item

        default:
            return nil
        }
    }

    private func makeToolbarButtonItem(
        _ identifier: NSToolbarItem.Identifier,
        label: String,
        symbol: String,
        toolTip: String,
        isNavigational: Bool = false,
        action: Selector
    ) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = label
        item.paletteLabel = label
        item.toolTip = toolTip
        item.image = Controls.toolbarSymbolImage(symbol, label: label)
        item.isBordered = true
        item.isNavigational = isNavigational
        item.target = self
        item.action = action
        return item
    }

    // MARK: NSToolbarItemValidation

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case Self.backItemID:
            return browser.canGoBack
        case Self.forwardItemID:
            return browser.canGoForward
        case Self.uploadItemID, Self.newFolderItemID, Self.refreshItemID, Self.searchItemID:
            return browser.isConnected
        case Self.downloadItemID, Self.deleteItemID:
            return browser.isConnected && browser.hasSelection
        case Self.upItemID:
            return browser.canGoUp
        case Self.connectItemID:
            return !browser.isConnecting
        default:
            return true
        }
    }

    // MARK: Search interaction (NSSearchFieldDelegate)

    private func beginSearchInteraction() {
        guard browser.isConnected, let searchToolbarItem else { return }
        searchToolbarItem.beginSearchInteraction()
    }

    private func clearSearchInteraction() {
        if !browser.searchQuery.isEmpty {
            browser.setSearchQuery("")
        }
        if let searchToolbarItem {
            searchToolbarItem.searchField.stringValue = ""
            searchToolbarItem.endSearchInteraction()
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField,
              field === searchToolbarItem?.searchField else { return }
        browser.setSearchQuery(field.stringValue)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField,
              field === searchToolbarItem?.searchField else { return }
        if field.stringValue.isEmpty {
            searchToolbarItem?.endSearchInteraction()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === searchToolbarItem?.searchField else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation) {
            clearSearchInteraction()
            window?.makeFirstResponder(browser.tableView)
            return true
        }
        return false
    }

    // MARK: Toolbar actions

    @objc private func toolbarBack(_ sender: Any?) { browser.handleBack() }
    @objc private func toolbarForward(_ sender: Any?) { browser.handleForward() }
    @objc private func toolbarUpload(_ sender: Any?) { browser.handleUploadPanel() }
    @objc private func toolbarDownload(_ sender: Any?) { browser.handleDownload() }
    @objc private func toolbarDelete(_ sender: Any?) { browser.deleteSelected() }
    @objc private func toolbarNewFolder(_ sender: Any?) { browser.createNewFolder() }
    @objc private func toolbarRefresh(_ sender: Any?) { browser.reload() }
    @objc private func toolbarUp(_ sender: Any?) { browser.handleUp() }
    @objc private func toolbarConnect(_ sender: Any?) { browser.handleConnect() }

    // MARK: Responder-chain menu actions

    @objc func menuConnectDevice(_ sender: Any?) { browser.handleConnect() }
    @objc func menuOpenSelection(_ sender: Any?) { browser.openSelectedItem() }
    @objc func menuUpload(_ sender: Any?) { browser.handleUploadPanel() }
    @objc func menuDownload(_ sender: Any?) { browser.handleDownload() }
    @objc func menuChooseDownloadFolder(_ sender: Any?) { browser.handleChooseDownloadFolder() }
    @objc func menuRevealDownloadFolder(_ sender: Any?) { browser.revealDownloadFolder() }
    @objc func menuNewFolder(_ sender: Any?) { browser.createNewFolder() }
    @objc func menuRename(_ sender: Any?) { browser.renameSelected() }
    @objc func menuDelete(_ sender: Any?) { browser.deleteSelected() }
    @objc func menuGetInfo(_ sender: Any?) { browser.handleGetInfo() }
    @objc func menuRefresh(_ sender: Any?) { browser.reload() }
    @objc func menuBack(_ sender: Any?) { browser.handleBack() }
    @objc func menuForward(_ sender: Any?) { browser.handleForward() }
    @objc func menuUp(_ sender: Any?) { browser.handleUp() }
    @objc func menuGoToFolder(_ sender: Any?) { browser.goToFolder() }
    @objc func menuToggleHiddenFiles(_ sender: Any?) { browser.toggleShowHiddenFiles() }
    @objc func menuTogglePathBar(_ sender: Any?) { browser.togglePathBar() }
    @objc func menuToggleStatusBar(_ sender: Any?) { browser.toggleStatusBar() }
    @objc func performFind(_ sender: Any?) { beginSearchInteraction() }

    @objc func copy(_ sender: Any?) { browser.copySelectedNames() }
    @objc func copyPath(_ sender: Any?) { browser.copySelectedPaths() }
    @objc func paste(_ sender: Any?) { browser.pasteFromClipboard() }
    @objc override func selectAll(_ sender: Any?) {
        window?.makeFirstResponder(browser.tableView)
        browser.tableView.selectAll(sender)
    }

    @objc func sortByName(_ sender: Any?) { browser.setSort(.name) }
    @objc func sortByDateModified(_ sender: Any?) { browser.setSort(.modified) }
    @objc func sortBySize(_ sender: Any?) { browser.setSort(.size) }
    @objc func sortByKind(_ sender: Any?) { browser.setSort(.kind) }
    @objc func sortOrderAscending(_ sender: Any?) { browser.setSortOrder(ascending: true) }
    @objc func sortOrderDescending(_ sender: Any?) { browser.setSortOrder(ascending: false) }

    @objc private func menuSelectStorage(_ sender: NSMenuItem) {
        browser.selectStorage(at: sender.tag)
    }

    // MARK: NSMenuItemValidation

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let isEditingText = window?.firstResponder is NSTextView
        let selected = browser.selectedItems

        switch menuItem.action {
        case #selector(menuConnectDevice(_:)):
            menuItem.title = browser.isConnected ? "Reconnect Device" : "Connect Device"
            return !browser.isConnecting
        case #selector(menuOpenSelection(_:)):
            return !isEditingText && browser.isConnected && selected.count == 1 && selected[0].isFolder
        case #selector(menuGetInfo(_:)):
            return browser.isConnected && !selected.isEmpty
        case #selector(menuNewFolder(_:)),
             #selector(menuUpload(_:)),
             #selector(menuRefresh(_:)),
             #selector(menuGoToFolder(_:)),
             #selector(performFind(_:)):
            return browser.isConnected
        case #selector(menuRename(_:)):
            return !isEditingText && browser.isConnected && selected.count == 1
        case #selector(menuDelete(_:)):
            return !isEditingText && browser.isConnected && !selected.isEmpty
        case #selector(menuDownload(_:)):
            return browser.isConnected && !selected.isEmpty
        case #selector(menuBack(_:)):
            return browser.canGoBack
        case #selector(menuForward(_:)):
            return browser.canGoForward
        case #selector(menuUp(_:)):
            return browser.canGoUp
        case #selector(copy(_:)):
            return !isEditingText && browser.isConnected && !selected.isEmpty
        case #selector(copyPath(_:)):
            return browser.isConnected && !selected.isEmpty
        case #selector(paste(_:)):
            return !isEditingText && browser.isConnected && !browser.pasteboardLocalFileURLs().isEmpty
        case #selector(selectAll(_:)):
            return !isEditingText && browser.isConnected && !browser.items.isEmpty
        case #selector(menuToggleHiddenFiles(_:)):
            menuItem.title = browser.showHiddenFiles ? "Hide Hidden Files" : "Show Hidden Files"
            return browser.isConnected
        case #selector(menuTogglePathBar(_:)):
            menuItem.title = browser.showsPathBar ? "Hide Path Bar" : "Show Path Bar"
            return browser.isConnected
        case #selector(menuToggleStatusBar(_:)):
            menuItem.title = browser.showsStatusBar ? "Hide Status Bar" : "Show Status Bar"
            return browser.isConnected
        case #selector(sortByName(_:)):
            menuItem.state = browser.sortKey == .name ? .on : .off
            return browser.isConnected
        case #selector(sortByDateModified(_:)):
            menuItem.state = browser.sortKey == .modified ? .on : .off
            return browser.isConnected
        case #selector(sortBySize(_:)):
            menuItem.state = browser.sortKey == .size ? .on : .off
            return browser.isConnected
        case #selector(sortByKind(_:)):
            menuItem.state = browser.sortKey == .kind ? .on : .off
            return browser.isConnected
        case #selector(sortOrderAscending(_:)):
            menuItem.state = browser.sortAscending ? .on : .off
            return browser.isConnected
        case #selector(sortOrderDescending(_:)):
            menuItem.state = !browser.sortAscending ? .on : .off
            return browser.isConnected
        default:
            return true
        }
    }

    // MARK: NSMenuDelegate (dynamic Go -> Storage items)

    private static let dynamicStorageTag = 9001

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === goMenu else { return }
        menu.items
            .filter { $0.tag == Self.dynamicStorageTag || $0.identifier?.rawValue == "dynamic-storage" }
            .forEach { menu.removeItem($0) }
        guard browser.isConnected, !browser.storages.isEmpty else { return }

        let sep = NSMenuItem.separator()
        sep.tag = Self.dynamicStorageTag
        menu.addItem(sep)

        for (index, storage) in browser.storages.enumerated() {
            let item = NSMenuItem(
                title: storage.displayName,
                action: #selector(menuSelectStorage(_:)),
                keyEquivalent: "")
            item.target = self
            item.tag = index
            item.identifier = NSUserInterfaceItemIdentifier("dynamic-storage")
            item.state = index == browser.selectedStorageIndex ? .on : .off
            let symbol = storage.storageType == 4 ? "sdcard" : "iphone"
            item.image = Controls.menuImage(symbol)
            menu.addItem(item)
        }
    }
}
