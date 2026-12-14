import AppKit

/// Split window: local disk (left) ↔ Android device (right), plus the
/// window toolbar (Connect / Refresh all).
final class MainViewController: NSSplitViewController, NSToolbarDelegate {
    private let localPane = LocalPaneViewController()
    private let devicePane = DevicePaneViewController()

    private static let connectItemID = NSToolbarItem.Identifier("connect")
    private static let refreshItemID = NSToolbarItem.Identifier("refreshAll")

    override func viewDidLoad() {
        super.viewDidLoad()

        addChild(localPane)
        addChild(devicePane)

        let left = NSSplitViewItem(viewController: localPane)
        left.minimumThickness = 300
        let right = NSSplitViewItem(viewController: devicePane)
        right.minimumThickness = 300
        splitViewItems = [left, right]
        splitView.dividerStyle = .thin
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // Start parked at a 50/50 divider.
        guard splitView.subviews.count == 2 else { return }
        splitView.setPosition(splitView.bounds.width / 2, ofDividerAt: 0)
    }

    // MARK: Toolbar actions

    @objc func toolbarConnectDevice() { devicePane.connect() }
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
