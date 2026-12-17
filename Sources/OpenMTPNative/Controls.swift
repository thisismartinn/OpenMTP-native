import AppKit

/// Shared SF Symbol image & button builders so toolbar items, menus,
/// path bar, and transfer bar stay consistent in rendering and accessibility.
enum Controls {
    static func symbolImage(
        _ name: String,
        pointSize: CGFloat = 14,
        weight: NSFont.Weight = .regular,
        label: String? = nil
    ) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: label)
        return image?.withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
    }

    /// Plain template SF Symbol without a fixed point size so AppKit scales
    /// toolbar glyphs natively across macOS versions (including macOS 26+).
    static func toolbarSymbolImage(_ name: String, label: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: label)
    }

    static func symbolButton(
        _ name: String,
        pointSize: CGFloat = 14,
        weight: NSFont.Weight = .regular,
        toolTip: String,
        target: AnyObject?,
        action: Selector
    ) -> NSButton {
        let button = NSButton()
        button.image = symbolImage(name, pointSize: pointSize, weight: weight, label: toolTip)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.toolTip = toolTip
        button.setAccessibilityLabel(toolTip)
        button.target = target
        button.action = action
        return button
    }

    static func menuImage(_ name: String) -> NSImage? {
        symbolImage(name, pointSize: 13, weight: .regular)
    }
}
