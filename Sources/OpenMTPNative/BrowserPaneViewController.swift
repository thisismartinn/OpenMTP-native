import AppKit
import Foundation
import MTPDomain
import UniformTypeIdentifiers

struct PaneItem {
    var name: String
    /// Device: MTP path (e.g. "/DCIM").
    var path: String
    var isFolder: Bool
    var sizeBytes: Int64 = 0
    var modified: Date?

    var sizeText: String {
        isFolder ? "—" : ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    /// Finder's list-view relative dates: "Today at 5:00 PM",
    /// "Yesterday at …", then month/day or full date for older items.
    var modifiedText: String {
        guard let modified else { return "—" }
        let calendar = Calendar.current
        let time = ItemFormatting.time.string(from: modified)
        if calendar.isDateInToday(modified) { return "Today at \(time)" }
        if calendar.isDateInYesterday(modified) { return "Yesterday at \(time)" }
        if calendar.component(.year, from: modified) == calendar.component(.year, from: Date()) {
            return "\(ItemFormatting.monthDay.string(from: modified)) at \(time)"
        }
        return "\(ItemFormatting.mediumDate.string(from: modified)) at \(time)"
    }

    var fullModifiedText: String {
        guard let modified else { return "—" }
        return ItemFormatting.fullDateTime.string(from: modified)
    }

    var kindText: String {
        if isFolder { return "Folder" }
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else {
            return "Document"
        }
        return type.localizedDescription ?? "Document"
    }
}

/// Bottom bar container: paints Finder's slightly-lighter bar
/// background behind the path bar and status line.
private final class BottomBarBackgroundView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBackground()
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.underPageBackgroundColor.cgColor
        }
    }
}

private enum ItemFormatting {
    static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    static let monthDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter
    }()

    static let mediumDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    static let fullDateTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

