import AppKit
import Foundation

/// Local disk pane: a plain `FileManager` browser rooted at the home folder.
final class LocalPaneViewController: BrowserPaneViewController {
    private(set) var currentURL = URL(fileURLWithPath: NSHomeDirectory())

    override func paneTitle() -> String { "This Mac" }

    override func viewDidLoad() {
        super.viewDidLoad()
        pathField.action = #selector(pathFieldSubmitted)
        pathField.target = self
        reload()
    }

    override func reload() {
        let url = currentURL
        pathField.stringValue = url.path
        Task.detached(priority: .userInitiated) { [weak self] in
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            var loaded: [PaneItem] = []
            for u in urls {
                let values = try? u.resourceValues(forKeys: Set(keys))
                let isDir = values?.isDirectory ?? false
                let size = values?.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .binary) } ?? ""
                let modified = values?.contentModificationDate.map { formatter.string(from: $0) } ?? ""
                loaded.append(PaneItem(
                    name: u.lastPathComponent, path: u.path, isFolder: isDir,
                    sizeText: size, modifiedText: modified, localURL: u))
            }
            await MainActor.run { [weak self] in
                guard let self, self.currentURL == url else { return }
                self.items = self.sortedFoldersFirst(loaded)
                self.refreshTable()
            }
        }
    }

    override func handleUp() {
        let parent = currentURL.deletingLastPathComponent()
        guard parent.path != currentURL.path else { return }
        currentURL = parent
        reload()
    }

    override func openItem(_ item: PaneItem) {
        guard let url = item.localURL else { return }
        if item.isFolder {
            currentURL = url
            reload()
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func pathFieldSubmitted() {
        let entered = URL(fileURLWithPath: (pathField.stringValue as NSString).expandingTildeInPath)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: entered.path, isDirectory: &isDir), isDir.boolValue {
            currentURL = entered
            reload()
        } else {
            pathField.stringValue = currentURL.path
        }
    }
}
