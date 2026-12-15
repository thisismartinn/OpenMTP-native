import AppKit
import MTPDomain

/// Main window content: one device browser pane on top and a compact
/// transfer bar at the bottom. The toolbar follows Finder's arrangement:
/// Back/Forward, a two-line title, then the file actions and search.
final class MainViewController: NSViewController, NSToolbarDelegate, NSMenuItemValidation {
    private let devicePane = DevicePaneViewController()
    private let coordinator = TransferCoordinator()
    private let transferBar = TransferBarView()
    private let titleView = ToolbarTitleView()

    private var searchToolbarItem: NSToolbarItem?
    private var searchExpandedView: NSView?

    /// Stashed while disconnected so the window can drop its toolbar
    /// (and title bar) entirely, then get the same toolbar back.
    private var detachedToolbar: NSToolbar?
    private var sizeBeforeDisconnect: NSSize?
    private var disconnectedSizeApplied: NSSize?
    private static let searchImage = Controls.symbolImage(
        "magnifyingglass", pointSize: 17, weight: .medium, label: "Search")
    private var transferDismissToken = 0

    private static let connectItemID = NSToolbarItem.Identifier("connect")
    private static let refreshItemID = NSToolbarItem.Identifier("refreshAll")
    private static let folderItemID = NSToolbarItem.Identifier("downloadFolder")
    private static let newFolderItemID = NSToolbarItem.Identifier("newFolder")
    private static let upItemID = NSToolbarItem.Identifier("up")
    private static let searchItemID = NSToolbarItem.Identifier("search")
    private static let uploadItemID = NSToolbarItem.Identifier("upload")
    private static let downloadItemID = NSToolbarItem.Identifier("download")
    private static let deleteItemID = NSToolbarItem.Identifier("delete")
    private static let backItemID = NSToolbarItem.Identifier("back")
    private static let forwardItemID = NSToolbarItem.Identifier("forward")
    private static let titleItemID = NSToolbarItem.Identifier("title")

    private static let trailingItemIDs: [NSToolbarItem.Identifier] = [
        uploadItemID, downloadItemID, deleteItemID, searchItemID,
    ]

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        addChild(devicePane)
        devicePane.transferEnqueuer = { [weak self] request in
            self?.coordinator.enqueue(request)
        }
        devicePane.onConnectionStateChanged = { [weak self] connected in
            self?.applyToolbarVisibility(connected)
        }
        devicePane.onSearchEscape = { [weak self] in
            self?.collapseSearch()
        }
        devicePane.onSelectionChanged = { [weak self] in
            self?.syncToolbarItemStates()
        }
        devicePane.onTitleChanged = { [weak self] title, subtitle in
            guard let self else { return }
            self.titleView.update(title: title, subtitle: subtitle,
                                  toolTip: self.devicePane.isConnected
                                      ? "\(subtitle):\(self.devicePane.currentDevicePath)" : nil)
            self.view.window?.title = title
        }

        let paneView = devicePane.view
        paneView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(paneView)

        transferBar.onCancel = { [weak self] in self?.coordinator.cancelActive() }
        transferBar.onDismiss = { [weak self] in self?.coordinator.dismiss() }
        root.addSubview(transferBar)

        NSLayoutConstraint.activate([
            paneView.topAnchor.constraint(equalTo: root.topAnchor),
            paneView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            paneView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            paneView.bottomAnchor.constraint(equalTo: transferBar.topAnchor),

            transferBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            transferBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            transferBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])

        coordinator.onStateChange = { [weak self] state in
            Task { @MainActor in self?.applyTransferState(state) }
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        titleView.update(title: devicePane.displayTitle, subtitle: devicePane.displaySubtitle,
                         toolTip: devicePane.isConnected
                             ? "\(devicePane.displaySubtitle):\(devicePane.currentDevicePath)" : nil)
        applyToolbarVisibility(devicePane.isConnected)
    }

    // MARK: Transfer bar

