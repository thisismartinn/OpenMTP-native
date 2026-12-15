import AppKit
import MTPDomain

/// Main window content: one device browser pane on top, transfer progress
/// bar at the bottom. (The local-disk pane was removed for simplicity —
/// uploads use a file picker or Finder drag-and-drop, downloads land in
/// a chosen folder; see DevicePaneViewController.)
final class MainViewController: NSViewController, NSToolbarDelegate {
    private let devicePane = DevicePaneViewController()
    private let coordinator = TransferCoordinator()

    // Transfer bar
    private let transferTitle = NSTextField(labelWithString: "")
    private let transferDetail = NSTextField(labelWithString: "")
    private let progressIndicator = NSProgressIndicator()
    private let cancelButton = NSButton()
    private let dismissButton = NSButton()
    private var barHeightConstraint: NSLayoutConstraint?
    private var searchToolbarItem: NSToolbarItem?
    private var deviceTitleLabel: NSTextField?
    private var searchCollapsedView: NSView?
    private var searchExpandedView: NSView?

    private static let connectItemID = NSToolbarItem.Identifier("connect")
    private static let refreshItemID = NSToolbarItem.Identifier("refreshAll")
    private static let uploadItemID = NSToolbarItem.Identifier("upload")
    private static let downloadItemID = NSToolbarItem.Identifier("download")
    private static let folderItemID = NSToolbarItem.Identifier("downloadFolder")
    private static let upItemID = NSToolbarItem.Identifier("up")
    private static let searchItemID = NSToolbarItem.Identifier("search")
    private static let deleteItemID = NSToolbarItem.Identifier("delete")
    private static let backItemID = NSToolbarItem.Identifier("back")
    private static let forwardItemID = NSToolbarItem.Identifier("forward")
    private static let titleItemID = NSToolbarItem.Identifier("deviceTitle")

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        // --- Device browser (full width) ---
        addChild(devicePane)
        let paneView = devicePane.view
        paneView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(paneView)

        // --- Transfer bar ---
        let bar = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        root.addSubview(bar)

        transferTitle.font = .boldSystemFont(ofSize: 12)
        transferTitle.lineBreakMode = .byTruncatingTail
        transferTitle.translatesAutoresizingMaskIntoConstraints = false
        transferDetail.font = .systemFont(ofSize: 11)
        transferDetail.textColor = .secondaryLabelColor
        transferDetail.lineBreakMode = .byTruncatingTail
        transferDetail.translatesAutoresizingMaskIntoConstraints = false

        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 100
        progressIndicator.controlSize = .small

        BrowserPaneViewController.configureIconButton(
            cancelButton, symbol: "xmark", toolTip: "Cancel transfer")
        cancelButton.target = self
        cancelButton.action = #selector(handleCancelTransfer)
        BrowserPaneViewController.configureIconButton(
            dismissButton, symbol: "xmark", toolTip: "Hide transfer bar")
        dismissButton.target = self
        dismissButton.action = #selector(handleDismissTransfer)

