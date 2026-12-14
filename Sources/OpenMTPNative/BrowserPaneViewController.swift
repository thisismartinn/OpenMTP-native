import AppKit

struct PaneItem {
    var name: String
    /// Local: filesystem path. Device: MTP path (e.g. "/DCIM").
    var path: String
    var isFolder: Bool
    var sizeText: String
    var modifiedText: String
    /// Local panes only: the file URL to open/navigate to.
    var localURL: URL?
}

/// Shared chrome for both panes: header row (title + subclass controls +
/// Up/Refresh), a path field, a view-based table (icon/name, size,
/// modified), and a status line.
class BrowserPaneViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    var items: [PaneItem] = []

    let tableView = NSTableView()
    let titleLabel = NSTextField(labelWithString: "")
    let pathField = NSTextField()
    let statusLabel = NSTextField(labelWithString: "")
    let upButton = NSButton()
    let refreshButton = NSButton()

    /// Subclasses add controls (e.g. device Connect button, storage popup).
    func makeExtraHeaderViews() -> [NSView] { [] }
    func paneTitle() -> String { "" }
    func reload() {}
    func openItem(_ item: PaneItem) {}

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        titleLabel.font = .boldSystemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.stringValue = paneTitle()

        upButton.title = "Up"
        upButton.bezelStyle = .rounded
        upButton.target = self
        upButton.action = #selector(handleUp)

        refreshButton.title = "Refresh"
        refreshButton.bezelStyle = .rounded
        refreshButton.target = self
        refreshButton.action = #selector(handleRefresh)

        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 6
        header.alignment = .centerY
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addView(titleLabel, in: .leading)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        header.addView(spacer, in: .center)
        for extra in makeExtraHeaderViews() { header.addView(extra, in: .trailing) }
        header.addView(upButton, in: .trailing)
        header.addView(refreshButton, in: .trailing)
        root.addSubview(header)

        pathField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        pathField.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(pathField)

        configureTable()
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        root.addSubview(scroll)

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),

            pathField.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            pathField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            pathField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),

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
        tableView.rowHeight = 22
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true

        func column(_ id: String, _ title: String, _ width: CGFloat) -> NSTableColumn {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = width
            c.resizingMask = [.autoresizingMask]
            tableView.addTableColumn(c)
            return c
        }
        _ = column("name", "Name", 300)
        _ = column("size", "Size", 110)
        _ = column("modified", "Modified", 170)
    }

    func refreshTable(status: String? = nil) {
        tableView.reloadData()
        statusLabel.stringValue = status ?? defaultStatusText()
    }

    func defaultStatusText() -> String {
        let selected = tableView.selectedRowIndexes.count
        var text = "\(items.count) item\(items.count == 1 ? "" : "s")"
        if selected > 0 { text += ", \(selected) selected" }
        return text
    }

    func sortedFoldersFirst(_ items: [PaneItem]) -> [PaneItem] {
        items.sorted {
            if $0.isFolder != $1.isFolder { return $0.isFolder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    @objc func handleUp() {}
    @objc func handleRefresh() { reload() }

    @objc func handleDoubleClick() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0, row < items.count else { return }
        openItem(items[row])
    }

    // MARK: Table data source / delegate

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        statusLabel.stringValue = defaultStatusText()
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
