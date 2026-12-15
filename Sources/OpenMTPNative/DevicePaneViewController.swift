import AppKit
import Foundation
import KalamBridge
import MTPDomain

/// Device pane: browses the phone through any `MTPDeviceSession`.
/// Defaults to a real device over Kalam (showing the connect-to-Android
/// empty state when nothing is plugged in); set
/// `OPENMTP_USE_MOCK_DEVICE=1` for the in-memory mock used in development.
/// A USB watcher auto-connects when a phone is plugged in and marks the
/// pane disconnected on removal.
final class DevicePaneViewController: BrowserPaneViewController, NSSearchFieldDelegate {
    private var session: MTPDeviceSession?
    private var storages: [MTPStorage] = []
    private var storageID: UInt32 = 0
    private var currentPath = "/"
    private var connected = false
    private var connectInFlight = false
    private var watcherGeneration = 0

    private let usbWatcher = USBDeviceWatcher()

    private let storagePopup = NSPopUpButton()
    private let searchField = NSSearchField()
    // busyIndicator now lives in BrowserPaneViewController (path-row overlay).
    /// Unfiltered current-folder items; `items` (base) is the filtered view.
    private var allItems: [PaneItem] = []

    // Empty-state overlay (shown when disconnected or folder is empty).
    private var emptyView: NSStackView?
    private var emptyIcon: NSImageView?
    private var emptyTitle: NSTextField?
    private var emptyMessage: NSTextField?
    private var emptyConnectButton: NSButton?
    private var isBusy = false
    private var didInitialFocusRedirect = false
    /// Strong references to in-flight drag promise handlers. The
    /// provider's delegate is weak and AppKit's retention of the
    /// provider alone is not guaranteed for the whole drag+write —
    /// a deallocated delegate makes Finder drops fail silently.
    private var activePromiseHandlers: Set<DeviceFilePromiseHandler> = []
    private var didPromiseSelfTest = false

    /// Where downloads land. Defaults to ~/Downloads (persisted).
    private(set) var downloadDirectory: URL = {
        if let saved = UserDefaults.standard.string(forKey: "OpenMTPNative.downloadFolder"),
           FileManager.default.fileExists(atPath: saved) {
            return URL(fileURLWithPath: saved)
        }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
    }()

    /// Set by MainViewController: toolbar items are shown only while connected.
    var onConnectionStateChanged: ((Bool) -> Void)?
    /// Set by MainViewController: updates the toolbar title label.
    var onWindowTitleChanged: ((String) -> Void)?

    private func setWindowTitle(_ title: String) {
        view.window?.title = title
        onWindowTitleChanged?(title)
    }
    /// Set by MainViewController: Back button visibility follows path changes.
    var onPathChanged: (() -> Void)?

