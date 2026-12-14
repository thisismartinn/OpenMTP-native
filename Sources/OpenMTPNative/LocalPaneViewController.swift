import AppKit
import Foundation
import MTPDomain

/// Local disk pane: a plain `FileManager` browser rooted at the home folder.
final class LocalPaneViewController: BrowserPaneViewController {
    private(set) var currentURL = URL(fileURLWithPath: NSHomeDirectory())

    /// Set by MainViewController: uploads local URLs to the device.
    /// Returns false (and the pane shows why) when the device is unavailable.
    var sendToDeviceHandler: (([URL]) -> Bool)?
    /// Set by MainViewController: resolves the device session for downloads
    /// of files dragged from the device pane.
    var deviceSessionProvider: (() -> (session: MTPDeviceSession, storageID: UInt32)?)?

    private let sendButton = NSButton(title: "Send to Device →", target: nil, action: nil)

    override func paneTitle() -> String { "This Mac" }

    override func makeExtraHeaderViews() -> [NSView] {
        sendButton.bezelStyle = .rounded
        sendButton.target = self
        sendButton.action = #selector(handleSendToDevice)
        sendButton.isEnabled = false
        sendButton.toolTip = "Upload selected files to the Android device's current folder"
        return [sendButton]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        pathField.action = #selector(pathFieldSubmitted)
        pathField.target = self
        reload()
    }

    override func selectionChanged() {
        sendButton.isEnabled = !selectedItems.isEmpty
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

    // MARK: Send to device

    @objc func handleSendToDevice() {
        sendSelectedToDevice()
    }

    private func sendSelectedToDevice() {
        guard let handler = sendToDeviceHandler else { return }
        let urls = selectedItems.compactMap(\.localURL)
        guard !urls.isEmpty else { return }
        if handler(urls) {
            showStatus("Sending \(urls.count) item\(urls.count == 1 ? "" : "s") to device…")
        } else {
            showStatus("Device not connected — connect your phone first, then send.", isError: true)
        }
    }

    // MARK: File operations (keyboard + context menu)

    override func createNewFolder() {
        guard let name = promptForText(title: "New Folder", message: "Folder name:", initial: "New Folder"),
              !name.contains("/"), name != "." else { return }
        let url = currentURL.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: uniqueDirectoryURL(url), withIntermediateDirectories: false)
            reload()
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func uniqueDirectoryURL(_ url: URL) -> URL {
        var candidate = url
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent()
                .appendingPathComponent("\(url.lastPathComponent) \(n)")
            n += 1
        }
        return candidate
    }

