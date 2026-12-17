import AppKit

/// Finder-style Name column cell supporting icon display and inline renaming.
final class NameTableCellView: NSTableCellView {
    private let iconView = NSImageView()
    let nameField = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        nameField.font = .preferredFont(forTextStyle: .body)
        nameField.lineBreakMode = .byTruncatingMiddle
        nameField.usesSingleLineMode = true
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(iconView)
        addSubview(nameField)
        imageView = iconView
        textField = nameField

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            nameField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            nameField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            nameField.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        endInlineRename(revertTo: nil)
    }

    func configure(name: String, icon: NSImage) {
        endInlineRename(revertTo: nil)
        nameField.stringValue = name
        nameField.toolTip = name
        iconView.image = icon
    }

    func beginInlineRename(baseNameUTF16Length: Int, delegate: NSTextFieldDelegate) {
        nameField.delegate = delegate
        nameField.isEditable = true
        nameField.isSelectable = true
        nameField.isBezeled = true
        nameField.bezelStyle = .squareBezel
        nameField.drawsBackground = true
        nameField.lineBreakMode = .byTruncatingTail
        nameField.focusRingType = .default
        window?.makeFirstResponder(nameField)
        if let editor = nameField.currentEditor() {
            let maxLen = (nameField.stringValue as NSString).length
            let clamped = max(0, min(baseNameUTF16Length, maxLen))
            editor.selectedRange = NSRange(location: 0, length: clamped)
        }
    }

    func endInlineRename(revertTo originalName: String?) {
        nameField.delegate = nil
        if let originalName {
            nameField.stringValue = originalName
        }
        nameField.isEditable = false
        nameField.isSelectable = false
        nameField.isBezeled = false
        nameField.drawsBackground = false
        nameField.lineBreakMode = .byTruncatingMiddle
    }
}

/// Secondary metadata cell (Date Modified, Size, Kind) using monospaced digits
/// where appropriate and native label color adaptation when rows are selected.
final class MetadataTableCellView: NSTableCellView {
    private let valueField = NSTextField(labelWithString: "")

    init(alignment: NSTextAlignment, monospacedDigits: Bool) {
        super.init(frame: .zero)

        let baseSize = NSFont.preferredFont(forTextStyle: .body).pointSize
        valueField.font = monospacedDigits
            ? .monospacedDigitSystemFont(ofSize: baseSize, weight: .regular)
            : .preferredFont(forTextStyle: .body)
        valueField.textColor = .secondaryLabelColor
        valueField.alignment = alignment
        valueField.lineBreakMode = .byTruncatingTail
        valueField.usesSingleLineMode = true
        valueField.translatesAutoresizingMaskIntoConstraints = false

        addSubview(valueField)
        textField = valueField

        NSLayoutConstraint.activate([
            valueField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            valueField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            valueField.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(text: String, toolTip: String?) {
        valueField.stringValue = text
        valueField.toolTip = toolTip
    }
}
