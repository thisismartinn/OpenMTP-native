import AppKit

/// Lightweight Finder-style Get Info panel for one device item.
final class InfoPanelController: NSWindowController {
    init(item: PaneItem, deviceName: String) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 300),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered, defer: false)
        panel.title = "Info"
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        super.init(window: panel)
        buildContent(item: item, deviceName: deviceName)
        panel.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildContent(item: PaneItem, deviceName: String) {
        guard let panel = window else { return }
        let root = NSView()
        panel.contentView = root

        let icon = NSImageView()
        icon.image = FileIconProvider.shared.icon(for: item, size: 48)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 48).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 48).isActive = true

        let name = NSTextField(wrappingLabelWithString: item.name)
        name.font = .preferredFont(forTextStyle: .headline)
        name.isSelectable = true
        name.preferredMaxLayoutWidth = 270

        let kind = NSTextField(labelWithString: item.kindText)
        kind.font = .preferredFont(forTextStyle: .subheadline)
        kind.textColor = .secondaryLabelColor

        let titleStack = NSStackView(views: [name, kind])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2

        let header = NSStackView(views: [icon, titleStack])
        header.orientation = .horizontal
        header.alignment = .top
        header.spacing = 14

        let separator = NSBox()
        separator.boxType = .separator

        let whereText = deviceName.isEmpty ? item.path : "\(deviceName):\(item.path)"
        let grid = NSGridView(views: [
            [Self.gridLabel("Size:"), Self.gridValue(item.sizeText)],
            [Self.gridLabel("Where:"), Self.gridValue(whereText)],
            [Self.gridLabel("Modified:"), Self.gridValue(item.fullModifiedText)],
        ])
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
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -20),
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
        value.preferredMaxLayoutWidth = 240
        value.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
        return value
    }
}
