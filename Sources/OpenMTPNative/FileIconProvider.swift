import AppKit
import UniformTypeIdentifiers

/// Finder-style document icons for device entries. Launch Services knows
/// the colorful folder, photo, PDF, archive and audio artwork for a UTI;
/// the results are cached because table reloads ask for the same handful
/// of types over and over.
final class FileIconProvider {
    static let shared = FileIconProvider()

    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 256
    }

    func icon(for item: PaneItem, size: CGFloat = 16) -> NSImage {
        if item.isFolder {
            return folderIcon(size: size)
        }
        let ext = (item.name as NSString).pathExtension
        guard !ext.isEmpty else {
            return cachedIcon(key: "public.data-\(Int(size))", type: .data, size: size)
        }
        let type = UTType(filenameExtension: ext) ?? .data
        return cachedIcon(key: "\(type.identifier)-\(Int(size))", type: type, size: size)
    }

    func folderIcon(size: CGFloat = 16) -> NSImage {
        cachedIcon(key: "public.folder-\(Int(size))", type: .folder, size: size)
    }

    private func cachedIcon(key: String, type: UTType, size: CGFloat) -> NSImage {
        let cacheKey = key as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }
        let icon = NSWorkspace.shared.icon(for: type)
        icon.size = NSSize(width: size, height: size)
        cache.setObject(icon, forKey: cacheKey)
        return icon
    }
}
