import AppKit
import MTPDomain

/// Finder-style path bar at the bottom of the window: the storage (a
/// pop-up on multi-storage devices), then one clickable crumb per folder,
/// separated by chevrons. Hidden while no device is connected.
final class PathBarView: NSView {
    var onNavigate: ((String) -> Void)?
    var onStorageSelected: ((Int) -> Void)?

    private let stack = NSStackView()
    private var crumbPaths: [String] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        wantsLayer = true
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.underPageBackgroundColor.cgColor
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBackground()
    }

    func update(path: String, storages: [MTPStorage],
                selectedStorageIndex: Int, connected: Bool) {
        stack.arrangedSubviews.forEach {
            stack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        crumbPaths = []
        guard connected, !storages.isEmpty,
              selectedStorageIndex >= 0, selectedStorageIndex < storages.count else { return }
        let storage = storages[selectedStorageIndex]

        if storages.count > 1 {
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.isBordered = false
            popup.imagePosition = .imageLeading
            popup.image = Self.storageIcon
            popup.font = Self.crumbFont(weight: .semibold)
            popup.contentTintColor = .labelColor
            popup.addItems(withTitles: storages.map(\.displayName))
            popup.selectItem(at: selectedStorageIndex)
            popup.target = self
            popup.action = #selector(storageChanged(_:))
            popup.toolTip = "Switch storage"
            popup.setAccessibilityLabel("Storage: \(storage.displayName)")
            popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            stack.addArrangedSubview(popup)
        } else {
            let button = crumbButton(
                title: storage.displayName, image: Self.storageIcon,
                weight: .semibold, action: #selector(storageTapped))
            button.toolTip = storage.displayName
            button.setAccessibilityLabel("Storage: \(storage.displayName)")
            stack.addArrangedSubview(button)
        }

        var cumulative = ""
        let components = path.split(separator: "/").map(String.init)
        for (index, component) in components.enumerated() {
            cumulative += "/" + component
            crumbPaths.append(cumulative)
            stack.addArrangedSubview(Self.separatorView())
            let isCurrent = index == components.count - 1
            let button = crumbButton(
                title: component,
                image: FileIconProvider.shared.folderIcon(size: 14),
                weight: isCurrent ? .semibold : .regular,
                action: #selector(folderTapped(_:)))
            button.tag = index
            button.toolTip = cumulative
            button.setAccessibilityLabel(component)
            stack.addArrangedSubview(button)
        }
    }

    private static func crumbFont(weight: NSFont.Weight) -> NSFont {
        NSFont.systemFont(ofSize: 11, weight: weight)
    }

    private static var storageIcon: NSImage? {
        Controls.symbolImage("iphone", pointSize: 11, weight: .regular)
    }

    private func crumbButton(title: String, image: NSImage?, weight: NSFont.Weight,
                             action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.isBordered = false
        button.bezelStyle = .inline
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.image = image
        button.imageScaling = .scaleProportionallyDown
        button.contentTintColor = weight == .semibold ? .labelColor : .secondaryLabelColor
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: Self.crumbFont(weight: weight),
                .foregroundColor: weight == .semibold ? NSColor.labelColor : NSColor.secondaryLabelColor,
            ])
        button.cell?.lineBreakMode = .byTruncatingMiddle
        button.cell?.truncatesLastVisibleLine = true
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        return button
    }

    private static func separatorView() -> NSImageView {
        let image = NSImageView()
        image.image = Controls.symbolImage("chevron.compact.right", pointSize: 9, weight: .semibold)
        image.contentTintColor = .tertiaryLabelColor
        image.translatesAutoresizingMaskIntoConstraints = false
        image.widthAnchor.constraint(equalToConstant: 8).isActive = true
        image.heightAnchor.constraint(equalToConstant: 12).isActive = true
        return image
    }

    @objc private func storageTapped() {
        onNavigate?("/")
    }

    @objc private func storageChanged(_ sender: NSPopUpButton) {
        onStorageSelected?(sender.indexOfSelectedItem)
    }

    @objc private func folderTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < crumbPaths.count else { return }
        onNavigate?(crumbPaths[sender.tag])
    }
}