    private func applyTransferState(_ state: TransferUIState) {
        transferDismissToken += 1
        let token = transferDismissToken
        transferBar.apply(state)
        view.needsLayout = true
        // Completed transfers dismiss themselves; failures stay
        // until manually dismissed. A newer state cancels the timer.
        if state.isVisible && !state.isActive && !state.isError {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.transferDismissToken == token else { return }
                self.coordinator.dismiss()
            }
        }
    }

    // MARK: Toolbar visibility & validation

    /// While disconnected the window drops its toolbar (and, via a
    /// full-size content view, the title bar strip itself) and shrinks
    /// to a compact frame — the empty state is all there is to show.
    /// Connecting restores the stashed toolbar and the previous size.
    private static let disconnectedSize = NSSize(width: 520, height: 320)
    private static let disconnectedMinSize = NSSize(width: 460, height: 280)
    private static let connectedMinSize = NSSize(width: 560, height: 360)

    private func applyToolbarVisibility(_ connected: Bool) {
        guard let window = view.window else { return }
        if detachedToolbar == nil {
            detachedToolbar = window.toolbar
        }
        if window.styleMask.contains(.fullScreen) {
            if !connected { collapseSearch() }
            return
        }
        if connected {
            // Decide on size restore before re-attaching the toolbar:
            // that alone grows the frame, so the compact-size match
            // would never hold afterwards.
            let restoreSize = restorableSize(for: window)
            window.titlebarAppearsTransparent = false
            window.styleMask.remove(.fullSizeContentView)
            if window.toolbar == nil, let detachedToolbar {
                window.toolbar = detachedToolbar
                window.toolbarStyle = .unified
            }
            ensureConnectedToolbarItems(in: window)
            window.minSize = Self.connectedMinSize
            sizeBeforeDisconnect = nil
            disconnectedSizeApplied = nil
            if let restoreSize {
                window.setFrame(frame(withSize: restoreSize, anchoredAtTopOf: window.frame, screen: window.screen),
                                display: true, animate: true)
            }
        } else {
            // Capture the connected frame before detaching anything:
            // toolbar/style changes alone resize the window.
            if sizeBeforeDisconnect == nil {
                sizeBeforeDisconnect = window.frame.size
            }
            collapseSearch()
            window.toolbar = nil
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            shrinkToDisconnectedWindowSize(window)
        }
        syncToolbarItemStates()
        window.toolbar?.validateVisibleItems()
    }

    /// Explicitly sync enabled states. The system does not reliably
    /// call validateToolbarItem for this toolbar (observed on the
    /// search item after a disconnect/reconnect cycle), so state
    /// changes push isEnabled directly; validateToolbarItem mirrors
    /// the same rules if the system does call it.
    private func syncToolbarItemStates() {
        guard let toolbar = view.window?.toolbar else { return }
        for item in toolbar.items {
            switch item.itemIdentifier {
            case Self.backItemID: item.isEnabled = devicePane.canGoBack
            case Self.forwardItemID: item.isEnabled = devicePane.canGoForward
            case Self.uploadItemID: item.isEnabled = devicePane.isConnected
            case Self.downloadItemID, Self.deleteItemID:
                item.isEnabled = devicePane.isConnected && devicePane.hasSelection
            case Self.searchItemID: item.isEnabled = devicePane.isConnected
            case Self.upItemID:
                item.isEnabled = devicePane.isConnected && devicePane.currentDevicePath != "/"
            case Self.newFolderItemID, Self.refreshItemID, Self.connectItemID:
                item.isEnabled = devicePane.isConnected
            default: break
            }
        }
    }

    private func ensureConnectedToolbarItems(in window: NSWindow) {
        guard let toolbar = window.toolbar else { return }
        if !toolbar.items.contains(where: { $0.itemIdentifier == Self.titleItemID }) {
            // Back after Forward (and its .space), before the flexible
            // space that pushes the actions trailing.
            let flexIndex = toolbar.items.firstIndex(where: {
                $0.itemIdentifier == .flexibleSpace
            }) ?? toolbar.items.count
            toolbar.insertItem(withItemIdentifier: Self.titleItemID, at: flexIndex)
        }
        let missing = Self.trailingItemIDs.filter { id in
            !toolbar.items.contains(where: { $0.itemIdentifier == id })
        }
        if !missing.isEmpty {
            // Insert before a trailing .space if the (possibly
            // customized) toolbar has one, else append at the end.
            var insertAt = toolbar.items.count
            if toolbar.items.last?.itemIdentifier == .space {
                insertAt -= 1
            }
            for id in missing {
                toolbar.insertItem(withItemIdentifier: id, at: insertAt)
                insertAt += 1
            }
        }
    }

    private func shrinkToDisconnectedWindowSize(_ window: NSWindow) {
        window.minSize = Self.disconnectedMinSize
        let target = Self.disconnectedSize
        window.setFrame(frame(withSize: target, anchoredAtTopOf: window.frame, screen: window.screen),
                        display: true, animate: true)
        disconnectedSizeApplied = target
    }

    /// The pre-disconnect size to restore on reconnect, but only if
    /// the user didn't resize the compact window themselves meanwhile.
    private func restorableSize(for window: NSWindow) -> NSSize? {
        guard let saved = sizeBeforeDisconnect, let applied = disconnectedSizeApplied,
              abs(window.frame.width - applied.width) < 1,
              abs(window.frame.height - applied.height) < 1 else { return nil }
        return saved
    }

    private func frame(withSize size: NSSize, anchoredAtTopOf frame: NSRect, screen: NSScreen?) -> NSRect {
        var origin = NSPoint(x: frame.minX, y: frame.maxY - size.height)
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - size.width))
            origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - size.height))
        }
        return NSRect(origin: origin, size: size)
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case Self.backItemID: return devicePane.canGoBack
        case Self.forwardItemID: return devicePane.canGoForward
        case Self.uploadItemID, Self.newFolderItemID, Self.refreshItemID, Self.connectItemID:
            return devicePane.isConnected
        case Self.downloadItemID, Self.deleteItemID:
            return devicePane.isConnected && devicePane.hasSelection
        case Self.upItemID:
            return devicePane.isConnected && devicePane.currentDevicePath != "/"
        case Self.searchItemID:
            return devicePane.isConnected
        default:
            return true
        }
    }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // All glyph items are the same fixed width, evenly spaced;
        // no trailing spacer, so the right edge inset mirrors the
        // gap after the traffic lights on the leading edge.
        [Self.backItemID, Self.forwardItemID, .space, Self.titleItemID, .flexibleSpace]
            + Self.trailingItemIDs
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [
            Self.newFolderItemID, Self.folderItemID, Self.connectItemID,
            Self.refreshItemID, Self.upItemID,
        ]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case Self.backItemID:
            return makeToolbarItem(itemIdentifier, label: "Back", symbol: "chevron.left",
                                   pointSize: 17, weight: .semibold,
                                   toolTip: "Back", action: #selector(toolbarBack(_:)))
        case Self.forwardItemID:
            return makeToolbarItem(itemIdentifier, label: "Forward", symbol: "chevron.right",
                                   pointSize: 17, weight: .semibold,
                                   toolTip: "Forward", action: #selector(toolbarForward(_:)))
        case Self.uploadItemID:
            return makeToolbarItem(itemIdentifier, label: "Upload", symbol: "square.and.arrow.up",
                                   toolTip: "Upload files from this Mac…",
                                   action: #selector(toolbarUpload))
        case Self.downloadItemID:
            return makeToolbarItem(itemIdentifier, label: "Download", symbol: "square.and.arrow.down",
                                   toolTip: "Download the selection to this Mac",
                                   action: #selector(toolbarDownload))
        case Self.deleteItemID:
            return makeToolbarItem(itemIdentifier, label: "Delete", symbol: "trash",
                                   toolTip: "Delete the selected items",
                                   action: #selector(toolbarDelete))
        case Self.newFolderItemID:
            return makeToolbarItem(itemIdentifier, label: "New Folder", symbol: "folder.badge.plus",
                                   toolTip: "New Folder", action: #selector(toolbarNewFolder))
        case Self.refreshItemID:
            return makeToolbarItem(itemIdentifier, label: "Refresh", symbol: "arrow.clockwise",
                                   toolTip: "Refresh", action: #selector(toolbarRefresh))
        case Self.connectItemID:
            return makeToolbarItem(itemIdentifier, label: "Connect Device", symbol: "iphone",
                                   toolTip: "Connect to the Android device",
                                   action: #selector(toolbarConnect))
        case Self.upItemID:
            return makeToolbarItem(itemIdentifier, label: "Enclosing Folder", symbol: "chevron.up",
                                   toolTip: "Enclosing Folder", action: #selector(toolbarUp))
        case Self.folderItemID:
            return makeToolbarItem(itemIdentifier, label: "Download Folder", symbol: "folder",
                                   toolTip: "Choose Download Folder…",
                                   action: #selector(menuChooseDownloadFolder(_:)))
        case Self.titleItemID:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Title"
            item.paletteLabel = "Title"
            item.view = titleView
            item.minSize = NSSize(width: 120, height: 34)
            item.maxSize = NSSize(width: 320, height: 34)
            return item
        case Self.searchItemID:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Search"
            item.paletteLabel = "Search"
            item.toolTip = "Search in current folder"
            item.image = Self.searchImage
            item.isBordered = false
            item.minSize = NSSize(width: 32, height: 30)
            item.maxSize = NSSize(width: 32, height: 30)
            item.target = self
            item.action = #selector(expandSearch)
            searchToolbarItem = item
            return item
        case .flexibleSpace, .space:
            return nil
        default:
            return nil
        }
    }

    private func makeToolbarItem(_ identifier: NSToolbarItem.Identifier, label: String,
                                 symbol: String, pointSize: CGFloat = 17,
                                 weight: NSFont.Weight = .medium,
                                 toolTip: String, action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = label
        item.paletteLabel = label
        item.toolTip = toolTip
        item.image = Controls.symbolImage(symbol, pointSize: pointSize, weight: weight, label: label)
        // Native borderless glyphs at a fixed item width so centres
        // stay evenly spaced (~32pt) regardless of glyph width.
        item.isBordered = false
        item.minSize = NSSize(width: 32, height: 30)
        item.maxSize = NSSize(width: 32, height: 30)
        item.target = self
        item.action = action
        return item
    }

    // MARK: Toolbar actions

    @objc private func toolbarBack(_ sender: Any?) { devicePane.handleBack() }
    @objc private func toolbarForward(_ sender: Any?) { devicePane.handleForward() }
    @objc private func toolbarUpload(_ sender: Any?) { devicePane.handleUploadPanel() }
    @objc private func toolbarDownload(_ sender: Any?) { devicePane.handleDownload() }
    @objc private func toolbarDelete(_ sender: Any?) { devicePane.deleteSelected() }
    @objc private func toolbarNewFolder(_ sender: Any?) { devicePane.createNewFolder() }
    @objc private func toolbarRefresh(_ sender: Any?) { devicePane.reload() }
    @objc private func toolbarConnect(_ sender: Any?) { devicePane.handleConnect() }
    @objc private func toolbarUp(_ sender: Any?) { devicePane.handleUp() }

    // MARK: Menu actions (nil-target responder-chain commands)

    @objc func menuConnectDevice(_ sender: Any?) { devicePane.handleConnect() }
    @objc func menuUpload(_ sender: Any?) { devicePane.handleUploadPanel() }
    @objc func menuDownload(_ sender: Any?) { devicePane.handleDownload() }
    @objc func menuChooseDownloadFolder(_ sender: Any?) { devicePane.handleChooseDownloadFolder() }
    @objc func menuNewFolder(_ sender: Any?) { devicePane.createNewFolder() }
    @objc func menuRename(_ sender: Any?) { devicePane.renameSelected() }
    @objc func menuDelete(_ sender: Any?) { devicePane.deleteSelected() }
    @objc func menuGetInfo(_ sender: Any?) { devicePane.handleGetInfo() }
    @objc func menuRefresh(_ sender: Any?) { devicePane.reload() }
    @objc func menuBack(_ sender: Any?) { devicePane.handleBack() }
    @objc func menuForward(_ sender: Any?) { devicePane.handleForward() }
    @objc func menuUp(_ sender: Any?) { devicePane.handleUp() }
    @objc func menuOpenSelection(_ sender: Any?) { devicePane.openSelectedItem() }

    @objc func performFind(_ sender: Any?) { expandSearch() }

    @objc func sortByName(_ sender: Any?) { devicePane.setSort(.name) }
    @objc func sortByDateModified(_ sender: Any?) { devicePane.setSort(.modified) }
    @objc func sortBySize(_ sender: Any?) { devicePane.setSort(.size) }
    @objc func sortByKind(_ sender: Any?) { devicePane.setSort(.kind) }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let selected = devicePane.selectedItems
        switch menuItem.action {
        case #selector(menuUpload(_:)), #selector(menuNewFolder(_:)),
             #selector(menuRefresh(_:)), #selector(performFind(_:)):
            return devicePane.isConnected
        case #selector(menuDownload(_:)), #selector(menuDelete(_:)), #selector(menuGetInfo(_:)):
            return devicePane.isConnected && !selected.isEmpty
        case #selector(menuRename(_:)):
            return devicePane.isConnected && selected.count == 1
        case #selector(menuOpenSelection(_:)):
            return selected.count == 1 && selected[0].isFolder
        case #selector(menuBack(_:)):
            return devicePane.canGoBack
        case #selector(menuForward(_:)):
            return devicePane.canGoForward
        case #selector(menuUp(_:)):
            return devicePane.isConnected && devicePane.currentDevicePath != "/"
        case #selector(sortByName(_:)):
            menuItem.state = devicePane.sortKey == .name ? .on : .off
            return devicePane.isConnected
        case #selector(sortByDateModified(_:)):
            menuItem.state = devicePane.sortKey == .modified ? .on : .off
            return devicePane.isConnected
        case #selector(sortBySize(_:)):
            menuItem.state = devicePane.sortKey == .size ? .on : .off
            return devicePane.isConnected
        case #selector(sortByKind(_:)):
            menuItem.state = devicePane.sortKey == .kind ? .on : .off
            return devicePane.isConnected
        default:
            return true
        }
    }

    // MARK: Finder-style expanding search

    private func expandedSearchView() -> NSView {
        if let searchExpandedView { return searchExpandedView }
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        let field = devicePane.makeSearchField()
        field.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(field)
        // Circular » button at the leading edge (Finder's expanded-search
        // pattern): tapping it collapses search back to the magnifier.
        let cancel = NSButton()
        cancel.image = Controls.symbolImage("chevron.right.2", pointSize: 11,
                                            weight: .semibold, label: "Collapse search")
        cancel.imagePosition = .imageOnly
        cancel.bezelStyle = .circular
        cancel.toolTip = "Collapse search (Esc)"
        cancel.setAccessibilityLabel("Collapse search")
        cancel.target = self
        cancel.action = #selector(collapseSearchTapped)
        cancel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(cancel)
        NSLayoutConstraint.activate([
            cancel.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            cancel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            cancel.widthAnchor.constraint(equalToConstant: 28),
            cancel.heightAnchor.constraint(equalToConstant: 28),
            field.leadingAnchor.constraint(equalTo: cancel.trailingAnchor, constant: 8),
            field.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            field.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            field.heightAnchor.constraint(equalToConstant: 28),
            container.widthAnchor.constraint(equalToConstant: 260),
        ])
        searchExpandedView = container
        return container
    }

    @objc private func expandSearch() {
        guard devicePane.isConnected, let item = searchToolbarItem else { return }
        // Other items stay put: the field simply widens in place
        // (toolbar overflow handles narrow windows). The explicit
        // chevron inside the expanded container is the way back, plus Esc.
        item.view = expandedSearchView()
        item.minSize = NSSize(width: 260, height: 28)
        item.maxSize = NSSize(width: 260, height: 28)
        view.window?.makeFirstResponder(devicePane.makeSearchField())
    }

    @objc private func collapseSearchTapped() {
        collapseSearch()
    }

    private func collapseSearch() {
        devicePane.clearSearchAndCollapse()
        guard let item = searchToolbarItem, item.view != nil else { return }
        // Only touch the item when collapsing an actually-expanded
        // search: assigning view=nil to an image-based item flips
        // it into a broken view-based representation (renders as a
        // disabled AXImage, clicks dead). Replace the spent
        // view-based item with a fresh image-based one instead.
        if let toolbar = view.window?.toolbar,
           let index = toolbar.items.firstIndex(of: item) {
            toolbar.removeItem(at: index)
            toolbar.insertItem(withItemIdentifier: Self.searchItemID, at: index)
        } else {
            item.view = nil
            item.image = Self.searchImage
            item.minSize = NSSize(width: 32, height: 30)
            item.maxSize = NSSize(width: 32, height: 30)
        }
        if let window = view.window, window.firstResponder === devicePane.makeSearchField() {
            window.makeFirstResponder(devicePane.tableView)
        }
    }
}
