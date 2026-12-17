import AppKit

/// Unified empty/connecting/disconnected state view.
/// When showing an empty folder or zero search matches, `isPassThrough` is enabled
/// so clicks, right-clicks, and Finder file drops pass straight through to the table view.
@MainActor
final class EmptyStateView: NSView {
    enum Mode: Equatable {
        case connecting
        case disconnected(symbol: String, title: String, message: String, isError: Bool)
        case emptyFolder(isSearching: Bool, query: String)
    }

    var onConnect: (() -> Void)?

    private let stack = NSStackView()
    private let spinner = NSProgressIndicator()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let connectButton = NSButton(title: "Connect", target: nil, action: nil)

    private var isPassThrough = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true
        spinner.setAccessibilityLabel("Connecting")

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.symbolConfiguration = .init(pointSize: 44, weight: .regular)
        iconView.contentTintColor = .secondaryLabelColor

        titleLabel.font = .preferredFont(forTextStyle: .title3)
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        messageLabel.font = .preferredFont(forTextStyle: .callout)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.alignment = .center
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 360).isActive = true

        connectButton.bezelStyle = .rounded
        connectButton.keyEquivalent = "\r"
        connectButton.target = self
        connectButton.action = #selector(connectTapped)
        connectButton.translatesAutoresizingMaskIntoConstraints = false

        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(spinner)
        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(messageLabel)
        stack.addArrangedSubview(connectButton)
        stack.setCustomSpacing(16, after: messageLabel)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: safeAreaLayoutGuide.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.trailingAnchor, constant: -24),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isPassThrough ? nil : super.hitTest(point)
    }

    func apply(_ mode: Mode?) {
        guard let mode else {
            spinner.stopAnimation(nil)
            isPassThrough = false
            isHidden = true
            return
        }

        isHidden = false
        switch mode {
        case .connecting:
            isPassThrough = false
            spinner.isHidden = false
            spinner.startAnimation(nil)
            iconView.isHidden = true
            titleLabel.stringValue = "Connecting to Android device…"
            messageLabel.stringValue = "Unlock your phone,\nand set USB to File Transfer if prompted."
            messageLabel.isHidden = false
            connectButton.isHidden = true

        case let .disconnected(symbol, title, message, isError):
            isPassThrough = false
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            iconView.isHidden = false
            iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            iconView.contentTintColor = isError ? .systemOrange : .secondaryLabelColor
            iconView.setAccessibilityLabel(title)
            titleLabel.stringValue = title
            messageLabel.stringValue = message
            messageLabel.isHidden = message.isEmpty
            connectButton.isHidden = false

        case let .emptyFolder(isSearching, query):
            // Let drag-and-drop and right-clicks fall through to the underlying table.
            isPassThrough = true
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            iconView.isHidden = false
            let symbolName = isSearching ? "magnifyingglass" : "folder"
            iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
            iconView.contentTintColor = .tertiaryLabelColor
            if isSearching {
                titleLabel.stringValue = "No Results"
                messageLabel.stringValue = "No items match “\(query)”."
            } else {
                titleLabel.stringValue = "This folder is empty"
                messageLabel.stringValue = "Drop files here or use ⌘V to upload to your phone."
            }
            messageLabel.isHidden = false
            connectButton.isHidden = true
        }
    }

    @objc private func connectTapped() {
        onConnect?()
    }
}
