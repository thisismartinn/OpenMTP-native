import Foundation

/// Validation and Finder-style naming utilities for device files and folders.
public enum DeviceFilenameValidator {
    public enum Result: Equatable, Sendable {
        case valid(String)
        case invalid(String)
    }

    public static func validate(
        _ raw: String,
        existingNames: [String] = [],
        ignoringCurrentName: String? = nil
    ) -> Result {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .invalid("Name cannot be empty.")
        }
        if trimmed == "." || trimmed == ".." {
            return .invalid("“\(trimmed)” is reserved and cannot be used.")
        }
        if trimmed.contains("/") {
            return .invalid("Names cannot contain “/”.")
        }
        if trimmed.contains("\0") {
            return .invalid("Names cannot contain null characters.")
        }
        let siblingNames = existingNames.filter { existing in
            guard let ignoringCurrentName else { return true }
            return existing.caseInsensitiveCompare(ignoringCurrentName) != .orderedSame
        }
        if siblingNames.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return .invalid("An item named “\(trimmed)” already exists in this folder.")
        }
        return .valid(trimmed)
    }

    public static func suggestedNewFolderName(existingNames: [String]) -> String {
        let base = "Untitled Folder"
        if !existingNames.contains(where: { $0.caseInsensitiveCompare(base) == .orderedSame }) {
            return base
        }
        var suffix = 2
        while true {
            let candidate = "\(base) \(suffix)"
            if !existingNames.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }) {
                return candidate
            }
            suffix += 1
        }
    }

    /// Returns the UTF-16 length of the filename portion that should be selected
    /// during Finder-style rename (excluding the extension for regular files,
    /// or the full length for folders and single-dot dotfiles like `.nomedia`).
    public static func baseNameUTF16Length(for filename: String, isFolder: Bool) -> Int {
        let nsName = filename as NSString
        guard !isFolder else { return nsName.length }
        if filename.hasPrefix(".") {
            let rest = filename.dropFirst()
            if !rest.contains(".") {
                return nsName.length
            }
        }
        let ext = nsName.pathExtension
        guard !ext.isEmpty else { return nsName.length }
        let base = nsName.deletingPathExtension
        return base.isEmpty ? nsName.length : (base as NSString).length
    }
}
