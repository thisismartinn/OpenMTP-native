import AppKit
import Foundation
import MTPDomain

struct PaneItem {
    var name: String
    /// Device: MTP path (e.g. "/DCIM").
    var path: String
    var isFolder: Bool
    var sizeText: String
    var modifiedText: String
    /// Sortable values (display strings above are for the UI only).
    var sizeBytes: Int64 = 0
    var modified: Date?
}

/// Shared chrome for both panes: header row (title + subclass controls +
/// Up/Refresh), a path field, a view-based table (icon/name, size,
/// modified), and a status line. Also owns drag source/destination
/// plumbing, context menus and ⌘-key dispatch; subclasses override the
/// `open` hooks.
class BrowserPaneViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    var items: [PaneItem] = []

    let tableView = NSTableView()
    let titleLabel = NSTextField(labelWithString: "")
    let pathField = NSTextField()
    let statusLabel = NSTextField(labelWithString: "")
    private(set) var contentScrollView: NSScrollView?
    /// Busy spinner overlaid at the path row's trailing edge. Kept out
    /// of the header stack so navigation (busy on/off) never changes
    /// header height and flashes the layout.
    let busyIndicator = NSProgressIndicator()
    private var headerHeightConstraint: NSLayoutConstraint?

    /// Collapses the header row to zero height when it has nothing to
    /// show (all of title/spinner/storage hidden while disconnected).
    func updateHeaderVisibility(showingContent: Bool) {
        headerHeightConstraint?.constant = showingContent ? 28 : 0
    }

    enum SortKey: String { case name, size, modified }
    var sortKey: SortKey = .name
    var sortAscending = true

    /// Set by MainViewController: enqueues a transfer with the shared coordinator.
    var transferEnqueuer: ((TransferRequest) -> Void)?

    /// Turns a button into a macOS-style icon-only toolbar button
    /// (SF Symbol + tooltip), falling back to a text label if the
    /// symbol is unavailable on this OS version.
    static func configureIconButton(_ button: NSButton, symbol: String, toolTip: String) {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(config)
        button.imagePosition = .imageOnly
        button.bezelStyle = .toolbar
        button.toolTip = toolTip
        // Icon-only controls need an explicit VoiceOver label
        // (accessibility.md › VoiceOver / label elements appropriately).
        button.setAccessibilityLabel(toolTip)
        if button.image == nil { button.title = toolTip }
    }

    // MARK: Subclass hooks

    func makeExtraHeaderViews() -> [NSView] { [] }
    func paneTitle() -> String { "" }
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

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        // Preferred text styles so text scales with the system setting
        // (accessibility.md › Support larger text sizes).
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.stringValue = paneTitle()
        // The window title already shows the device name (Finder-style);
        // a pane title would just duplicate it. Keep it hidden always.
        titleLabel.isHidden = true

        // Frequent actions live in the window toolbar (borderless system
        // items, toolbars.md › Actions/Desktop), not as boxed buttons here.
        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 10
        header.alignment = .centerY
        header.translatesAutoresizingMaskIntoConstraints = false
        // titleLabel is deliberately not added: the window title already
        // names the device, and an all-hidden stack needs the explicit
        // height below to anchor the path field/scroll view correctly.
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        header.addView(spacer, in: .center)
        for extra in makeExtraHeaderViews() { header.addView(extra, in: .trailing) }
        root.addSubview(header)

        pathField.font = .preferredFont(forTextStyle: .callout)
        pathField.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(pathField)

        busyIndicator.style = .spinning
        busyIndicator.controlSize = .small
        busyIndicator.isHidden = true
        busyIndicator.setAccessibilityLabel("Loading")
        busyIndicator.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(busyIndicator)

        configureTable()
        tableView.registerForDraggedTypes([.fileURL])

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        contentScrollView = scroll
        root.addSubview(scroll)

        statusLabel.font = .preferredFont(forTextStyle: .caption1)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(statusLabel)

        let headerHeight = header.heightAnchor.constraint(equalToConstant: 28)
        headerHeightConstraint = headerHeight
        NSLayoutConstraint.activate([
            headerHeight,
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),

            pathField.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            pathField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            pathField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),

            busyIndicator.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            busyIndicator.centerYAnchor.constraint(equalTo: pathField.centerYAnchor),
            busyIndicator.widthAnchor.constraint(equalToConstant: 16),
            busyIndicator.heightAnchor.constraint(equalToConstant: 16),

            scroll.topAnchor.constraint(equalTo: pathField.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            scroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -6),

            statusLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            statusLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
    }

    private func configureTable() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleDoubleClick)
        let bodyFont = NSFont.preferredFont(forTextStyle: .body)
        tableView.font = bodyFont
        tableView.rowHeight = max(22, bodyFont.boundingRectForFont.height + 6)
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)
        tableView.setDraggingSourceOperationMask(.copy, forLocal: true)

        func column(_ id: String, _ title: String, _ width: CGFloat) {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = width
            // Click-to-sort (lists-and-tables.md › Desktop).
            c.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            tableView.addTableColumn(c)
        }
        // Column widths are set manually in viewDidLayout (system
        // autoresizing styles misbehave with our programmatic layout).
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        column("name", "Name", 240)
        column("size", "Size", 95)
        column("modified", "Modified", 150)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutColumns()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        layoutColumns()
    }

    private func layoutColumns() {
        guard tableView.tableColumns.count == 3 else { return }
        // Visible width = clip view bounds. (tableView.bounds.width is the
        // total column content width and would feedback-loop the math.)
        let visibleWidth = tableView.enclosingScrollView?.contentView.bounds.width
            ?? tableView.superview?.bounds.width
            ?? tableView.bounds.width
        let available = visibleWidth - 16 // vertical scroller allowance
        guard available > 200 else { return }
        let nameWidth = max(140, available - 95 - 150)
        if abs(tableView.tableColumns[0].width - nameWidth) > 1 {
            tableView.tableColumns[0].width = nameWidth
        }
        if ProcessInfo.processInfo.environment["OPENMTP_DEBUG"] == "1" {
            FileHandle.standardError.write(Data(
                "[OpenMTPNative/layout] \(paneTitle()) visible=\(Int(visibleWidth)) name=\(Int(nameWidth))\n".utf8))
        }
    }

    // MARK: Table state helpers

    var selectedItems: [PaneItem] {
        tableView.selectedRowIndexes.compactMap { $0 < items.count ? items[$0] : nil }
    }

    func refreshTable(status: String? = nil) {
        tableView.reloadData()
        layoutColumns()
        // Normal refresh text is never an error: always reset color
        // (a previous showStatus(isError: true) used to stick red).
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = status ?? defaultStatusText()
        selectionChanged()
    }

    func defaultStatusText() -> String {
        let selected = tableView.selectedRowIndexes.count
        var text = "\(items.count) item\(items.count == 1 ? "" : "s")"
        if selected > 0 { text += ", \(selected) selected" }
        return text
    }

    func tableView(_ tableView: NSTableView, sortDescriptorDidChange newDescriptors: [NSSortDescriptor]) {
        guard let descriptor = newDescriptors.first, let key = descriptor.key,
              let sortKey = SortKey(rawValue: key) else { return }
        self.sortKey = sortKey
        self.sortAscending = descriptor.ascending
        resortItems()
    }

    /// Re-applies the current sort to `items`. Subclasses with an
    /// unfiltered backing list override to re-filter after sorting.
    func resortItems() {
        items = applySort(items)
        tableView.reloadData()
    }

    func applySort(_ items: [PaneItem]) -> [PaneItem] {
        let ascending = sortAscending
        let key = sortKey
        return sortedFoldersFirst(items, key: key, ascending: ascending)
    }

    func sortedFoldersFirst(_ items: [PaneItem], key: SortKey = .name, ascending: Bool = true) -> [PaneItem] {
        items.sorted {
            if $0.isFolder != $1.isFolder { return $0.isFolder }
            let cmp: ComparisonResult
            switch key {
            case .name:
                cmp = $0.name.localizedStandardCompare($1.name)
            case .size:
                cmp = $0.sizeBytes < $1.sizeBytes ? .orderedAscending
                    : ($0.sizeBytes > $1.sizeBytes ? .orderedDescending : .orderedSame)
            case .modified:
                let lhs = $0.modified ?? .distantPast
                let rhs = $1.modified ?? .distantPast
                cmp = lhs.compare(rhs)
            }
            return ascending ? cmp == .orderedAscending : cmp == .orderedDescending
        }
    }

    func showStatus(_ text: String, isError: Bool = false) {
        statusLabel.stringValue = text
        statusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
    }

    @objc func handleUp() {}
    @objc func handleRefresh() { reload() }

    @objc func handleDoubleClick() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0, row < items.count else { return }
        openItem(items[row])
    }

    // MARK: Keyboard shortcuts (dispatched via main-menu key equivalents;
    // the pane whose table is first responder receives them first)

    @objc func keyNewFolder(_ sender: Any?) { createNewFolder() }
    @objc func keyRename(_ sender: Any?) { renameSelected() }
    @objc func keyDelete(_ sender: Any?) { deleteSelected() }
    @objc func keyRefreshPanel(_ sender: Any?) { reload() }
    @objc func keyCopySelection(_ sender: Any?) { copySelected() }
    @objc func keyPasteSelection(_ sender: Any?) { pasteStaged() }

    // MARK: Dialogs

    func promptForText(title: String, message: String, initial: String) -> String? {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(string: initial)
        field.widthAnchor.constraint(equalToConstant: 280).isActive = true
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        field.selectText(nil)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    func confirmAction(title: String, message: String, confirmTitle: String = "Delete") -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    func showError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Something went wrong"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func menuItem(_ title: String, action: Selector, enabled: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        return item
    }

    // MARK: Dragging helpers

    func draggedFileURLs(_ info: NSDraggingInfo) -> [URL] {
        let pb = info.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self],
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
        statusLabel.stringValue = defaultStatusText()
        statusLabel.textColor = .secondaryLabelColor
        selectionChanged()
    }

    func tableView(_ tableView: NSTableView, menuFor event: NSEvent) -> NSMenu? {
        let point = tableView.convert(event.locationInWindow, from: nil)
        let row = tableView.row(at: point)
        guard row >= 0, row < items.count else { return nil }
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

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < items.count else { return nil }
        let item = items[row]
        switch tableColumn?.identifier.rawValue {
        case "size":
            return Self.textCell(item.isFolder ? "—" : item.sizeText)
        case "modified":
            return Self.textCell(item.modifiedText)
        default:
            let container = NSView()
            container.translatesAutoresizingMaskIntoConstraints = false
            let icon = NSImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.image = Self.icon(for: item)
            icon.contentTintColor = item.isFolder ? .controlAccentColor : .secondaryLabelColor
            let label = NSTextField(labelWithString: item.name)
            label.font = .preferredFont(forTextStyle: .body)
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingTail
            container.addSubview(icon)
            container.addSubview(label)
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4),
                icon.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 16),
                icon.heightAnchor.constraint(equalToConstant: 16),
                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            ])
            return container
        }
    }

    static func icon(for item: PaneItem) -> NSImage? {
        let name = item.isFolder ? "folder.fill" : "doc.fill"
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
    }

    static func textCell(_ string: String) -> NSView {
        let field = NSTextField(labelWithString: string)
        field.font = .preferredFont(forTextStyle: .body)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.lineBreakMode = .byTruncatingTail
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        return container
    }
}