/// Shared browser chrome: an edge-to-edge list view, a Finder-style path
/// bar/status line at the bottom, drag source/destination plumbing,
/// context menus, sorting and the standard Finder keyboard actions.
class BrowserPaneViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    var items: [PaneItem] = []

    let tableView = BrowserTableView()
    let statusLabel = NSTextField(labelWithString: "")
    private(set) var contentScrollView: NSScrollView?
    /// Small spinner at the trailing end of the status line.
    let busyIndicator = NSProgressIndicator()

    enum SortKey: String { case name, size, modified, kind }
    var sortKey: SortKey = .name
    var sortAscending = true

    /// Set by MainViewController: enqueues a transfer with the shared coordinator.
    var transferEnqueuer: ((TransferRequest) -> Void)?

    private var statusResetWorkItem: DispatchWorkItem?

    // MARK: Subclass hooks

    func makeBottomBarAccessoryView() -> NSView? { nil }
    func reload() {}
    func openItem(_ item: PaneItem) {}
    func selectionChanged() {}
    func createNewFolder() {}
    func renameSelected() {}
    func deleteSelected() {}
    func copySelected() {}
    func pasteStaged() {}
    func pasteboardWriter(for item: PaneItem) -> NSPasteboardWriting? { nil }
    func canAcceptDrop(_ info: NSDraggingInfo, on item: PaneItem?) -> Bool { false }
    func performDrop(_ info: NSDraggingInfo, on item: PaneItem?) -> Bool { false }
    func makeContextMenu() -> NSMenu? { nil }
    func makeBackgroundContextMenu() -> NSMenu? { nil }

    override func loadView() {
        let root = NSView()
        view = root

        configureTable()
        tableView.onRename = { [weak self] in self?.renameSelected() }
        tableView.onOpen = { [weak self] in self?.openSelectedItem() }
        tableView.registerForDraggedTypes([.fileURL])

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        // Finder's list view never scrolls sideways; the name column
        // absorbs window resizing instead.
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        contentScrollView = scroll
        root.addSubview(scroll)

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(separator)

        // Path bar + status line share one bar background (Finder's
        // bottom bar is a shade lighter than the list area).
        let bottomBar = BottomBarBackgroundView()
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bottomBar)

        let bottomStack = NSStackView()
        bottomStack.orientation = .vertical
        bottomStack.alignment = .centerX
        bottomStack.spacing = 2
        bottomStack.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(bottomStack)

        if let accessory = makeBottomBarAccessoryView() {
            accessory.translatesAutoresizingMaskIntoConstraints = false
            bottomStack.addArrangedSubview(accessory)
            accessory.widthAnchor.constraint(equalTo: bottomStack.widthAnchor).isActive = true
            accessory.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }

        statusLabel.font = .preferredFont(forTextStyle: .caption1)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .center
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        bottomStack.addArrangedSubview(statusLabel)
        statusLabel.widthAnchor.constraint(lessThanOrEqualTo: bottomStack.widthAnchor, constant: -20).isActive = true

        busyIndicator.style = .spinning
        busyIndicator.controlSize = .small
        busyIndicator.isHidden = true
        busyIndicator.setAccessibilityLabel("Loading")
        busyIndicator.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(busyIndicator)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: separator.topAnchor),

            separator.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),
            separator.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            bottomBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            bottomStack.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            bottomStack.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
            bottomStack.topAnchor.constraint(equalTo: bottomBar.topAnchor, constant: 2),
            bottomStack.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor, constant: -4),

            busyIndicator.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            busyIndicator.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor),
            busyIndicator.widthAnchor.constraint(equalToConstant: 14),
            busyIndicator.heightAnchor.constraint(equalToConstant: 14),
        ])
    }

    private func configureTable() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleDoubleClick)
        tableView.style = .fullWidth
        tableView.font = .preferredFont(forTextStyle: .body)
        tableView.rowHeight = 20
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.allowsMultipleSelection = true
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        // Finder behavior: extra width goes to the Name column; all
        // columns can still be resized manually.
        tableView.columnAutoresizingStyle = .reverseSequentialColumnAutoresizingStyle
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)
        tableView.setDraggingSourceOperationMask(.copy, forLocal: true)
        tableView.autosaveName = "OpenMTPNative.DeviceBrowser"
        tableView.autosaveTableColumns = true
        tableView.sortDescriptors = [NSSortDescriptor(key: SortKey.name.rawValue, ascending: true)]

        func column(_ id: SortKey, _ title: String, _ width: CGFloat,
                    resizesWithWindow: Bool) {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id.rawValue))
            column.title = title
            column.width = width
            column.minWidth = 60
            column.sortDescriptorPrototype = NSSortDescriptor(key: id.rawValue, ascending: true)
            column.resizingMask = resizesWithWindow
                ? [.autoresizingMask, .userResizingMask]
                : [.userResizingMask]
            tableView.addTableColumn(column)
        }
        column(.name, "Name", 320, resizesWithWindow: true)
        column(.modified, "Date Modified", 150, resizesWithWindow: false)
        column(.size, "Size", 90, resizesWithWindow: false)
        column(.kind, "Kind", 110, resizesWithWindow: false)
        // Finder's header is a quiet secondary caption, not a bold
        // white label. Set the attributed string too: the full-width
        // table style draws the header from it and largely ignores
        // headerCell.font/textColor on its own.
        let headerFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        for column in tableView.tableColumns {
            column.headerCell.font = headerFont
            column.headerCell.textColor = .secondaryLabelColor
            column.headerCell.attributedStringValue = NSAttributedString(
                string: column.title,
                attributes: [.font: headerFont, .foregroundColor: NSColor.secondaryLabelColor])
        }
        tableView.sortDescriptors = [NSSortDescriptor(key: SortKey.name.rawValue, ascending: true)]
    }

    // MARK: Table state helpers

    var selectedItems: [PaneItem] {
        tableView.selectedRowIndexes.compactMap { $0 < items.count ? items[$0] : nil }
    }

    func refreshTable(status: String? = nil) {
        let selectedPaths = Set(selectedItems.map(\.path))
        tableView.reloadData()
        restoreSelection(selectedPaths)
        if let status {
            showStatus(status)
        } else {
            refreshStatus()
        }
        selectionChanged()
    }

    func defaultStatusText() -> String {
        let selected = tableView.selectedRowIndexes.count
        var text = "\(items.count) item\(items.count == 1 ? "" : "s")"
        if selected > 0 { text += ", \(selected) selected" }
        return text
    }

    func refreshStatus() {
        statusResetWorkItem?.cancel()
        statusResetWorkItem = nil
        statusLabel.stringValue = defaultStatusText()
        statusLabel.textColor = .secondaryLabelColor
    }

    /// Shows a transient status message (errors stay until the next
    /// selection/refresh so they cannot be missed).
    func showStatus(_ text: String, isError: Bool = false) {
        statusResetWorkItem?.cancel()
        statusResetWorkItem = nil
        statusLabel.stringValue = text
        statusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
        guard !isError else { return }
        let work = DispatchWorkItem { [weak self] in self?.refreshStatus() }
        statusResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let descriptor = tableView.sortDescriptors.first,
              let key = descriptor.key, let sortKey = SortKey(rawValue: key) else { return }
        self.sortKey = sortKey
        self.sortAscending = descriptor.ascending
        resortItems()
    }

    func setSort(_ key: SortKey, ascending: Bool? = nil) {
        if let ascending {
            sortAscending = ascending
        } else if sortKey == key {
            sortAscending.toggle()
        } else {
            sortAscending = true
        }
        sortKey = key
        let descriptor = NSSortDescriptor(key: key.rawValue, ascending: sortAscending)
        tableView.sortDescriptors = [descriptor]
        resortItems()
    }

    /// Re-applies the current sort to `items`. Subclasses with an
    /// unfiltered backing list override to re-filter after sorting.
    func resortItems() {
        items = applySort(items)
        refreshTable()
    }

    func applySort(_ items: [PaneItem]) -> [PaneItem] {
        sortedFoldersFirst(items, key: sortKey, ascending: sortAscending)
    }

    func sortedFoldersFirst(_ items: [PaneItem], key: SortKey = .name,
                            ascending: Bool = true) -> [PaneItem] {
        items.sorted {
            if $0.isFolder != $1.isFolder { return $0.isFolder }
            var cmp: ComparisonResult
            switch key {            case .name:
                cmp = $0.name.localizedStandardCompare($1.name)
            case .size:
                cmp = $0.sizeBytes < $1.sizeBytes ? .orderedAscending
                    : ($0.sizeBytes > $1.sizeBytes ? .orderedDescending : .orderedSame)
            case .modified:
                let lhs = $0.modified ?? .distantPast
                let rhs = $1.modified ?? .distantPast
                cmp = lhs.compare(rhs)
            case .kind:
                cmp = $0.kindText.localizedStandardCompare($1.kindText)
            }
            if cmp == .orderedSame && key != .name {
                cmp = $0.name.localizedStandardCompare($1.name)
            }
            return ascending ? cmp == .orderedAscending : cmp == .orderedDescending
        }
    }

    func restoreSelection(_ paths: Set<String>) {
        guard !paths.isEmpty else { return }
        let indexes = IndexSet(items.enumerated().compactMap {
            paths.contains($0.element.path) ? $0.offset : nil
        })
        tableView.selectRowIndexes(indexes, byExtendingSelection: false)
    }

    func selectItem(atPath path: String) {
        guard let index = items.firstIndex(where: { $0.path == path }) else { return }
        tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        tableView.scrollRowToVisible(index)
    }

    func scrollToTop() {
        guard let scroll = contentScrollView else { return }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    @objc func handleUp() {}
    @objc func handleRefresh() { reload() }

    @objc func handleDoubleClick() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0, row < items.count else { return }
        openItem(items[row])
    }

    func openSelectedItem() {
        guard selectedItems.count == 1, let item = selectedItems.first, item.isFolder else { return }
        openItem(item)
    }

    // MARK: Keyboard shortcuts (dispatched via main-menu key equivalents
    // and BrowserTableView; the pane whose table is first responder
    // receives them first)

    @objc func keyNewFolder(_ sender: Any?) { createNewFolder() }
    @objc func keyRename(_ sender: Any?) { renameSelected() }
    @objc func keyDelete(_ sender: Any?) { deleteSelected() }
    @objc func keyRefreshPanel(_ sender: Any?) { reload() }
    @objc func keyOpenSelection(_ sender: Any?) { openSelectedItem() }

    /// Standard Edit menu actions: while a text field is being edited its
    /// field editor handles copy:/paste: first; otherwise these copy the
    /// file selection or upload the clipboard's local files.
    @objc func copy(_ sender: Any?) { copySelected() }
    @objc func paste(_ sender: Any?) { pasteStaged() }

    // MARK: Dialogs

    func promptForText(title: String, message: String, initial: String,
                       selectBaseName: Bool = false) async -> String? {
        guard let window = view.window else { return nil }
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(string: initial)
        field.widthAnchor.constraint(equalToConstant: 280).isActive = true
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { response in
                guard response == .alertFirstButtonReturn else {
                    continuation.resume(returning: nil)
                    return
                }
                let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: value.isEmpty ? nil : value)
            }
            DispatchQueue.main.async {
                field.selectText(nil)
                guard selectBaseName, let editor = field.currentEditor() else { return }
                let base = (initial as NSString).deletingPathExtension
                if !base.isEmpty, base != initial {
                    editor.selectedRange = NSRange(location: 0, length: (base as NSString).length)
                }
            }
        }
    }

    func confirmAction(title: String, message: String,
                       confirmTitle: String = "Delete") async -> Bool {
        guard let window = view.window else { return false }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: "Cancel")
        return await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { response in
                continuation.resume(returning: response == .alertFirstButtonReturn)
            }
        }
    }

    func showError(_ message: String) async {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Something went wrong"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window = view.window, window.attachedSheet == nil {
            await withCheckedContinuation { continuation in
                alert.beginSheetModal(for: window) { _ in continuation.resume() }
            }
        } else {
            alert.runModal()
        }
    }

    func menuItem(_ title: String, action: Selector, symbol: String? = nil,
                  enabled: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        if let symbol { item.image = Controls.menuImage(symbol) }
        return item
    }

    // MARK: Dragging helpers

    func draggedFileURLs(_ info: NSDraggingInfo) -> [URL] {
        let pasteboard = info.draggingPasteboard
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [NSPasteboard.ReadingOptionKey.urlReadingFileURLsOnly: true]) as? [URL] {
            return urls
        }
        return []
    }

    // MARK: NSTableViewDataSource (drag source)

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row >= 0, row < items.count else { return nil }
        return pasteboardWriter(for: items[row])
    }

    // MARK: NSTableViewDelegate

    func tableViewSelectionDidChange(_ notification: Notification) {
        refreshStatus()
        selectionChanged()
    }

    func tableView(_ tableView: NSTableView, menuFor event: NSEvent) -> NSMenu? {
        let point = tableView.convert(event.locationInWindow, from: nil)
        let row = tableView.row(at: point)
        guard row >= 0, row < items.count else {
            return makeBackgroundContextMenu()
        }
        if !tableView.selectedRowIndexes.contains(row) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return makeContextMenu()
    }

    // MARK: Dragging destination (subclass decides via hooks)

    func tableView(_ tableView: NSTableView, validateDrop proposedInfo: NSDraggingInfo,
                   proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        let target: PaneItem? = (row >= 0 && row < items.count && items[row].isFolder) ? items[row] : nil
        if target != nil {
            tableView.setDropRow(row, dropOperation: .on)
        }
        return canAcceptDrop(proposedInfo, on: target) ? .copy : []
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo,
                   row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        let target: PaneItem? = (row >= 0 && row < items.count && items[row].isFolder) ? items[row] : nil
        return performDrop(info, on: target)
    }

    // MARK: View-based cells (reused — large camera folders are common)

    private static let nameCellID = NSUserInterfaceItemIdentifier("NameCell")
    private static let modifiedCellID = NSUserInterfaceItemIdentifier("ModifiedCell")
    private static let sizeCellID = NSUserInterfaceItemIdentifier("SizeCell")
    private static let kindCellID = NSUserInterfaceItemIdentifier("KindCell")

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < items.count, let tableColumn else { return nil }
        let item = items[row]
        switch tableColumn.identifier.rawValue {
        case SortKey.name.rawValue:
            let cell = nameCell(in: tableView)
            cell.textField?.stringValue = item.name
            cell.textField?.toolTip = item.name
            cell.imageView?.image = FileIconProvider.shared.icon(for: item)
            return cell
        case SortKey.modified.rawValue:
            let cell = textCell(in: tableView, identifier: Self.modifiedCellID, alignment: .left)
            cell.textField?.stringValue = item.modifiedText
            cell.textField?.toolTip = item.fullModifiedText
            return cell
        case SortKey.size.rawValue:
            let cell = textCell(in: tableView, identifier: Self.sizeCellID, alignment: .right)
            cell.textField?.stringValue = item.sizeText
            cell.textField?.toolTip = nil
            return cell
        case SortKey.kind.rawValue:
            let cell = textCell(in: tableView, identifier: Self.kindCellID, alignment: .left)
            cell.textField?.stringValue = item.kindText
            cell.textField?.toolTip = nil
            return cell
        default:
            return nil
        }
    }

    private func nameCell(in tableView: NSTableView) -> NSTableCellView {
        if let cell = tableView.makeView(withIdentifier: Self.nameCellID, owner: self) as? NSTableCellView {
            return cell
        }
        let cell = NSTableCellView()
        cell.identifier = Self.nameCellID

        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyDown
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)

        let label = NSTextField(labelWithString: "")
        label.font = .preferredFont(forTextStyle: .body)
        label.lineBreakMode = .byTruncatingMiddle
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(icon)
        cell.addSubview(label)
        cell.imageView = icon
        cell.textField = label
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    private func textCell(in tableView: NSTableView, identifier: NSUserInterfaceItemIdentifier,
                          alignment: NSTextAlignment) -> NSTableCellView {
        if let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            return cell
        }
        let cell = NSTableCellView()
        cell.identifier = identifier
        let label = NSTextField(labelWithString: "")
        label.font = .preferredFont(forTextStyle: .body)
        label.alignment = alignment
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}