        // Single-row compact bar: title + detail on one line.
        let textStack = NSStackView(views: [transferTitle, transferDetail])
        textStack.orientation = .horizontal
        textStack.alignment = .centerY
        textStack.spacing = 8
        transferTitle.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        transferDetail.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [textStack, progressIndicator, cancelButton, dismissButton])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(row)

        progressIndicator.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true

        let height = bar.heightAnchor.constraint(equalToConstant: 0)
        barHeightConstraint = height
        NSLayoutConstraint.activate([
            paneView.topAnchor.constraint(equalTo: root.topAnchor),
            paneView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            paneView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            paneView.bottomAnchor.constraint(equalTo: bar.topAnchor),

            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            height,

            row.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
            row.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])

        coordinator.onStateChange = { [weak self] state in
            self?.applyTransferState(state)
        }
        devicePane.transferEnqueuer = { [weak self] request in
            self?.coordinator.enqueue(request)
        }
        // Toolbar actions only make sense while a device is connected;
        // hide them (not just disable) in the disconnected empty state.
        devicePane.onConnectionStateChanged = { [weak self] connected in
            self?.applyToolbarVisibility(connected)
        }
        devicePane.onSearchEscape = { [weak self] in
            self?.collapseSearch()
        }
        devicePane.onPathChanged = { [weak self] in
            self?.updateNavigationVisibility()
        }
        devicePane.onWindowTitleChanged = { [weak self] title in
            self?.deviceTitleLabel?.stringValue = title
        }
        applyToolbarVisibility(false)
    }

    private func applyToolbarVisibility(_ connected: Bool) {
        guard let toolbar = view.window?.toolbar else { return }
        // Back/Forward are managed separately below (leading edge);
        // excluding them here preserves their initial leading placement.
        let actionIDs: Set<NSToolbarItem.Identifier> = [
            Self.upItemID, Self.uploadItemID, Self.downloadItemID, Self.deleteItemID,
            Self.folderItemID, Self.connectItemID, Self.refreshItemID, Self.searchItemID,
        ]
        // NSToolbarItem.isVisible is read-only; visibility is managed by
        // inserting/removing items. Rebuild the action group in order.
        // (Index-based removal: removeItem(identifier:) is macOS 15+.)
        var index = 0
        while index < toolbar.items.count {
            if actionIDs.contains(toolbar.items[index].itemIdentifier) {
                toolbar.removeItem(at: index)
            } else {
                index += 1
            }
        }
        if connected {
            var position = toolbar.items.count
            for id in toolbarDefaultItemIdentifiers(toolbar) where actionIDs.contains(id) {
                toolbar.insertItem(withItemIdentifier: id, at: position)
                position += 1
            }
        }
        toolbar.validateVisibleItems()
        updateNavigationVisibility()
    }

    /// Back/Forward sit at the leading edge (indices 0/1, like Finder's
    /// pill before the title) and appear only when usable: Back when
    /// history exists behind, Forward when ahead. Managed separately
    /// from the trailing action rebuild above so their leading
    /// placement survives connect/disconnect cycles.
    private func updateNavigationVisibility() {
        guard let toolbar = view.window?.toolbar else { return }
        func removeItem(_ id: NSToolbarItem.Identifier) {
            var index = 0
            while index < toolbar.items.count {
                if toolbar.items[index].itemIdentifier == id {
                    toolbar.removeItem(at: index)
                } else {
                    index += 1
                }
            }
        }
        removeItem(Self.backItemID)
        removeItem(Self.forwardItemID)
        if devicePane.isConnected {
            if devicePane.canGoForward {
                toolbar.insertItem(withItemIdentifier: Self.forwardItemID, at: 0)
            }
            if devicePane.canGoBack {
                toolbar.insertItem(withItemIdentifier: Self.backItemID, at: 0)
            }
        }
        toolbar.validateVisibleItems()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        updateNavigationVisibility()
    }

    // MARK: Transfer bar state

    private var transferDismissToken = 0

    private func applyTransferState(_ state: TransferUIState) {
        transferDismissToken += 1
        let token = transferDismissToken
        transferTitle.stringValue = state.title
        transferTitle.textColor = state.isError ? .systemRed : .labelColor
        transferDetail.stringValue = state.detail
        progressIndicator.doubleValue = Double(state.progressPercent)
        cancelButton.isHidden = !state.canCancel
        dismissButton.isHidden = state.isActive
        barHeightConstraint?.constant = state.isVisible ? 36 : 0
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

    @objc func handleCancelTransfer() { coordinator.cancelActive() }
    @objc func handleDismissTransfer() { coordinator.dismiss() }

    // MARK: Toolbar actions

    @objc func toolbarConnectDevice() { devicePane.connect(force: true) }
    @objc func toolbarRefreshAll() { devicePane.reload() }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // Adjacent items: each action is a fixed-width (40pt) custom
        // view item, so center-to-center spacing is uniform and wide.
        // Back leads (shown only when there is history to go back to);
        // Upload/Download/Delete/Search trail. Folder/Connect/Refresh
        // live in the File menu / customization palette.
        [Self.backItemID, Self.forwardItemID, Self.titleItemID, .flexibleSpace, Self.uploadItemID, Self.downloadItemID,
         Self.deleteItemID, Self.searchItemID]
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if item.itemIdentifier == Self.backItemID { return devicePane.canGoBack }
        if item.itemIdentifier == Self.forwardItemID { return devicePane.canGoForward }
        switch item.itemIdentifier {
        case Self.uploadItemID:
            return devicePane.isConnected
        case Self.downloadItemID, Self.deleteItemID:
            return devicePane.isConnected && devicePane.hasSelection
        case Self.upItemID:
            return devicePane.isConnected && devicePane.currentDevicePath != "/"
        default:
            return true
        }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // Customization palette includes the menu-only actions too.
        toolbarDefaultItemIdentifiers(toolbar) + [Self.folderItemID, Self.connectItemID, Self.refreshItemID, Self.upItemID]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case Self.connectItemID:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            return makeToolbarItem(itemIdentifier, label: "Connect Device",
                                   symbol: "iphone",
                                   toolTip: "Connect to the Android device (mock only if OPENMTP_USE_MOCK_DEVICE=1)",
                                   target: self, action: #selector(toolbarConnectDevice))
        case Self.refreshItemID:
            return makeToolbarItem(itemIdentifier, label: "Refresh",
                                   symbol: "arrow.clockwise",
                                   toolTip: "Refresh the device pane",
                                   target: self, action: #selector(toolbarRefreshAll))
        case Self.uploadItemID:
            return makeToolbarItem(itemIdentifier, label: "Upload",
                                   symbol: "square.and.arrow.up",
                                   toolTip: "Upload files from this Mac…",
                                   target: devicePane, action: #selector(DevicePaneViewController.handleUploadPanel))
        case Self.downloadItemID:
            return makeToolbarItem(itemIdentifier, label: "Download",
                                   symbol: "square.and.arrow.down",
                                   toolTip: "Download selection to this Mac",
                                   target: devicePane, action: #selector(DevicePaneViewController.handleDownload))
        case Self.folderItemID:
            return makeToolbarItem(itemIdentifier, label: "Download Folder",
                                   symbol: "folder",
                                   toolTip: "Choose Download Folder…",
                                   target: devicePane, action: #selector(DevicePaneViewController.handleChooseDownloadFolder))
        case Self.deleteItemID:
            return makeToolbarItem(itemIdentifier, label: "Delete",
                                   symbol: "trash",
                                   toolTip: "Delete selected items",
                                   target: devicePane, action: #selector(BrowserPaneViewController.keyDelete(_:)))
        case Self.backItemID:
            return makeToolbarItem(itemIdentifier, label: "Back",
                                   symbol: "chevron.left",
                                   toolTip: "Back",
                                   target: devicePane, action: #selector(DevicePaneViewController.handleBack))
        case Self.titleItemID:
            // Device name as a toolbar label (window title text itself
            // is hidden; the trait ordering places this right after
            // Back/Forward at the leading edge, Finder-style).
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Device"
            item.paletteLabel = "Device"
            let label = NSTextField(labelWithString: deviceTitleLabel?.stringValue ?? "Android Device")
            label.font = .preferredFont(forTextStyle: .headline)
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            deviceTitleLabel = label
            item.view = label
            return item
        case Self.forwardItemID:
            return makeToolbarItem(itemIdentifier, label: "Forward",
                                   symbol: "chevron.right",
                                   toolTip: "Forward",
                                   target: devicePane, action: #selector(DevicePaneViewController.handleForward))
        case Self.upItemID:
            return makeToolbarItem(itemIdentifier, label: "Up",
                                   symbol: "chevron.up",
                                   toolTip: "Up one folder",
                                   target: devicePane, action: #selector(BrowserPaneViewController.handleUp))
        case Self.searchItemID:
            // Finder-style: a magnifier button that expands into a full
            // search field when clicked (Esc collapses it again).
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Search"
            item.paletteLabel = "Search"
            item.toolTip = "Search in current folder"
            searchToolbarItem = item
            item.view = collapsedSearchView()
            item.minSize = NSSize(width: 34, height: 28)
            item.maxSize = NSSize(width: 34, height: 28)
            return item
        case .space:
            return NSToolbarItem(itemIdentifier: itemIdentifier)
        default:
            return nil
        }
    }

    private static func toolbarSymbol(_ name: String, _ label: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
    }

    private func makeToolbarItem(_ identifier: NSToolbarItem.Identifier, label: String,
                                 symbol: String, toolTip: String,
                                 target: AnyObject?, action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = label
        item.paletteLabel = label
        item.toolTip = toolTip
        // Fixed-width custom view: a borderless symbol button centered
        // in a 34x28 container gives uniform, Finder-tight spacing
        // that system image items + separators don't provide reliably.
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        let button = NSButton()
        button.image = Self.toolbarSymbol(symbol, label)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.toolTip = toolTip
        button.setAccessibilityLabel(label)
        button.target = target
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(button)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 34),
            container.heightAnchor.constraint(equalToConstant: 28),
            button.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        item.view = container
        item.minSize = NSSize(width: 34, height: 28)
        item.maxSize = NSSize(width: 34, height: 28)
        return item
    }

    // MARK: Finder-style expanding search

    private func collapsedSearchView() -> NSView {
        if let searchCollapsedView { return searchCollapsedView }
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        let button = NSButton()
        button.image = Self.toolbarSymbol("magnifyingglass", "Search")
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.toolTip = "Search in current folder"
        button.setAccessibilityLabel("Search")
        button.target = self
        button.action = #selector(expandSearch)
        button.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(button)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 34),
            container.heightAnchor.constraint(equalToConstant: 28),
            button.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        searchCollapsedView = container
        return container
    }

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
        cancel.image = NSImage(systemSymbolName: "chevron.right.2", accessibilityDescription: "Collapse search")?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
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
        guard let item = searchToolbarItem else { return }
        // Other items stay put: the field simply widens in place
        // (toolbar overflow handles narrow windows). The explicit
        // ✕ inside the expanded container is the way back, plus Esc.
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
        guard let item = searchToolbarItem else { return }
        item.view = collapsedSearchView()
        item.minSize = NSSize(width: 34, height: 28)
        item.maxSize = NSSize(width: 34, height: 28)
        view.window?.makeFirstResponder(devicePane.tableView)
    }
}