    private var history: [String] = ["/"]
    private var historyIndex = 0
    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex < history.count - 1 }

    // Read by MainViewController for toolbar validation.
    var transferSession: MTPDeviceSession? { connected ? session : nil }
    var transferStorageID: UInt32 { storageID }
    var currentDevicePath: String { currentPath }
    var isConnected: Bool { connected }
    var hasSelection: Bool { !selectedItems.isEmpty }

    /// Real hardware is the default for end users. The mock exists only
    /// for development/tests and must be opted into explicitly —
    /// otherwise a normal launch would misleadingly show a fake phone.
    private var useMockDevice: Bool {
        ProcessInfo.processInfo.environment["OPENMTP_USE_MOCK_DEVICE"] == "1"
    }

    private var useRealDevice: Bool { !useMockDevice }

    private func debugLog(_ message: String) {
        if ProcessInfo.processInfo.environment["OPENMTP_DEBUG"] == "1" {
            FileHandle.standardError.write(Data("[OpenMTPNative] \(message)\n".utf8))
        }
    }

    override func paneTitle() -> String { "Android Device" }

    override func makeExtraHeaderViews() -> [NSView] {
        // Actions (upload/download/folder/connect/up/refresh) live in the
        // window toolbar — borderless system items (toolbars.md › Actions).
        storagePopup.target = self
        storagePopup.action = #selector(storageChanged)
        storagePopup.isHidden = true
        return [storagePopup]
    }

    /// The search field lives in the window toolbar (Finder pattern —
    /// toolbars.md › Navigation), not in the pane header. Created once
    /// and owned by the toolbar item's view.
    func makeSearchField() -> NSSearchField {
        searchField.placeholderString = "Search in current folder"
        searchField.delegate = self
        searchField.setAccessibilityLabel("Search in current folder")
        if searchField.superview == nil {
            // Flexible: toolbar may shrink the field at narrow widths
            // instead of pushing it into the overflow menu.
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 170).isActive = true
        }
        return searchField
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        pathField.isEditable = false
        pathField.stringValue = "/"
        statusLabel.stringValue = useRealDevice
            ? "Waiting for device — plug in your phone in File Transfer mode…"
            : "Mock device (OPENMTP_USE_MOCK_DEVICE=1) — press Connect."
        setWindowTitle("Android Device")
        setupEmptyState()
        // Initial first-responder is assigned when the window becomes key
        // (after viewDidAppear): redirect once from search to the table.
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, !self.didInitialFocusRedirect else { return }
            self.didInitialFocusRedirect = true
            if self.view.window?.firstResponder === self.searchField {
                self.view.window?.makeFirstResponder(self.tableView)
            }
        }
        connect()

        if useRealDevice {
            startUSBWatcher()
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // Don't let the search field steal keyboard focus on launch;
        // the file list is where typing (arrows, type-select) belongs.
        // Async: first-responder assignment settles after viewDidAppear.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.view.window?.makeFirstResponder(self.tableView)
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
        onConnectionStateChanged?(false)
        session = nil
        storages = []
        items = []
        allItems = []
        titleLabel.stringValue = "Android Device"
        setWindowTitle("Android Device")
        storagePopup.removeAllItems()
        storagePopup.isHidden = true
        refreshTable(status: "Device disconnected.")
    }

    private func setBusy(_ busy: Bool) {
        isBusy = busy
        busyIndicator.isHidden = !busy
        if busy { busyIndicator.startAnimation(nil) } else { busyIndicator.stopAnimation(nil) }
        updateEmptyState()
        view.window?.toolbar?.validateVisibleItems()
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
        setBusy(true)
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
                    await MainActor.run {
                        self.setBusy(false)
                        self.showStatus("Connected to \(device.displayName), but no storage found.", isError: true)
                    }
                    return
                }
                self.storages = storages
                self.storageID = first.id
                await MainActor.run {
                    self.connected = true
                    self.onConnectionStateChanged?(true)
                    self.titleLabel.stringValue = device.displayName
                    // Window title names the current content, not the app
                    // (toolbars.md › Titles).
                    self.setWindowTitle(device.displayName)
                    self.storagePopup.removeAllItems()
                    for s in storages { self.storagePopup.addItem(withTitle: s.displayName) }
                    self.storagePopup.isHidden = storages.count < 2
                }
                self.history = ["/"]
                self.historyIndex = 0
                try await self.walk(to: "/")
            } catch {
                self.debugLog("connection failed: \(error.localizedDescription)")
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.connected = false
                    self.onConnectionStateChanged?(false)
                    self.titleLabel.stringValue = "Android Device"
                    self.setWindowTitle("Android Device")
                    self.setBusy(false)
                    let friendly: String
                    if case .kalam(let type, _) = error as? MTPError, type == "ErrorMtpDetectFailed" {
                        friendly = "No device connected — plug in your phone, unlock it, and set USB to File Transfer."
                    } else {
                        friendly = "Connection failed: \(error.localizedDescription)"
                    }
                    self.showStatus(friendly, isError: true)
                    self.updateEmptyState()
                }
            }
        }
    }

    func walk(to path: String, keepSearch: Bool = false) async throws {
        guard let session else { return }
        await MainActor.run { self.setBusy(true) }
        let entries = try await session.walk(storageID: storageID, path: path, skipHidden: true)
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        let loaded = entries.map { e -> PaneItem in
            let modified = e.modifiedDate.map { formatter.string(from: $0) } ?? ""
            return PaneItem(
                name: e.name, path: e.path, isFolder: e.isFolder,
                sizeText: ByteCountFormatter.string(fromByteCount: e.size, countStyle: .binary),
                modifiedText: modified, sizeBytes: e.size, modified: e.modifiedDate)
        }
        debugLog("walk(\(path)) -> \(loaded.count) entries")
        await MainActor.run { [weak self] in
            guard let self else { return }
            self.currentPath = path
            self.onPathChanged?()
            self.pathField.stringValue = path
            self.allItems = self.applySort(loaded)
            if !keepSearch { self.searchField.stringValue = "" }
            self.applyFilter()
            self.setBusy(false)
            self.refreshTable()
            self.runPromiseSelfTestIfEnabled()
        }
    }

    override func resortItems() {
        allItems = applySort(allItems)
        applyFilter()
    }

    private func applyFilter() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            items = allItems
        } else {
            items = allItems.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField, field === searchField else { return }
        applyFilter()
        refreshTable()
    }

    /// Set by MainViewController: Esc in the expanded search field
    /// collapses it back to the magnifier button.
    var onSearchEscape: (() -> Void)?

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation) {
            onSearchEscape?()
            return true
        }
        return false
    }

    func clearSearchAndCollapse() {
        searchField.stringValue = ""
        applyFilter()
        refreshTable()
    }

    /// Empty/disconnected guidance shown in place of the table
    /// (loading/feedback: show something immediately, invite the next action).
    private func setupEmptyState() {
        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.contentTintColor = .secondaryLabelColor
        icon.symbolConfiguration = .init(pointSize: 44, weight: .regular)
        icon.image = NSImage(systemSymbolName: "iphone.slash", accessibilityDescription: nil)
        icon.setAccessibilityLabel("No device connected")

        let title = NSTextField(labelWithString: "No device connected")
        title.font = .preferredFont(forTextStyle: .title3)
        title.alignment = .center
        title.translatesAutoresizingMaskIntoConstraints = false

        let message = NSTextField(wrappingLabelWithString:
            "Plug in your Android phone, unlock it, and set USB to File Transfer. Then connect.")
        message.font = .preferredFont(forTextStyle: .callout)
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        message.translatesAutoresizingMaskIntoConstraints = false
        message.widthAnchor.constraint(lessThanOrEqualToConstant: 380).isActive = true

        let button = NSButton(title: "Connect", target: self, action: #selector(handleConnect))
        button.bezelStyle = .rounded
        button.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [icon, title, message, button])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isHidden = true
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        emptyView = stack
        emptyIcon = icon
        emptyTitle = title
        emptyMessage = message
        emptyConnectButton = button
    }

    private func updateEmptyState() {
        guard let emptyView, let emptyTitle, let emptyMessage, let emptyConnectButton,
              let contentScrollView else { return }
        // Pane title always duplicates the window title (hidden in
        // loadView). The path field is meaningless without a device,
        // and the status line repeats the empty-state message: hide
        // both while disconnected / empty.
        titleLabel.isHidden = true
        pathField.isHidden = !connected
        // Header row earns its height only for the storage picker
        // (multi-storage devices). Busy state no longer toggles it:
        // the spinner overlays the path row, so navigation causes
        // no layout shift/flash.
        updateHeaderVisibility(showingContent: !storagePopup.isHidden)
        if !connected && !isBusy {
            emptyIcon?.image = NSImage(systemSymbolName: "iphone.slash", accessibilityDescription: nil)
            emptyTitle.stringValue = "No device connected"
            emptyMessage.stringValue = "Plug in your Android phone, unlock it, and set USB to File Transfer. Then connect."
            emptyConnectButton.isHidden = false
            emptyView.isHidden = false
            contentScrollView.isHidden = true
        } else if connected && !isBusy && items.isEmpty {
            emptyIcon?.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            emptyTitle.stringValue = searchField.stringValue.isEmpty
                ? "This folder is empty" : "No matches"
            emptyMessage.stringValue = searchField.stringValue.isEmpty
                ? "Upload files with the Upload button, or drag files in from Finder."
                : "Nothing in this folder matches your search."
            emptyConnectButton.isHidden = true
            emptyView.isHidden = false
            contentScrollView.isHidden = true
        } else {
            emptyView.isHidden = true
            contentScrollView.isHidden = false
        }
        statusLabel.isHidden = !emptyView.isHidden
    }

    override func reload() {
        guard connected else { connect(); return }
        let path = currentPath
        Task { [weak self] in
            guard let self else { return }
            do { try await self.walk(to: path, keepSearch: true) }
            catch { await MainActor.run {
                self.setBusy(false)
                self.showStatus("Refresh failed: \(error.localizedDescription)", isError: true)
            } }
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

    @objc func handleBack() {
        guard connected, historyIndex > 0 else { return }
        historyIndex -= 1
        navigate(to: history[historyIndex], pushHistory: false)
    }

    @objc func handleForward() {
        guard connected, historyIndex < history.count - 1 else { return }
        historyIndex += 1
        navigate(to: history[historyIndex], pushHistory: false)
    }

    private func navigate(to path: String, pushHistory: Bool = true) {
        if pushHistory && path != currentPath {
            history = Array(history[...historyIndex]) + [path]
            historyIndex += 1
        }
        Task { [weak self] in
            guard let self else { return }
            do { try await self.walk(to: path) }
            catch { await MainActor.run {
                self.setBusy(false)
                self.showStatus("Open failed: \(error.localizedDescription)", isError: true)
            } }
        }
    }

    @objc private func storageChanged() {
        let index = storagePopup.indexOfSelectedItem
        guard index >= 0, index < storages.count else { return }
        storageID = storages[index].id
        history = ["/"]
        historyIndex = 0
        navigate(to: "/", pushHistory: false)
    }

    override func selectionChanged() {
        view.window?.toolbar?.validateVisibleItems()
    }

    override func refreshTable(status: String? = nil) {
        super.refreshTable(status: status)
        if status != nil { statusLabel.textColor = .secondaryLabelColor }
        selectionChanged()
        updateEmptyState()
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
        guard connected, let session else { return nil }
        // File promise: Finder/Desktop drops trigger a real download of
        // the item to the promised URL (see DeviceFilePromiseHandler).
        // Routed through the transfer coordinator for progress + queueing.
        let handler = DeviceFilePromiseHandler(
            session: session, storageID: storageID, devicePath: item.path,
            fileName: item.name, isFolder: item.isFolder,
            transferEnqueuer: transferEnqueuer)
        activePromiseHandlers.insert(handler)
        handler.onFinish = { [weak self] finished in
            self?.activePromiseHandlers.remove(finished)
        }
        let provider = NSFilePromiseProvider(fileType: handler.fileType, delegate: handler)
        provider.userInfo = handler
        return provider
    }

    /// Dev self-test (OPENMTP_PROMISE_SELFTEST=1): exercises the promise
    /// write path against the current session without a Finder drag.
    private func runPromiseSelfTestIfEnabled() {
        guard ProcessInfo.processInfo.environment["OPENMTP_PROMISE_SELFTEST"] == "1",
              !didPromiseSelfTest, connected, let session,
              let item = allItems.first(where: { !$0.isFolder }) else { return }
        didPromiseSelfTest = true
        let handler = DeviceFilePromiseHandler(
            session: session, storageID: storageID, devicePath: item.path,
            fileName: item.name, isFolder: item.isFolder,
            transferEnqueuer: transferEnqueuer)
        activePromiseHandlers.insert(handler)
        handler.onFinish = { [weak self] finished in
            self?.activePromiseHandlers.remove(finished)
        }
        let provider = NSFilePromiseProvider(fileType: handler.fileType, delegate: handler)
        provider.userInfo = handler
        let name = handler.filePromiseProvider(provider, fileNameForType: handler.fileType)
        let destDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openmtp-promise-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let dest = destDir.appendingPathComponent(name)
        handler.filePromiseProvider(provider, writePromiseTo: dest) { error in
            let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int) ?? -1
            FileHandle.standardError.write(Data(
                "[OpenMTPNative] PROMISE_SELFTEST name=\(name) error=\(String(describing: error)) exists=\(FileManager.default.fileExists(atPath: dest.path)) size=\(size)\n".utf8))
        }
    }

    override func canAcceptDrop(_ info: NSDraggingInfo, on item: PaneItem?) -> Bool {
        // Accept Finder file URLs only (device items drag *out* via
        // NSFilePromiseProvider; see pasteboardWriter).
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
