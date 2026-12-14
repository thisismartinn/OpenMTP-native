import AppKit
import Foundation
import KalamBridge
import MTPDomain

/// Device pane: browses the phone through any `MTPDeviceSession`.
/// Defaults to the in-memory mock; set `OPENMTP_USE_REAL_DEVICE=1` to talk
/// to a real device over Kalam. In real mode a USB watcher auto-connects
/// when a phone is plugged in and marks the pane disconnected on removal.
final class DevicePaneViewController: BrowserPaneViewController {
    private var session: MTPDeviceSession?
    private var storages: [MTPStorage] = []
    private var storageID: UInt32 = 0
    private var currentPath = "/"
    private var connected = false
    private var connectInFlight = false
    private var watcherGeneration = 0

    private let usbWatcher = USBDeviceWatcher()

    private let connectButton = NSButton()
    private let storagePopup = NSPopUpButton()
    private let downloadButton = NSButton()
    private let uploadButton = NSButton()
    private let folderButton = NSButton()

    /// Where downloads land. Defaults to ~/Downloads (persisted).
    private(set) var downloadDirectory: URL = {
        if let saved = UserDefaults.standard.string(forKey: "OpenMTPNative.downloadFolder"),
           FileManager.default.fileExists(atPath: saved) {
            return URL(fileURLWithPath: saved)
        }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
    }()

    // Read by MainViewController to wire local-pane uploads / device downloads.
    var transferSession: MTPDeviceSession? { connected ? session : nil }
    var transferStorageID: UInt32 { storageID }
    var currentDevicePath: String { currentPath }
    var isConnected: Bool { connected }

    private var useRealDevice: Bool {
        ProcessInfo.processInfo.environment["OPENMTP_USE_REAL_DEVICE"] == "1"
    }

    private func debugLog(_ message: String) {
        if ProcessInfo.processInfo.environment["OPENMTP_DEBUG"] == "1" {
            FileHandle.standardError.write(Data("[OpenMTPNative] \(message)\n".utf8))
        }
    }

    override func paneTitle() -> String { "Android Device" }

    override func makeExtraHeaderViews() -> [NSView] {
        Self.configureIconButton(connectButton, symbol: "link", toolTip: "Connect device")
        connectButton.target = self
        connectButton.action = #selector(handleConnect)
        storagePopup.target = self
        storagePopup.action = #selector(storageChanged)
        storagePopup.isHidden = true
        Self.configureIconButton(uploadButton, symbol: "square.and.arrow.up",
                            toolTip: "Upload files from this Mac…")
        uploadButton.target = self
        uploadButton.action = #selector(handleUploadPanel)
        Self.configureIconButton(downloadButton, symbol: "square.and.arrow.down",
                            toolTip: "Download to this Mac")
        downloadButton.target = self
        downloadButton.action = #selector(handleDownload)
        downloadButton.isEnabled = false
        Self.configureIconButton(folderButton, symbol: "folder",
                            toolTip: "Download folder: \(downloadDirectory.path) — click to change")
        folderButton.target = self
        folderButton.action = #selector(handleChooseDownloadFolder)
        return [storagePopup, uploadButton, downloadButton, folderButton, connectButton]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        pathField.isEditable = false
        pathField.stringValue = "/"
        statusLabel.stringValue = useRealDevice
            ? "Waiting for device — plug in your phone in File Transfer mode…"
            : "Mock device — press Connect."
        connect()

        if useRealDevice {
            startUSBWatcher()
        }
    }

