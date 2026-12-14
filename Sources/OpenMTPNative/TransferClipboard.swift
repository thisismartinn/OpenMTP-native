import Foundation

/// Which pane's selection ⌘C last staged, for ⌘V in the *other* pane.
enum StagedSelection {
    case localFiles([URL])
    case deviceFiles(storageID: UInt32, paths: [String])
}

final class TransferClipboard: @unchecked Sendable {
    static let shared = TransferClipboard()
    private let lock = NSLock()
    private var _current: StagedSelection?

    var current: StagedSelection? {
        get { lock.lock(); defer { lock.unlock() }; return _current }
        set { lock.lock(); defer { lock.unlock() }; _current = newValue }
    }
}
