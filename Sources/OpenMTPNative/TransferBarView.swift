import AppKit
import MTPDomain

/// Compact transfer progress bar shown at the bottom of the window while
/// an upload/download is active (or briefly after completion / until dismissed on error).
@MainActor
final class TransferBarView: NSView {
    var onCancel: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onRevealDownload: ((String) -> Void)?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let revealButton = NSButton(title: "Show in Finder", target: nil, action: nil)
    private let cancelButton = NSButton()
    private let dismissButton = NSButton()
    private var heightConstraint: NSLayoutConstraint!
    private var downloadDestinationPath: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        clipsToBounds = true

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.widthAnchor.constraint(equalToConstant: 16).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 16).isActive = true

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.usesSingleLineMode = true
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.usesSingleLineMode = true
        detailLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.style = .bar
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 100
        progress.controlSize = .small
        progress.setContentHuggingPriority(.defaultLow, for: .horizontal)

        revealButton.bezelStyle = .inline
        revealButton.controlSize = .small
        revealButton.font = .systemFont(ofSize: 11, weight: .medium)
        revealButton.target = self
        revealButton.action = #selector(revealTapped)
        revealButton.isHidden = true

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

        let row = NSStackView(views: [iconView, textStack, progress, revealButton, cancelButton, dismissButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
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
            row.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 0.5),

            progress.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            progress.widthAnchor.constraint(lessThanOrEqualToConstant: 240),
            cancelButton.widthAnchor.constraint(equalToConstant: 20),
            dismissButton.widthAnchor.constraint(equalToConstant: 20),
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

    func apply(_ state: TransferUIState) {
        downloadDestinationPath = state.destinationPath

        titleLabel.stringValue = state.title
        titleLabel.textColor = state.isError ? .systemRed : .labelColor
        detailLabel.stringValue = state.detail
        detailLabel.toolTip = state.detail

        if state.isError {
            iconView.image = Controls.symbolImage("exclamationmark.triangle.fill", pointSize: 14, weight: .medium)
            iconView.contentTintColor = .systemRed
        } else if !state.isActive {
            iconView.image = Controls.symbolImage("checkmark.circle.fill", pointSize: 14, weight: .medium)
            iconView.contentTintColor = .systemGreen
        } else if state.kind == .upload {
            iconView.image = Controls.symbolImage("arrow.up.circle.fill", pointSize: 14, weight: .medium)
            iconView.contentTintColor = .controlAccentColor
        } else {
            iconView.image = Controls.symbolImage("arrow.down.circle.fill", pointSize: 14, weight: .medium)
            iconView.contentTintColor = .controlAccentColor
        }

        let showProgress = !state.isError
        progress.isHidden = !showProgress
        if showProgress && state.isIndeterminate {
            if !progress.isIndeterminate {
                progress.isIndeterminate = true
            }
            progress.startAnimation(nil)
        } else {
            if progress.isIndeterminate {
                progress.stopAnimation(nil)
                progress.isIndeterminate = false
            }
            progress.doubleValue = Double(state.progressPercent)
        }

        let canReveal = !state.isActive && !state.isError && state.destinationPath != nil
        revealButton.isHidden = !canReveal
        cancelButton.isHidden = !state.canCancel
        dismissButton.isHidden = state.isActive
        isHidden = !state.isVisible
        heightConstraint.constant = state.isVisible ? 38 : 0
        needsLayout = true
    }

    @objc private func revealTapped() {
        guard let downloadDestinationPath else { return }
        onRevealDownload?(downloadDestinationPath)
    }

    @objc private func cancelTapped() {
        onCancel?()
    }

    @objc private func dismissTapped() {
        onDismiss?()
    }
}