    private func startUSBWatcher() {
        usbWatcher.start { [weak self] present in
            guard let self else { return }
            self.watcherGeneration += 1
            let generation = self.watcherGeneration
            // Let USB enumeration / the phone's permission prompt settle.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, generation == self.watcherGeneration else { return }
                if present {
                    if !self.connected {
                        self.debugLog("USB watcher: device present -> auto-connect")
                        self.connect()
                    }
                } else if self.connected {
                    self.debugLog("USB watcher: device removed -> marking disconnected")
                    self.markDisconnected()
                }
            }
        }
    }

    private func markDisconnected() {
        connected = false
        session = nil
        storages = []
        items = []
        titleLabel.stringValue = "Android Device"
        storagePopup.removeAllItems()
        storagePopup.isHidden = true
        connectButton.toolTip = "Connect device"
        refreshTable(status: "Device disconnected.")
    }

    private func makeSession() throws -> MTPDeviceSession {
        if useRealDevice {
            return try KalamSession()
        }
        return MockMTPDeviceSession()
    }

    @objc func handleConnect() { connect(force: true) }

    func connect(force: Bool = false) {
        debugLog("connect() called force=\(force) connected=\(connected) inFlight=\(connectInFlight)")
        guard !connectInFlight else { debugLog("connect() ignored: in flight"); return }
        if connected && !force { debugLog("connect() ignored: already connected"); return }
        connectInFlight = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.connectInFlight = false }
            do {
                if let old = self.session {
                    _ = try? await old.dispose()
                }
                let session = try self.makeSession()
                self.session = session
                let device = try await session.initialize()
                let storages = try await session.fetchStorages()
                self.debugLog("connected: \(device.displayName), storages=\(storages.count)")
                guard let first = storages.first else {
                    await MainActor.run { self.showStatus("Connected to \(device.displayName), but no storage found.", isError: true) }
                    return
                }
                self.storages = storages
                self.storageID = first.id
                await MainActor.run {
                    self.connected = true
                    self.titleLabel.stringValue = device.displayName
                    self.storagePopup.removeAllItems()
                    for s in storages { self.storagePopup.addItem(withTitle: s.displayName) }
                    self.storagePopup.isHidden = storages.count < 2
                    self.connectButton.toolTip = "Reconnect device"
                }
                try await self.walk(to: "/")
            } catch {
                self.debugLog("connection failed: \(error.localizedDescription)")
                await MainActor.run { [weak self] in
                    self?.connected = false
                    self?.titleLabel.stringValue = "Android Device"
                    self?.showStatus("Connection failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    func walk(to path: String) async throws {
        guard let session else { return }
        let entries = try await session.walk(storageID: storageID, path: path, skipHidden: true)
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        let loaded = entries.map { e -> PaneItem in
            let modified = e.modifiedDate.map { formatter.string(from: $0) } ?? ""
            return PaneItem(
                name: e.name, path: e.path, isFolder: e.isFolder,
                sizeText: ByteCountFormatter.string(fromByteCount: e.size, countStyle: .binary),
                modifiedText: modified, localURL: nil)
        }
        debugLog("walk(\(path)) -> \(loaded.count) entries")
        await MainActor.run { [weak self] in
            guard let self else { return }
            self.currentPath = path
            self.pathField.stringValue = path
            self.items = self.sortedFoldersFirst(loaded)
            self.refreshTable()
        }
    }

    override func reload() {
        guard connected else { connect(); return }
        let path = currentPath
        Task { [weak self] in
            guard let self else { return }
            do { try await self.walk(to: path) }
            catch { await MainActor.run { self.showStatus("Refresh failed: \(error.localizedDescription)", isError: true) } }
        }
    }

    override func handleUp() {
        guard connected, currentPath != "/" else { return }
        let parent = (currentPath as NSString).deletingLastPathComponent
        navigate(to: parent.isEmpty ? "/" : parent)
    }

    override func openItem(_ item: PaneItem) {
        guard item.isFolder else { return }
        navigate(to: item.path)
    }

    private func navigate(to path: String) {
        Task { [weak self] in
            guard let self else { return }
            do { try await self.walk(to: path) }
            catch { await MainActor.run { self.showStatus("Open failed: \(error.localizedDescription)", isError: true) } }
        }
    }

    @objc private func storageChanged() {
        let index = storagePopup.indexOfSelectedItem
        guard index >= 0, index < storages.count else { return }
        storageID = storages[index].id
        navigate(to: "/")
    }

    override func selectionChanged() {
        downloadButton.isEnabled = connected && !selectedItems.isEmpty
        uploadButton.isEnabled = connected
    }

    override func refreshTable(status: String? = nil) {
        super.refreshTable(status: status)
        if status != nil { statusLabel.textColor = .secondaryLabelColor }
        selectionChanged()
    }

    // MARK: Downloads

    @objc func handleDownload() {
        let paths = selectedItems.map(\.path)
        guard connected, let session, !paths.isEmpty else { return }
        let destination = downloadDirectory.path
        let label = paths.count == 1 ? (paths[0] as NSString).lastPathComponent : "\(paths.count) items"
        transferEnqueuer?(TransferRequest(
            kind: .download, label: label, session: session, storageID: storageID,
            sources: paths, destination: destination))
        showStatus("Downloading \(label) to \(downloadDirectory.path)…")
    }

    // MARK: Upload via file picker & download-folder picker

    @objc func handleUploadPanel() {
        guard connected, let session, let window = view.window else {
            showStatus("Device not connected.", isError: true)
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Upload"
        panel.message = "Choose files or folders to upload to \(currentPath) on \(titleLabel.stringValue)."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            let urls = panel.urls
            guard !urls.isEmpty else { return }
            self.enqueueUpload(session: session, localURLs: urls, into: self.currentPath)
        }
    }

    @objc func handleChooseDownloadFolder() {
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = downloadDirectory
        panel.message = "Downloaded files will be saved in this folder."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.downloadDirectory = url
            UserDefaults.standard.set(url.path, forKey: "OpenMTPNative.downloadFolder")
            Self.configureIconButton(self.folderButton, symbol: "folder",
                toolTip: "Download folder: \(url.path) — click to change")
            self.showStatus("Download folder: \(url.path)")
        }
    }

    // MARK: File operations

    private func runDeviceOp(_ errorTitle: String, _ work: @escaping (MTPDeviceSession) async throws -> Void) {
        guard connected, let session else {
            showStatus("Device not connected.", isError: true)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await work(session)
                try await self.walk(to: self.currentPath)
            } catch {
                await MainActor.run { self.showError("\(errorTitle): \(error.localizedDescription)") }
            }
        }
    }

    override func createNewFolder() {
        guard connected else { return }
        guard let name = promptForText(title: "New Folder", message: "Folder name:", initial: "New Folder"),
              !name.contains("/"), name != "." else { return }
        let path = currentPath == "/" ? "/\(name)" : "\(currentPath)/\(name)"
        let sid = storageID
        runDeviceOp("Could not create folder") { session in
            try await session.makeDirectory(storageID: sid, path: path)
        }
    }

    override func renameSelected() {
        guard connected, let item = selectedItems.first else { return }
        guard let name = promptForText(title: "Rename", message: "New name:", initial: item.name),
              !name.contains("/"), name != item.name else { return }
        let sid = storageID
        runDeviceOp("Could not rename") { session in
            try await session.rename(storageID: sid, path: item.path, newName: name)
        }
    }

    override func deleteSelected() {
        guard connected else { return }
        let paths = selectedItems.map(\.path)
        guard !paths.isEmpty else { return }
        guard confirmAction(title: "Delete from device?",
                            message: "Permanently delete \(paths.count) item\(paths.count == 1 ? "" : "s") from \(titleLabel.stringValue)? This cannot be undone.") else { return }
        let sid = storageID
        runDeviceOp("Could not delete") { session in
            try await session.delete(storageID: sid, paths: paths)
        }
    }

    override func copySelected() {
        guard connected, !selectedItems.isEmpty else { return }
        let paths = selectedItems.map(\.path)
        TransferClipboard.shared.current = .deviceFiles(storageID: storageID, paths: paths)
        if let payload = try? JSONEncoder().encode(DeviceDragPayload(storageID: storageID, paths: paths)) {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(payload, forType: .deviceFiles)
        }
        showStatus("Copied \(paths.count) item\(paths.count == 1 ? "" : "s") — use Download (⬇) to save them to this Mac.")
    }

    override func pasteStaged() {
        guard connected, let session else {
            showStatus("Device not connected.", isError: true)
            return
        }
        var localURLs: [URL] = []
        if case let .localFiles(urls) = TransferClipboard.shared.current {
            localURLs = urls
        } else {
            localURLs = NSPasteboard.general.readObjects(
                forClasses: [NSURL.self], options: [NSPasteboard.ReadingOptionKey.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }
        guard !localURLs.isEmpty else {
            showStatus("Nothing to paste here — copy files in Finder first, then ⌘V here to upload.")
            return
        }
        enqueueUpload(session: session, localURLs: localURLs, into: currentPath)
    }

    private func enqueueUpload(session: MTPDeviceSession, localURLs: [URL], into deviceDirectory: String) {
        let label = localURLs.count == 1
            ? localURLs[0].lastPathComponent
            : "\(localURLs.count) items"
        transferEnqueuer?(TransferRequest(
            kind: .upload, label: label, session: session, storageID: storageID,
            sources: localURLs.map(\.path), destination: deviceDirectory) { [weak self] success in
                if success {
                    DispatchQueue.main.async { self?.reload() }
                }
            })
        showStatus("Uploading \(label)…")
    }

    // MARK: Dragging

    override func pasteboardWriter(for item: PaneItem) -> NSPasteboardWriting? {
        guard connected else { return nil }
        let payload = DeviceDragPayload(storageID: storageID, paths: [item.path])
        guard let data = try? JSONEncoder().encode(payload) else { return nil }
        let writer = NSPasteboardItem()
        writer.setData(data, forType: .deviceFiles)
        return writer
    }

    override func canAcceptDrop(_ info: NSDraggingInfo, on item: PaneItem?) -> Bool {
        // Accept Finder file URLs only. Dragging device files out to Finder
        // needs NSFilePromiseReceiver (deferred) — use Download instead.
        connected && !draggedFileURLs(info).isEmpty
    }

    override func performDrop(_ info: NSDraggingInfo, on item: PaneItem?) -> Bool {
        guard connected, let session else { return false }
        let urls = draggedFileURLs(info)
        guard !urls.isEmpty else { return false }
        enqueueUpload(session: session, localURLs: urls, into: item?.path ?? currentPath)
        return true
    }

    // MARK: Context menu

    override func makeContextMenu() -> NSMenu? {
        let selected = selectedItems
        guard !selected.isEmpty else { return nil }
        let menu = NSMenu()
        menu.addItem(menuItem(selected[0].isFolder ? "Open" : "Preview (unavailable)", action: #selector(handleDoubleClick), enabled: selected[0].isFolder))
        menu.addItem(.separator())
        menu.addItem(menuItem("Download", action: #selector(handleDownload)))
        menu.addItem(.separator())
        menu.addItem(menuItem("New Folder", action: #selector(keyNewFolder(_:))))
        menu.addItem(menuItem("Rename", action: #selector(keyRename(_:)), enabled: selected.count == 1))
        menu.addItem(menuItem("Delete", action: #selector(keyDelete(_:))))
        menu.addItem(.separator())
        menu.addItem(menuItem("Copy", action: #selector(keyCopySelection(_:))))
        menu.addItem(menuItem("Paste", action: #selector(keyPasteSelection(_:))))
        return menu
    }
}
