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

    private static let connectItemID = NSToolbarItem.Identifier("connect")
    private static let refreshItemID = NSToolbarItem.Identifier("refreshAll")
    private static let uploadItemID = NSToolbarItem.Identifier("upload")
    private static let downloadItemID = NSToolbarItem.Identifier("download")
    private static let folderItemID = NSToolbarItem.Identifier("downloadFolder")
    private static let upItemID = NSToolbarItem.Identifier("up")
    private static let searchItemID = NSToolbarItem.Identifier("search")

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

        let textStack = NSStackView(views: [transferTitle, transferDetail])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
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
        applyToolbarVisibility(false)
    }

    private func applyToolbarVisibility(_ connected: Bool) {
        guard let toolbar = view.window?.toolbar else { return }
        let actionIDs: Set<NSToolbarItem.Identifier> = [
            Self.upItemID, Self.uploadItemID, Self.downloadItemID,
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
    }

    // MARK: Transfer bar state

    private func applyTransferState(_ state: TransferUIState) {
        transferTitle.stringValue = state.title
        transferTitle.textColor = state.isError ? .systemRed : .labelColor
        transferDetail.stringValue = state.detail
        progressIndicator.doubleValue = Double(state.progressPercent)
        cancelButton.isHidden = !state.canCancel
        dismissButton.isHidden = state.isActive
        barHeightConstraint?.constant = state.isVisible ? 54 : 0
        view.needsLayout = true
    }

    @objc func handleCancelTransfer() { coordinator.cancelActive() }
    @objc func handleDismissTransfer() { coordinator.dismiss() }

    // MARK: Toolbar actions

    @objc func toolbarConnectDevice() { devicePane.connect(force: true) }
    @objc func toolbarRefreshAll() { devicePane.reload() }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // Adjacent items: each action is a fixed-width (44pt) custom
        // view item, so center-to-center spacing is uniform and wide.
        // (System image items + .space/flexibleSpace separators render
        // cramped or uneven in the unified toolbar.) Search trails last.
        [Self.upItemID, Self.uploadItemID, Self.downloadItemID,
         Self.folderItemID, Self.connectItemID, Self.refreshItemID, Self.searchItemID]
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case Self.uploadItemID:
            return devicePane.isConnected
        case Self.downloadItemID:
            return devicePane.isConnected && devicePane.hasSelection
        case Self.upItemID:
            return devicePane.isConnected && devicePane.currentDevicePath != "/"
        default:
            return true
        }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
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
        case Self.upItemID:
            return makeToolbarItem(itemIdentifier, label: "Up",
                                   symbol: "chevron.up",
                                   toolTip: "Up one folder",
                                   target: devicePane, action: #selector(BrowserPaneViewController.handleUp))
        case Self.searchItemID:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Search"
            item.paletteLabel = "Search"
            item.toolTip = "Search in current folder"
            // Center the field vertically in a container: a bare
            // NSSearchField as item.view sits low relative to the
            // icon items' center line.
            let container = NSView()
            container.translatesAutoresizingMaskIntoConstraints = false
            let field = devicePane.makeSearchField()
            field.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(field)
            // 16pt leading inset: separates search from the preceding
            // item by roughly the same edge gap as between icon items
            // (bare adjacent placement looked crowded against Refresh).
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
                field.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                field.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                field.heightAnchor.constraint(equalToConstant: 28),
                container.widthAnchor.constraint(greaterThanOrEqualToConstant: 186),
            ])
            item.view = container
            item.minSize = NSSize(width: 186, height: 28)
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
        // in a 40x28 container gives uniform spacing that system
        // image items + separators don't provide reliably.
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
            container.widthAnchor.constraint(equalToConstant: 40),
            container.heightAnchor.constraint(equalToConstant: 28),
            button.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        item.view = container
        item.minSize = NSSize(width: 40, height: 28)
        item.maxSize = NSSize(width: 40, height: 28)
        return item
    }
}
