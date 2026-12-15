import AppKit
import MTPDomain

/// Compact transfer progress bar shown at the bottom of the window while
/// an upload/download is active (or briefly after it finishes).
final class TransferBarView: NSView {
    var onCancel: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let cancelButton = NSButton()
    private let dismissButton = NSButton()
    private var heightConstraint: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        titleLabel.font = .boldSystemFont(ofSize: 12)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.style = .bar
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 100
        progress.controlSize = .small
        progress.setContentHuggingPriority(.defaultLow, for: .horizontal)

        cancelButton.image = Controls.symbolImage("xmark.circle.fill", pointSize: 14, weight: .regular)
        cancelButton.imagePosition = .imageOnly
        cancelButton.isBordered = false
        cancelButton.toolTip = "Cancel transfer"
        cancelButton.setAccessibilityLabel("Cancel transfer")
        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)

        dismissButton.image = Controls.symbolImage("xmark", pointSize: 11, weight: .semibold)
        dismissButton.imagePosition = .imageOnly
        dismissButton.isBordered = false
        dismissButton.toolTip = "Hide transfer status"
        dismissButton.setAccessibilityLabel("Hide transfer status")
        dismissButton.target = self
        dismissButton.action = #selector(dismissTapped)

        let textStack = NSStackView(views: [titleLabel, detailLabel])
        textStack.orientation = .horizontal
        textStack.alignment = .centerY
        textStack.spacing = 8
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [textStack, progress, cancelButton, dismissButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        heightConstraint = heightAnchor.constraint(equalToConstant: 0)
        heightConstraint.isActive = true
        isHidden = true

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),

            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 1),

            progress.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            progress.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
            cancelButton.widthAnchor.constraint(equalToConstant: 20),
            dismissButton.widthAnchor.constraint(equalToConstant: 20),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(_ state: TransferUIState) {
        titleLabel.stringValue = state.title
        titleLabel.textColor = state.isError ? .systemRed : .labelColor
        detailLabel.stringValue = state.detail
        progress.doubleValue = Double(state.progressPercent)
        cancelButton.isHidden = !state.canCancel
        dismissButton.isHidden = state.isActive
        isHidden = !state.isVisible
        heightConstraint.constant = state.isVisible ? 36 : 0
        needsLayout = true
    }

    @objc private func cancelTapped() {
        onCancel?()
    }

    @objc private func dismissTapped() {
        onDismiss?()
    }
}
