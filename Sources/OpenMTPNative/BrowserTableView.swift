import AppKit

/// Table view with Finder's list-view keyboard behaviors:
/// - Return / Enter starts inline rename when a single item is selected.
/// - Command-Down opens the selected folder.
/// Arrow-key navigation, type-select, and Command-A remain native.
final class BrowserTableView: NSTableView {
    var onRename: (() -> Void)?
    var onOpen: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 36, 76: // Return / keypad Enter
            if editedRow == -1,
               modifiers.intersection([.command, .option, .control]).isEmpty,
               selectedRowIndexes.count == 1 {
                onRename?()
                return
            }
        case 125 where modifiers.contains(.command): // Command-Down
            if editedRow == -1, selectedRowIndexes.count == 1 {
                onOpen?()
                return
            }
        default:
            break
        }
        super.keyDown(with: event)
    }
}
