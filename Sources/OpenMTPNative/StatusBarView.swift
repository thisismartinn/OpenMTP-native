import AppKit

/// Finder-style bottom status bar showing item/selection counts, available storage,
/// transient confirmations, and a non-overlapping trailing busy spinner.
@MainActor
final class StatusBarView: NSView {
    private let statusLabel = NSTextField(labelWithString: "")
    private let busyIndicator = NSProgressIndicator()

    private var defaultText = ""
    private var resetWorkItem: DispatchWorkItem?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        clipsToBounds = true

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        statusLabel.font = .preferredFont(forTextStyle: .caption1)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .center
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.usesSingleLineMode = true
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusLabel)

        busyIndicator.style = .spinning
        busyIndicator.controlSize = .small
        busyIndicator.isDisplayedWhenStopped = false
        busyIndicator.isHidden = true
        busyIndicator.setAccessibilityLabel("Loading")
        busyIndicator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(busyIndicator)

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),

            statusLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 0.5),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -32),

            busyIndicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            busyIndicator.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 0.5),
            busyIndicator.widthAnchor.constraint(equalToConstant: 14),
            busyIndicator.heightAnchor.constraint(equalToConstant: 14),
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

    func setDefaultText(_ text: String) {
        defaultText = text
        resetWorkItem?.cancel()
        resetWorkItem = nil
        statusLabel.stringValue = text
        statusLabel.toolTip = text.isEmpty ? nil : text
        statusLabel.textColor = .secondaryLabelColor
    }

    func showMessage(_ text: String, isError: Bool = false) {
        resetWorkItem?.cancel()
        resetWorkItem = nil
        statusLabel.stringValue = text
        statusLabel.toolTip = text
        statusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
        guard !isError else { return }

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.statusLabel.stringValue = self.defaultText
            self.statusLabel.toolTip = self.defaultText.isEmpty ? nil : self.defaultText
            self.statusLabel.textColor = .secondaryLabelColor
            self.resetWorkItem = nil
        }
        resetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    func setBusy(_ busy: Bool) {
        busyIndicator.isHidden = !busy
        if busy {
            busyIndicator.startAnimation(nil)
        } else {
            busyIndicator.stopAnimation(nil)
        }
    }
}
