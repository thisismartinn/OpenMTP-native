import AppKit

/// One place for the app's SF Symbol controls so the toolbar, path bar,
/// transfer bar and menus share sizes, tinting and accessibility labels.
enum Controls {
    static func symbolImage(_ name: String, pointSize: CGFloat = 14,
                            weight: NSFont.Weight = .regular,
                            label: String? = nil) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: label)
        return image?.withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
    }

    static func symbolButton(_ name: String, pointSize: CGFloat = 14,
                             weight: NSFont.Weight = .regular,
                             toolTip: String,
                             target: AnyObject?, action: Selector) -> NSButton {
        let button = NSButton()
        button.image = symbolImage(name, pointSize: pointSize, weight: weight, label: toolTip)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.toolTip = toolTip
        // Icon-only controls need an explicit VoiceOver label
        // (accessibility.md › Label elements appropriately).
        button.setAccessibilityLabel(toolTip)
        button.target = target
        button.action = action
        return button
    }

    static func menuImage(_ name: String) -> NSImage? {
        symbolImage(name, pointSize: 13, weight: .regular)
    }
}
