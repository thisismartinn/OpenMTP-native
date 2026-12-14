import AppKit
import MTPDomain

/// Main window content: split browser (local left ↔ device right) on top,
/// transfer progress bar at the bottom. Owns the shared
/// `TransferCoordinator` and wires the panes to it.
final class MainViewController: NSViewController, NSToolbarDelegate {
    private let splitController = NSSplitViewController()
    private let localPane = LocalPaneViewController()
    private let devicePane = DevicePaneViewController()
    private let coordinator = TransferCoordinator()

    // Transfer bar
    private let transferTitle = NSTextField(labelWithString: "")
    private let transferDetail = NSTextField(labelWithString: "")
    private let progressIndicator = NSProgressIndicator()
    private let cancelButton = NSButton()
    private let dismissButton = NSButton()
    private var barHeightConstraint: NSLayoutConstraint?
    private var didSetInitialDivider = false

    private static let connectItemID = NSToolbarItem.Identifier("connect")
    private static let refreshItemID = NSToolbarItem.Identifier("refreshAll")

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        // --- Split browser ---
        addChild(splitController)
        addChild(localPane)
        addChild(devicePane)
        let left = NSSplitViewItem(viewController: localPane)
        left.minimumThickness = 300
        let right = NSSplitViewItem(viewController: devicePane)
        right.minimumThickness = 300
        splitController.splitViewItems = [left, right]
        splitController.splitView.dividerStyle = .thin
        let splitView = splitController.view
        splitView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(splitView)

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
            splitView.topAnchor.constraint(equalTo: root.topAnchor),
            splitView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: bar.topAnchor),

            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            height,

            row.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
            row.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])

        wirePanes()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        setInitialDividerIfNeeded()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        setInitialDividerIfNeeded()
    }

    private func setInitialDividerIfNeeded() {
        guard !didSetInitialDivider else { return }
        let split = splitController.splitView
        guard split.bounds.width > 100, split.subviews.count == 2 else { return }
        didSetInitialDivider = true
        split.setPosition(split.bounds.width / 2, ofDividerAt: 0)
    }

    private func wirePanes() {
        coordinator.onStateChange = { [weak self] state in
            self?.applyTransferState(state)
        }

        let enqueue: (TransferRequest) -> Void = { [weak self] request in
            self?.coordinator.enqueue(request)
        }
        localPane.transferEnqueuer = enqueue
        devicePane.transferEnqueuer = enqueue

        localPane.sendToDeviceHandler = { [weak self] urls in
            guard let self, let session = self.devicePane.transferSession else { return false }
            enqueue(TransferRequest(
                kind: .upload,
                label: urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items",
                session: session,
                storageID: self.devicePane.transferStorageID,
                sources: urls.map(\.path),
                destination: self.devicePane.currentDevicePath) { [weak self] success in
                    if success {
                        DispatchQueue.main.async { self?.devicePane.reload() }
                    }
                })
            return true
        }

        localPane.deviceSessionProvider = { [weak self] in
            guard let self, let session = self.devicePane.transferSession else { return nil }
            return (session, self.devicePane.transferStorageID)
        }

        devicePane.localDownloadDirectoryProvider = { [weak self] in
            self?.localPane.currentURL.path ?? NSHomeDirectory()
        }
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
    @objc func toolbarRefreshAll() {
        localPane.reload()
        devicePane.reload()
    }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.connectItemID, Self.refreshItemID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case Self.connectItemID:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Connect Device"
            item.paletteLabel = "Connect Device"
            item.toolTip = "Connect to the Android device (mock unless OPENMTP_USE_REAL_DEVICE=1)"
            item.image = NSImage(systemSymbolName: "iphone", accessibilityDescription: "Connect Device")
            item.target = self
            item.action = #selector(toolbarConnectDevice)
            return item
        case Self.refreshItemID:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Refresh"
            item.paletteLabel = "Refresh"
            item.toolTip = "Refresh both panes"
            item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh")
            item.target = self
            item.action = #selector(toolbarRefreshAll)
            return item
        default:
            return nil
        }
    }
}
