import AppKit
import MTPDomain

/// Finder-style path bar at the bottom of the browser:
/// - Top hairline separator + underPageBackgroundColor
/// - Storage picker (popup menu with icon on multi-storage devices, or clickable root button)
/// - Clickable breadcrumb folders with hover highlights, context menus, and Finder file-drop support
@MainActor
final class PathBarView: NSView {
    enum CrumbAction {
        case open
        case copyPath
        case uploadHere
    }

    var onNavigate: ((String) -> Void)?
    var onStorageSelected: ((Int) -> Void)?
    var onDropFiles: (([URL], String) -> Void)?
    var onCrumbAction: ((CrumbAction, String) -> Void)?

    private let stack = NSStackView()
    private var crumbPaths: [String] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        clipsToBounds = true

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),

            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 0.5),
        ])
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

    func update(
        path: String,
        storages: [MTPStorage],
        selectedStorageIndex: Int,
        connected: Bool
    ) {
        stack.arrangedSubviews.forEach {
            stack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        crumbPaths = []

        guard connected, !storages.isEmpty,
              selectedStorageIndex >= 0, selectedStorageIndex < storages.count else {
            return
        }

        let storage = storages[selectedStorageIndex]
        if storages.count > 1 {
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.isBordered = false
            popup.font = Self.crumbFont(weight: .semibold)
            popup.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            popup.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            popup.toolTip = "Switch storage"
            popup.setAccessibilityLabel("Storage: \(storage.displayName)")

            let menu = NSMenu()
            for (index, itemStorage) in storages.enumerated() {
                let menuItem = NSMenuItem(
                    title: itemStorage.displayName,
                    action: #selector(storageMenuItemPicked(_:)),
                    keyEquivalent: "")
                menuItem.target = self
                menuItem.tag = index
                menuItem.image = Self.storageMenuIcon(for: itemStorage)
                let freeText = ByteCountFormatter.string(
                    fromByteCount: Int64(clamping: itemStorage.freeSpace), countStyle: .file)
                menuItem.toolTip = "\(itemStorage.displayName) — \(freeText) available"
                menu.addItem(menuItem)
            }
            popup.menu = menu
            popup.selectItem(at: selectedStorageIndex)
            stack.addArrangedSubview(popup)
        } else {
            let rootButton = makeCrumbButton(
                title: storage.displayName,
                image: Self.storageIcon(for: storage),
                weight: .semibold,
                targetPath: "/",
                compressionPriority: .defaultHigh,
                action: #selector(storageTapped))
            rootButton.toolTip = storage.displayName
            rootButton.setAccessibilityLabel("Storage: \(storage.displayName)")
            stack.addArrangedSubview(rootButton)
        }

        let components = NavigationHistory.pathComponents(of: path)
        for (index, component) in components.enumerated() {
            crumbPaths.append(component.fullPath)
            stack.addArrangedSubview(Self.separatorView())

            let isCurrent = index == components.count - 1
            let button = makeCrumbButton(
                title: component.name,
                image: FileIconProvider.shared.folderIcon(size: 14),
                weight: isCurrent ? .semibold : .regular,
                targetPath: component.fullPath,
                compressionPriority: isCurrent ? .defaultHigh : .defaultLow,
                action: #selector(folderTapped(_:)))
            button.tag = index
            button.toolTip = component.fullPath
            button.setAccessibilityLabel(component.name)
            stack.addArrangedSubview(button)
        }
    }

    private static func crumbFont(weight: NSFont.Weight) -> NSFont {
        NSFont.systemFont(ofSize: 11, weight: weight)
    }

    private static func storageIcon(for storage: MTPStorage) -> NSImage? {
        let symbol = storage.storageType == 4 ? "sdcard" : "iphone"
        return Controls.symbolImage(symbol, pointSize: 11, weight: .regular)
    }

    private static func storageMenuIcon(for storage: MTPStorage) -> NSImage? {
        let symbol = storage.storageType == 4 ? "sdcard" : "iphone"
        let img = Controls.symbolImage(symbol, pointSize: 12, weight: .regular)
        img?.size = NSSize(width: 14, height: 14)
        return img
    }

    private func makeCrumbButton(
        title: String,
        image: NSImage?,
        weight: NSFont.Weight,
        targetPath: String,
        compressionPriority: NSLayoutConstraint.Priority,
        action: Selector
    ) -> PathCrumbButton {
        let button = PathCrumbButton(title: title, target: self, action: action)
        button.targetPath = targetPath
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
        button.setContentCompressionResistancePriority(compressionPriority, for: .horizontal)
        button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        button.onDropFiles = { [weak self] urls, destPath in
            self?.onDropFiles?(urls, destPath)
        }
        button.onMenuAction = { [weak self] menuAction, destPath in
            self?.onCrumbAction?(menuAction, destPath)
        }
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

    @objc private func storageMenuItemPicked(_ sender: NSMenuItem) {
        onStorageSelected?(sender.tag)
    }

    @objc private func folderTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < crumbPaths.count else { return }
        onNavigate?(crumbPaths[sender.tag])
    }
}

/// Interactive breadcrumb button with hover pill feedback, Finder file-drop target,
/// and right-click context menu.
@MainActor
private final class PathCrumbButton: NSButton {
    var targetPath = "/"
    var onDropFiles: (([URL], String) -> Void)?
    var onMenuAction: ((PathBarView.CrumbAction, String) -> Void)?

    private var trackingArea: NSTrackingArea?
    private var isHovered = false { didSet { updateHighlight() } }
    private var isDropHighlighted = false { didSet { updateHighlight() } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 8, height: max(base.height, 20))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHighlight()
    }

    private func updateHighlight() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isDropHighlighted {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
                layer?.borderWidth = 1
                layer?.borderColor = NSColor.controlAccentColor.cgColor
            } else if isHovered {
                layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
                layer?.borderWidth = 0
                layer?.borderColor = nil
            } else {
                layer?.backgroundColor = nil
                layer?.borderWidth = 0
                layer?.borderColor = nil
            }
        }
    }

    // MARK: Drag & Drop

    private func fileURLs(from info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(from: sender).isEmpty else { return [] }
        isDropHighlighted = true
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(from: sender).isEmpty else { return [] }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDropHighlighted = false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        isDropHighlighted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropHighlighted = false
        let urls = fileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onDropFiles?(urls, targetPath)
        return true
    }

    // MARK: Context Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let openItem = NSMenuItem(title: "Open", action: #selector(menuOpen), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let copyItem = NSMenuItem(title: "Copy Path", action: #selector(menuCopyPath), keyEquivalent: "")
        copyItem.target = self
        copyItem.image = Controls.menuImage("doc.on.doc")
        menu.addItem(copyItem)

        menu.addItem(.separator())

        let uploadItem = NSMenuItem(title: "Upload Here…", action: #selector(menuUploadHere), keyEquivalent: "")
        uploadItem.target = self
        uploadItem.image = Controls.menuImage("square.and.arrow.up")
        menu.addItem(uploadItem)
        return menu
    }

    @objc private func menuOpen() { onMenuAction?(.open, targetPath) }
    @objc private func menuCopyPath() { onMenuAction?(.copyPath, targetPath) }
    @objc private func menuUploadHere() { onMenuAction?(.uploadHere, targetPath) }
}
