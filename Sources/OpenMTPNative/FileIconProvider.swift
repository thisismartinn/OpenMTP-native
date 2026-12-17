import AppKit
import UniformTypeIdentifiers

/// Cached Launch Services icons and localized kind descriptions for device entries.
final class FileIconProvider: @unchecked Sendable {
    static let shared = FileIconProvider()

    private let iconCache = NSCache<NSString, NSImage>()
    private let kindLock = NSLock()
    private var kindCache: [String: String] = [:]

    private init() {
        iconCache.countLimit = 256
    }

    @MainActor
    func icon(for item: PaneItem, size: CGFloat = 16) -> NSImage {
        icon(forName: item.name, isFolder: item.isFolder, size: size)
    }

    @MainActor
    func icon(forName name: String, isFolder: Bool, size: CGFloat = 16) -> NSImage {
        if isFolder {
            return folderIcon(size: size)
        }
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else {
            return cachedIcon(key: "public.data-\(Int(size))", type: .data, size: size)
        }
        let type = UTType(filenameExtension: ext) ?? .data
        return cachedIcon(key: "\(type.identifier)-\(Int(size))", type: type, size: size)
    }

    @MainActor
    func folderIcon(size: CGFloat = 16) -> NSImage {
        cachedIcon(key: "public.folder-\(Int(size))", type: .folder, size: size)
    }

    func kindText(forName name: String, isFolder: Bool) -> String {
        if isFolder { return "Folder" }
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return "Document" }
        if let cached = kindLock.withLock({ kindCache[ext] }) {
            return cached
        }
        let description = UTType(filenameExtension: ext)?.localizedDescription ?? "Document"
        kindLock.withLock { kindCache[ext] = description }
        return description
    }

    @MainActor
    private func cachedIcon(key: String, type: UTType, size: CGFloat) -> NSImage {
        let cacheKey = key as NSString
        if let cached = iconCache.object(forKey: cacheKey) {
            return cached
        }
        let icon = NSWorkspace.shared.icon(for: type)
        icon.size = NSSize(width: size, height: size)
        iconCache.setObject(icon, forKey: cacheKey)
        return icon
    }
}
