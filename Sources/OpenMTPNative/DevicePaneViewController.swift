import AppKit
import Foundation
import KalamBridge
import MTPDomain

/// Device pane: browses the phone through any `MTPDeviceSession`.
/// Defaults to the in-memory mock; set `OPENMTP_USE_REAL_DEVICE=1` to talk
/// to a real device over Kalam.
final class DevicePaneViewController: BrowserPaneViewController {
    private var session: MTPDeviceSession?
    private var storages: [MTPStorage] = []
    private var storageID: UInt32 = 0
    private var currentPath = "/"
    private var connected = false

    private let connectButton = NSButton(title: "Connect", target: nil, action: nil)
    private let storagePopup = NSPopUpButton()

    private var useRealDevice: Bool {
        ProcessInfo.processInfo.environment["OPENMTP_USE_REAL_DEVICE"] == "1"
    }

    private func debugLog(_ message: String) {
        if ProcessInfo.processInfo.environment["OPENMTP_DEBUG"] == "1" {
            FileHandle.standardError.write(Data("[OpenMTPNative] \(message)\n".utf8))
        }
    }

    override func paneTitle() -> String {
        connected ? titleLabel.stringValue : "Android Device"
    }

    override func makeExtraHeaderViews() -> [NSView] {
        connectButton.bezelStyle = .rounded
        connectButton.target = self
        connectButton.action = #selector(handleConnect)
        storagePopup.target = self
        storagePopup.action = #selector(storageChanged)
        storagePopup.isHidden = true
        return [storagePopup, connectButton]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        pathField.isEditable = false
        pathField.stringValue = "/"
        statusLabel.stringValue = useRealDevice
            ? "Not connected — plug in your phone in File Transfer mode, then Connect."
            : "Mock device — press Connect."
        connect()
    }

    private func makeSession() throws -> MTPDeviceSession {
        if useRealDevice {
            return try KalamSession()
        }
        return MockMTPDeviceSession()
    }

    @objc func handleConnect() { connect() }

    func connect() {
        Task { [weak self] in
            guard let self else { return }
            do {
                let session = try self.makeSession()
                self.session = session
                let device = try await session.initialize()
                let storages = try await session.fetchStorages()
                self.debugLog("connected: \(device.displayName), storages=\(storages.count)")
                guard let first = storages.first else {
                    await MainActor.run { self.showStatus("Connected to \(device.displayName), but no storage found.") }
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
                    self.connectButton.title = "Reconnect"
                }
                try await self.walk(to: "/")
            } catch {
                self.debugLog("connection failed: \(error.localizedDescription)")
                await MainActor.run { [weak self] in
                    self?.connected = false
                    self?.titleLabel.stringValue = "Android Device"
                    self?.showStatus("Connection failed: \(error.localizedDescription)")
                }
            }
        }
    }

    func walk(to path: String) async throws {
        guard let session else { return }
        let entries = try await session.walk(storageID: storageID, path: path, skipHidden: true)
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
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
            catch { await MainActor.run { self.showStatus("Refresh failed: \(error.localizedDescription)") } }
        }
    }

    override func handleUp() {
        guard connected, currentPath != "/" else { return }
        let parent = (currentPath as NSString).deletingLastPathComponent
        let target = parent.isEmpty ? "/" : parent
        Task { [weak self] in
            guard let self else { return }
            do { try await self.walk(to: target) }
            catch { await MainActor.run { self.showStatus("Open failed: \(error.localizedDescription)") } }
        }
    }

    override func openItem(_ item: PaneItem) {
        guard item.isFolder else { return }
        Task { [weak self] in
            guard let self else { return }
            do { try await self.walk(to: item.path) }
            catch { await MainActor.run { self.showStatus("Open failed: \(error.localizedDescription)") } }
        }
    }

    @objc private func storageChanged() {
        let index = storagePopup.indexOfSelectedItem
        guard index >= 0, index < storages.count else { return }
        storageID = storages[index].id
        Task { [weak self] in
            guard let self else { return }
            do { try await self.walk(to: "/") }
            catch { await MainActor.run { self.showStatus("Open failed: \(error.localizedDescription)") } }
        }
    }

    private func showStatus(_ text: String) {
        statusLabel.stringValue = text
        statusLabel.textColor = .systemRed
    }

    override func refreshTable(status: String? = nil) {
        super.refreshTable(status: status)
        statusLabel.textColor = .secondaryLabelColor
    }
}