    override func renameSelected() {
        guard let item = selectedItems.first, let url = item.localURL else { return }
        guard let name = promptForText(title: "Rename", message: "New name:", initial: item.name),
              !name.contains("/"), name != item.name else { return }
        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            showError("An item named “\(name)” already exists here.")
            return
        }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            reload()
        } catch {
            showError(error.localizedDescription)
        }
    }

    override func deleteSelected() {
        let urls = selectedItems.compactMap(\.localURL)
        guard !urls.isEmpty else { return }
        guard confirmAction(title: "Move to Trash?",
                            message: "Move \(urls.count) item\(urls.count == 1 ? "" : "s") to the Trash?") else { return }
        do {
            for url in urls {
                _ = try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
            reload()
        } catch {
            showError(error.localizedDescription)
        }
    }

    override func copySelected() {
        let urls = selectedItems.compactMap(\.localURL)
        guard !urls.isEmpty else { return }
        TransferClipboard.shared.current = .localFiles(urls)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls.map { $0 as NSURL })
        showStatus("Copied \(urls.count) item\(urls.count == 1 ? "" : "s") — ⌘V in the device pane uploads them.")
    }

    override func pasteStaged() {
        // Device files staged with ⌘C in the device pane (or dragged): download here.
        if case let .deviceFiles(storageID, paths) = TransferClipboard.shared.current,
           let resolved = deviceSessionProvider?() {
            enqueueDownload(session: resolved.session, storageID: storageID,
                            devicePaths: paths, into: currentURL)
            return
        }
        // Files copied in Finder: copy them into the current folder.
        let urls = NSPasteboard.general.readObjects(
            forClasses: [NSURL.self], options: [NSPasteboard.ReadingOptionKey.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let incoming = urls.filter { !$0.path.hasPrefix(currentURL.path) }
        guard !incoming.isEmpty else {
            showStatus("Nothing to paste here — copy files in Finder or ⌘C in the device pane first.")
            return
        }
        copyFilesIntoCurrentFolder(incoming)
    }

    // MARK: Dragging

    override func pasteboardWriter(for item: PaneItem) -> NSPasteboardWriting? {
        item.localURL as NSURL?
    }

    override func canAcceptDrop(_ info: NSDraggingInfo, on item: PaneItem?) -> Bool {
        if info.draggingPasteboard.availableType(from: [.deviceFiles]) != nil,
           draggedDevicePayload(info) != nil,
           deviceSessionProvider?() != nil {
            return true
        }
        return !draggedFileURLs(info).isEmpty
    }

    override func performDrop(_ info: NSDraggingInfo, on item: PaneItem?) -> Bool {
        if let payload = draggedDevicePayload(info) {
            guard let resolved = deviceSessionProvider?() else { return false }
            enqueueDownload(session: resolved.session, storageID: payload.storageID,
                            devicePaths: payload.paths, into: item?.localURL ?? currentURL)
            return true
        }
        let urls = draggedFileURLs(info).filter { !$0.path.hasPrefix(currentURL.path) }
        guard !urls.isEmpty else { return false }
        copyFilesIntoCurrentFolder(urls, into: item?.localURL ?? currentURL)
        return true
    }

    private func enqueueDownload(session: MTPDeviceSession, storageID: UInt32,
                                 devicePaths: [String], into directory: URL) {
        guard let transferEnqueuer else { return }
        let label = devicePaths.count == 1
            ? (devicePaths.first as NSString?)?.lastPathComponent ?? "file"
            : "\(devicePaths.count) items"
        transferEnqueuer(TransferRequest(
            kind: .download, label: label, session: session, storageID: storageID,
            sources: devicePaths, destination: directory.path) { [weak self] _ in
                DispatchQueue.main.async { self?.reload() }
            })
        showStatus("Downloading \(label)…")
    }

    private func copyFilesIntoCurrentFolder(_ urls: [URL], into directory: URL? = nil) {
        let destDir = directory ?? currentURL
        Task.detached(priority: .userInitiated) { [weak self] in
            for url in urls {
                let dest = destDir.appendingPathComponent(url.lastPathComponent)
                try? FileManager.default.copyItem(at: url, to: Self.uniqueCopyURL(dest))
            }
            await MainActor.run { self?.reload() }
        }
    }

    private static func uniqueCopyURL(_ url: URL) -> URL {
        var candidate = url
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let stem = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            let name = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            n += 1
        }
        return candidate
    }

    // MARK: Context menu

    override func makeContextMenu() -> NSMenu? {
        let selected = selectedItems
        guard !selected.isEmpty else { return nil }
        let menu = NSMenu()
        let first = selected[0]
        menu.addItem(menuItem(first.isFolder ? "Open" : "Open in Default App", action: #selector(handleDoubleClick)))
        menu.addItem(.separator())
        menu.addItem(menuItem("Send to Device", action: #selector(handleSendToDevice)))
        menu.addItem(.separator())
        menu.addItem(menuItem("New Folder", action: #selector(keyNewFolder(_:))))
        menu.addItem(menuItem("Rename", action: #selector(keyRename(_:)), enabled: selected.count == 1))
        menu.addItem(menuItem("Move to Trash", action: #selector(keyDelete(_:))))
        menu.addItem(.separator())
        menu.addItem(menuItem("Copy", action: #selector(keyCopySelection(_:))))
        menu.addItem(menuItem("Paste", action: #selector(keyPasteSelection(_:))))
        return menu
    }
}
