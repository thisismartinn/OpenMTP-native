import Foundation

/// Pure navigation stack + MTP path normalization helpers.
/// History is only mutated once an operation actually succeeds, keeping Back/Forward
/// consistent even if opening a folder fails or is superseded.
public struct NavigationHistory: Sendable, Equatable {
    public private(set) var entries: [String]
    public private(set) var currentIndex: Int

    public init(initialPath: String = "/") {
        self.entries = [Self.normalizePath(initialPath)]
        self.currentIndex = 0
    }

    public var currentPath: String {
        entries[currentIndex]
    }

    public var canGoBack: Bool {
        currentIndex > 0
    }

    public var canGoForward: Bool {
        currentIndex < entries.count - 1
    }

    public var backTarget: String? {
        canGoBack ? entries[currentIndex - 1] : nil
    }

    public var forwardTarget: String? {
        canGoForward ? entries[currentIndex + 1] : nil
    }

    public mutating func commitPush(_ path: String) {
        let normalized = Self.normalizePath(path)
        guard normalized != currentPath else { return }
        if currentIndex < entries.count - 1 {
            entries.removeSubrange((currentIndex + 1)...)
        }
        entries.append(normalized)
        currentIndex += 1
    }

    @discardableResult
    public mutating func commitBack() -> String? {
        guard canGoBack else { return nil }
        currentIndex -= 1
        return currentPath
    }

    @discardableResult
    public mutating func commitForward() -> String? {
        guard canGoForward else { return nil }
        currentIndex += 1
        return currentPath
    }

    public mutating func reset(to path: String = "/") {
        entries = [Self.normalizePath(path)]
        currentIndex = 0
    }

    // MARK: Path helpers

    public static func normalizePath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "/" }
        var stack: [Substring] = []
        for component in trimmed.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." {
                if !stack.isEmpty { stack.removeLast() }
                continue
            }
            stack.append(component)
        }
        return stack.isEmpty ? "/" : "/" + stack.joined(separator: "/")
    }

    public static func parentPath(of path: String) -> String? {
        let normalized = normalizePath(path)
        guard normalized != "/" else { return nil }
        let components = normalized.split(separator: "/", omittingEmptySubsequences: true)
        guard components.count > 1 else { return "/" }
        return "/" + components.dropLast().joined(separator: "/")
    }

    public static func childPath(parent: String, name: String) -> String {
        let normalizedParent = normalizePath(parent)
        return normalizedParent == "/" ? "/\(name)" : "\(normalizedParent)/\(name)"
    }

    public static func pathComponents(of path: String) -> [(name: String, fullPath: String)] {
        let normalized = normalizePath(path)
        guard normalized != "/" else { return [] }
        var cumulative = ""
        return normalized.split(separator: "/", omittingEmptySubsequences: true).map { part in
            let name = String(part)
            cumulative += "/" + name
            return (name: name, fullPath: cumulative)
        }
    }
}
