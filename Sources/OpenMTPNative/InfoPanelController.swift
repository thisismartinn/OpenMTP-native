import AppKit
import MTPDomain

/// Finder-style Get Info panel for one or more selected device items.
@MainActor
final class InfoPanelController: NSWindowController {
    init(items: [PaneItem], deviceName: String, currentPath: String, parentWindow: NSWindow? = nil) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 220),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        super.init(window: panel)

        if items.count == 1, let single = items.first {
            panel.title = "\(single.name) Info"
            buildSingleContent(item: single, deviceName: deviceName)
        } else {
            panel.title = "Multiple Item Info"
            buildMultipleContent(items: items, deviceName: deviceName, currentPath: currentPath)
        }

        // Prevent automatic text selection on the first selectable label.
        panel.initialFirstResponder = nil
        panel.layoutIfNeeded()
        if let fitting = panel.contentView?.fittingSize, fitting.height > 0 {
            panel.setContentSize(NSSize(width: 380, height: fitting.height))
        }
        position(panel, relativeTo: parentWindow)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func position(_ panel: NSPanel, relativeTo parentWindow: NSWindow?) {
        guard let parentWindow else {
            panel.center()
            return
        }
        let parentFrame = parentWindow.frame
        let origin = NSPoint(
            x: parentFrame.maxX - panel.frame.width - 24,
            y: parentFrame.maxY - panel.frame.height - 48)
        var targetFrame = NSRect(origin: origin, size: panel.frame.size)
        if let visible = parentWindow.screen?.visibleFrame {
            targetFrame.origin.x = min(max(targetFrame.origin.x, visible.minX), max(visible.minX, visible.maxX - targetFrame.width))
            targetFrame.origin.y = min(max(targetFrame.origin.y, visible.minY), max(visible.minY, visible.maxY - targetFrame.height))
        }
        panel.setFrame(targetFrame, display: false)
    }

    private func buildSingleContent(item: PaneItem, deviceName: String) {
        let icon = NSImageView()
        icon.image = FileIconProvider.shared.icon(for: item, size: 48)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 48).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 48).isActive = true

        let whereParent = item.parentPath == "/" ? "/" : item.parentPath
        let whereText = deviceName.isEmpty ? whereParent : "\(deviceName):\(whereParent)"

        let rows: [[NSView]] = [
            [Self.gridLabel("Kind:"), Self.gridValue(item.kindText)],
            [Self.gridLabel("Size:"), Self.gridValue(item.exactSizeText)],
            [Self.gridLabel("Where:"), Self.gridValue(whereText)],
            [Self.gridLabel("Path:"), Self.gridValue(item.path)],
            [Self.gridLabel("Modified:"), Self.gridValue(item.fullModifiedText)],
        ]

        assemblePanel(
            iconView: icon,
            headline: item.name,
            subtitle: item.kindText,
            rows: rows)
    }

    private func buildMultipleContent(items: [PaneItem], deviceName: String, currentPath: String) {
        let icon = NSImageView()
        icon.image = Controls.symbolImage("doc.on.doc", pointSize: 36, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 48).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 48).isActive = true

        let folderCount = items.filter(\.isFolder).count
        let fileCount = items.count - folderCount
        var parts: [String] = []
        if folderCount > 0 { parts.append("\(folderCount) folder\(folderCount == 1 ? "" : "s")") }
        if fileCount > 0 { parts.append("\(fileCount) file\(fileCount == 1 ? "" : "s")") }
        let subtitle = parts.joined(separator: ", ")

        let totalBytes = items.filter { !$0.isFolder }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let sizeSummary: String
        if fileCount == 0 {
            sizeSummary = "—"
        } else {
            let formatted = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            if totalBytes >= 1_000,
               let exact = ItemFormatting.decimalBytes.string(from: NSNumber(value: totalBytes)) {
                sizeSummary = "\(formatted) (\(exact) bytes)"
            } else {
                sizeSummary = formatted
            }
        }
        let whereText = deviceName.isEmpty ? currentPath : "\(deviceName):\(currentPath)"

        let rows: [[NSView]] = [
            [Self.gridLabel("Total Size:"), Self.gridValue(sizeSummary)],
            [Self.gridLabel("Where:"), Self.gridValue(whereText)],
        ]

        assemblePanel(
            iconView: icon,
            headline: "\(items.count) items",
            subtitle: subtitle,
            rows: rows)
    }

    private func assemblePanel(
        iconView: NSImageView,
        headline: String,
        subtitle: String,
        rows: [[NSView]]
    ) {
        guard let panel = window else { return }
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = root

        let name = NSTextField(wrappingLabelWithString: headline)
        name.font = .preferredFont(forTextStyle: .headline)
        name.isSelectable = true
        name.preferredMaxLayoutWidth = 278

        let sub = NSTextField(labelWithString: subtitle)
        sub.font = .preferredFont(forTextStyle: .subheadline)
        sub.textColor = .secondaryLabelColor

        let titleStack = NSStackView(views: [name, sub])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2

        let header = NSStackView(views: [iconView, titleStack])
        header.orientation = .horizontal
        header.alignment = .top
        header.spacing = 14

        let separator = NSBox()
        separator.boxType = .separator

        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [header, separator, grid])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 380),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor),
            grid.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
        ])
    }

    private static func gridLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .preferredFont(forTextStyle: .callout)
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        return label
    }

    private static func gridValue(_ text: String) -> NSTextField {
        let value = NSTextField(wrappingLabelWithString: text)
        value.font = .preferredFont(forTextStyle: .callout)
        value.isSelectable = true
        value.preferredMaxLayoutWidth = 246
        value.widthAnchor.constraint(lessThanOrEqualToConstant: 246).isActive = true
        return value
    }
}
