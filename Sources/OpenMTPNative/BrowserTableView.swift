import AppKit

/// Table view with Finder's list-view key behaviors: Return renames the
/// selection and Command-Down opens it. Arrow-key navigation, type-select
/// and Command-A are inherited from NSTableView.
final class BrowserTableView: NSTableView {
    var onRename: (() -> Void)?
    var onOpen: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: // Return / keypad Enter
            if !selectedRowIndexes.isEmpty {
                onRename?()
                return
            }
        case 125 where event.modifierFlags.contains(.command): // Command-Down
            if !selectedRowIndexes.isEmpty {
                onOpen?()
                return
            }
        default:
            break
        }
        super.keyDown(with: event)
    }
}
