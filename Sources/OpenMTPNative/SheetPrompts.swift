import AppKit
import MTPDomain

/// Native `@MainActor` modal sheets for New Folder, Go to Folder,
/// permanent Delete confirmation, and device error alerts.
@MainActor
enum SheetPrompts {
    @MainActor
    private final class FolderNameFieldDelegate: NSObject, NSTextFieldDelegate {
        let existingNames: [String]
        let errorLabel: NSTextField
        let okButton: NSButton

        init(existingNames: [String], errorLabel: NSTextField, okButton: NSButton) {
            self.existingNames = existingNames
            self.errorLabel = errorLabel
            self.okButton = okButton
        }

        func validate(_ raw: String) {
            switch DeviceFilenameValidator.validate(raw, existingNames: existingNames) {
            case .valid:
                errorLabel.stringValue = ""
                errorLabel.isHidden = true
                okButton.isEnabled = true
            case let .invalid(reason):
                errorLabel.stringValue = reason
                errorLabel.isHidden = false
                okButton.isEnabled = false
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            validate(field.stringValue)
        }
    }

    static func promptNewFolder(for window: NSWindow, existingNames: [String]) async -> String? {
        guard window.attachedSheet == nil else { return nil }
        let suggested = DeviceFilenameValidator.suggestedNewFolderName(existingNames: existingNames)

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "New Folder"
        alert.informativeText = "Enter a name for the new folder:"

        let okButton = alert.addButton(withTitle: "Create")
        _ = alert.addButton(withTitle: "Cancel")

        let field = NSTextField(string: suggested)
        field.placeholderString = "Folder name"
        field.translatesAutoresizingMaskIntoConstraints = false

        let errorLabel = NSTextField(wrappingLabelWithString: "")
        errorLabel.font = .preferredFont(forTextStyle: .caption1)
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true
        errorLabel.translatesAutoresizingMaskIntoConstraints = false

        let accessory = NSStackView(views: [field, errorLabel])
        accessory.orientation = .vertical
        accessory.alignment = .leading
        accessory.spacing = 6
        accessory.frame = NSRect(x: 0, y: 0, width: 290, height: 48)
        NSLayoutConstraint.activate([
            field.widthAnchor.constraint(equalToConstant: 290),
            errorLabel.widthAnchor.constraint(equalToConstant: 290),
        ])

        let delegate = FolderNameFieldDelegate(
            existingNames: existingNames,
            errorLabel: errorLabel,
            okButton: okButton)
        field.delegate = delegate
        delegate.validate(suggested)

        alert.accessoryView = accessory
        alert.window.initialFirstResponder = field

        return await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { response in
                _ = delegate
                guard response == .alertFirstButtonReturn else {
                    continuation.resume(returning: nil)
                    return
                }
                if case let .valid(validName) = DeviceFilenameValidator.validate(
                    field.stringValue,
                    existingNames: existingNames
                ) {
                    continuation.resume(returning: validName)
                } else {
                    continuation.resume(returning: nil)
                }
            }
            DispatchQueue.main.async {
                field.selectText(nil)
            }
        }
    }

    static func promptGoToFolder(for window: NSWindow, currentPath: String) async -> String? {
        guard window.attachedSheet == nil else { return nil }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Go to Folder"
        alert.informativeText = "Enter a folder path on the device:"

        let field = NSTextField(string: currentPath)
        field.placeholderString = "/DCIM/Camera"
        field.widthAnchor.constraint(equalToConstant: 300).isActive = true
        alert.accessoryView = field
        _ = alert.addButton(withTitle: "Go")
        _ = alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field

        return await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { response in
                guard response == .alertFirstButtonReturn else {
                    continuation.resume(returning: nil)
                    return
                }
                let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: NavigationHistory.normalizePath(trimmed))
            }
            DispatchQueue.main.async {
                field.selectText(nil)
            }
        }
    }

    static func confirmPermanentDelete(
        for window: NSWindow,
        itemCount: Int,
        firstItemName: String?,
        deviceName: String
    ) async -> Bool {
        guard window.attachedSheet == nil, itemCount > 0 else { return false }

        let alert = NSAlert()
        alert.alertStyle = .warning
        if itemCount == 1, let firstItemName {
            alert.messageText = "Are you sure you want to permanently delete “\(firstItemName)”?"
        } else {
            alert.messageText = "Are you sure you want to permanently delete \(itemCount) items?"
        }
        alert.informativeText = "These items will be permanently removed from \(deviceName). You can’t undo this action."

        let deleteButton = alert.addButton(withTitle: "Delete")
        deleteButton.hasDestructiveAction = true
        deleteButton.keyEquivalent = ""

        let cancelButton = alert.addButton(withTitle: "Cancel")
        cancelButton.keyEquivalent = "\r"

        return await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { response in
                continuation.resume(returning: response == .alertFirstButtonReturn)
            }
        }
    }

    static func showError(for window: NSWindow?, title: String, message: String) async {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window, window.attachedSheet == nil {
            await withCheckedContinuation { continuation in
                alert.beginSheetModal(for: window) { _ in
                    continuation.resume()
                }
            }
        } else {
            alert.runModal()
        }
    }
}
