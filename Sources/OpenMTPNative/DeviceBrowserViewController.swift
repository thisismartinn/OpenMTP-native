import AppKit
import Foundation
import KalamBridge
import MTPDomain

/// Single-device Finder-style browser controller managing device connection,
/// USB hotplug watching, navigation history, sorting, search filtering,
/// inline rename, file operations, context menus, and drag-and-drop transfers.
@MainActor
final class DeviceBrowserViewController: NSViewController,
    NSTableViewDataSource,
    NSTableViewDelegate,
    NSMenuDelegate,
    NSTextFieldDelegate
{
    struct DisconnectNotice: Equatable {
        var symbol: String
        var title: String
        var message: String
        var isError: Bool
    }

    enum ConnectionState: Equatable {
        case connecting
        case disconnected(DisconnectNotice)
        case connected(DeviceHardwareInfo)
    }

    // MARK: Persistence keys

    private enum DefaultsKey {
        static let downloadFolder = "OpenMTPNative.downloadFolder"
        static let showHiddenFiles = "OpenMTPNative.showHiddenFiles"
        static let showsPathBar = "OpenMTPNative.showsPathBar"
        static let showsStatusBar = "OpenMTPNative.showsStatusBar"
        static let tableAutosave = "OpenMTPNative.DeviceBrowser.v2"
    }

    // MARK: Dependencies & state

    let coordinator = TransferCoordinator()
    let tableView = BrowserTableView()
    private let scrollView = NSScrollView()
    private let emptyStateView = EmptyStateView()
    private let pathBar = PathBarView()
    private let statusBar = StatusBarView()
    private let transferBar = TransferBarView()
    private let contextMenu = NSMenu()

    nonisolated private let usbWatcher = USBDeviceWatcher()
    private var watcherGeneration = 0
    private var connectionGeneration = 0
    private var navigationGeneration = 0
    private var navigationTask: Task<Void, Never>?
    private var transferDismissToken = 0

    private var session: MTPDeviceSession?
    private(set) var connectionState: ConnectionState = .connecting
    private(set) var storages: [MTPStorage] = []
    private(set) var selectedStorageIndex = 0
    private var deviceInfo: DeviceHardwareInfo?

    private var history = NavigationHistory()
    private var allItems: [PaneItem] = []
    private(set) var items: [PaneItem] = []
    private(set) var sortKey: BrowserSortKey = .name
    private(set) var sortAscending = true
    private(set) var searchQuery = ""

    private var inlineEditingRow: Int?
    private var inlineEditingItem: PaneItem?
    private var isCompletingInlineEdit = false

    private var infoPanel: InfoPanelController?
    private var activePromiseHandlers: Set<DeviceFilePromiseHandler> = []
    private var didPromiseSelfTest = false
    private var didShutdown = false
    private var connectInFlight = false

    private var pathBarHeightConstraint: NSLayoutConstraint?
    private var statusBarHeightConstraint: NSLayoutConstraint?

    // MARK: User preferences

    private(set) var showHiddenFiles: Bool = UserDefaults.standard.bool(forKey: DefaultsKey.showHiddenFiles)
    private(set) var showsPathBar: Bool = {
        if UserDefaults.standard.object(forKey: DefaultsKey.showsPathBar) == nil { return true }
        return UserDefaults.standard.bool(forKey: DefaultsKey.showsPathBar)
    }()
    private(set) var showsStatusBar: Bool = {
        if UserDefaults.standard.object(forKey: DefaultsKey.showsStatusBar) == nil { return true }
        return UserDefaults.standard.bool(forKey: DefaultsKey.showsStatusBar)
    }()
    private(set) var downloadDirectory: URL = {
        if let saved = UserDefaults.standard.string(forKey: DefaultsKey.downloadFolder),
           FileManager.default.fileExists(atPath: saved) {
            return URL(fileURLWithPath: saved)
        }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
    }()

    // MARK: Callbacks to MainWindowController

    var onConnectionStateChanged: ((Bool) -> Void)?
    var onBrowserStateChanged: (() -> Void)?
    var onNavigationCommitted: (() -> Void)?
    var onSearchRequested: (() -> Void)?

    // MARK: Derived state

    var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    var isConnecting: Bool {
        if case .connecting = connectionState { return true }
        return false
    }

    var hasActiveTransfer: Bool {
        coordinator.state.isActive
    }

    var currentStorage: MTPStorage? {
        guard selectedStorageIndex >= 0, selectedStorageIndex < storages.count else { return nil }
        return storages[selectedStorageIndex]
    }

    var storageID: UInt32 {
        currentStorage?.id ?? 0
    }

    var deviceName: String {
        deviceInfo?.displayName ?? "Android Device"
    }

    var currentDevicePath: String {
        history.currentPath
    }

    var canGoBack: Bool {
        isConnected && history.canGoBack
    }

    var canGoForward: Bool {
        isConnected && history.canGoForward
    }

    var canGoUp: Bool {
        isConnected && history.currentPath != "/"
    }

    var selectedItems: [PaneItem] {
        tableView.selectedRowIndexes.compactMap { $0 < items.count ? items[$0] : nil }
    }

    var hasSelection: Bool {
        !tableView.selectedRowIndexes.isEmpty
    }

    var displayTitle: String {
        guard isConnected else { return "OpenMTP Native" }
        if history.currentPath == "/" {
            return currentStorage?.displayName ?? deviceName
        }
        return (history.currentPath as NSString).lastPathComponent
    }

    var displaySubtitle: String {
        guard isConnected else { return "" }
        return deviceName
    }

    private var useMockDevice: Bool {
        ProcessInfo.processInfo.environment["OPENMTP_USE_MOCK_DEVICE"] == "1"
    }

    private func debugLog(_ message: String) {
        if ProcessInfo.processInfo.environment["OPENMTP_DEBUG"] == "1" {
            FileHandle.standardError.write(Data("[OpenMTPNative] \(message)\n".utf8))
        }
    }

    // MARK: Lifecycle

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        configureTable()

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        root.addSubview(scrollView)

        emptyStateView.onConnect = { [weak self] in self?.handleConnect() }
        root.addSubview(emptyStateView)

        pathBar.onNavigate = { [weak self] path in self?.navigate(to: path) }
        pathBar.onStorageSelected = { [weak self] index in self?.selectStorage(at: index) }
        pathBar.onDropFiles = { [weak self] urls, destPath in
            self?.uploadURLs(urls, into: destPath)
        }
        pathBar.onCrumbAction = { [weak self] action, targetPath in
            guard let self else { return }
            switch action {
            case .open:
                self.navigate(to: targetPath)
            case .copyPath:
                self.copyStringToPasteboard(targetPath)
                self.statusBar.showMessage("Copied path “\(targetPath)”")
            case .uploadHere:
                self.presentUploadPanel(into: targetPath)
            }
        }

        transferBar.onCancel = { [weak self] in self?.coordinator.cancelActive() }
        transferBar.onDismiss = { [weak self] in self?.coordinator.dismiss() }
        transferBar.onRevealDownload = { path in
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
        }

        let bottomContainer = NSView()
        bottomContainer.translatesAutoresizingMaskIntoConstraints = false
        bottomContainer.addSubview(pathBar)
        bottomContainer.addSubview(statusBar)
        bottomContainer.addSubview(transferBar)
        root.addSubview(bottomContainer)

        let pathHeight = pathBar.heightAnchor.constraint(equalToConstant: 26)
        let statusHeight = statusBar.heightAnchor.constraint(equalToConstant: 22)
        pathBarHeightConstraint = pathHeight
        statusBarHeightConstraint = statusHeight

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomContainer.topAnchor),

            emptyStateView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            emptyStateView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            emptyStateView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            emptyStateView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),

            bottomContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            pathBar.topAnchor.constraint(equalTo: bottomContainer.topAnchor),
            pathBar.leadingAnchor.constraint(equalTo: bottomContainer.leadingAnchor),
            pathBar.trailingAnchor.constraint(equalTo: bottomContainer.trailingAnchor),
            pathHeight,

            statusBar.topAnchor.constraint(equalTo: pathBar.bottomAnchor),
            statusBar.leadingAnchor.constraint(equalTo: bottomContainer.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: bottomContainer.trailingAnchor),
            statusHeight,

            transferBar.topAnchor.constraint(equalTo: statusBar.bottomAnchor),
            transferBar.leadingAnchor.constraint(equalTo: bottomContainer.leadingAnchor),
            transferBar.trailingAnchor.constraint(equalTo: bottomContainer.trailingAnchor),
            transferBar.bottomAnchor.constraint(equalTo: bottomContainer.bottomAnchor),
        ])

        coordinator.onStateChange = { [weak self] state in
            Task { @MainActor [weak self] in
                self?.applyTransferState(state)
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        applyChromeVisibility()
        emptyStateView.apply(.connecting)
        connect(force: false)
        if !useMockDevice {
            startUSBWatcher()
        }
    }

    func shutdown(waitForDispose: Bool = false) {
        guard !didShutdown else { return }
        didShutdown = true
        usbWatcher.stop()
        navigationTask?.cancel()
        navigationTask = nil
        coordinator.cancelAll(reason: "Shutting down")
        infoPanel?.close()
        infoPanel = nil
        if let activeSession = session {
            session = nil
            if waitForDispose {
                let sem = DispatchSemaphore(value: 0)
                Task.detached {
                    _ = try? await activeSession.dispose()
                    sem.signal()
                }
                _ = sem.wait(timeout: .now() + 0.5)
            } else {
                Task.detached {
                    _ = try? await activeSession.dispose()
                }
            }
        }
    }

    // MARK: Table configuration

    private func configureTable() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleDoubleClick)
        tableView.onRename = { [weak self] in self?.renameSelected() }
        tableView.onOpen = { [weak self] in self?.openSelectedItem() }

        tableView.style = .inset
        tableView.rowHeight = 24
        tableView.intercellSpacing = NSSize(width: 8, height: 0)
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle

        tableView.registerForDraggedTypes([.fileURL])
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)
        tableView.setDraggingSourceOperationMask([], forLocal: true)

        func addColumn(
            _ key: BrowserSortKey,
            title: String,
            width: CGFloat,
            minWidth: CGFloat,
            alignment: NSTextAlignment = .left,
            resizesWithWindow: Bool = false
        ) {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key.rawValue))
            column.title = title
            column.width = width
            column.minWidth = minWidth
            column.headerCell.alignment = alignment
            column.sortDescriptorPrototype = NSSortDescriptor(key: key.rawValue, ascending: true)
            column.resizingMask = resizesWithWindow
                ? [.autoresizingMask, .userResizingMask]
                : [.userResizingMask]
            tableView.addTableColumn(column)
        }

        addColumn(.name, title: "Name", width: 340, minWidth: 140, resizesWithWindow: true)
        addColumn(.modified, title: "Date Modified", width: 165, minWidth: 110)
        addColumn(.size, title: "Size", width: 92, minWidth: 68, alignment: .right)
        addColumn(.kind, title: "Kind", width: 120, minWidth: 80)

        // Autosave must be enabled AFTER all columns are added so AppKit
        // restores widths cleanly against the matching column identifiers.
        tableView.autosaveName = DefaultsKey.tableAutosave
        tableView.autosaveTableColumns = true
        tableView.sortDescriptors = [NSSortDescriptor(key: sortKey.rawValue, ascending: sortAscending)]

        contextMenu.delegate = self
        contextMenu.autoenablesItems = false
        tableView.menu = contextMenu
    }

    // MARK: USB watcher & connection lifecycle

    private func startUSBWatcher() {
        usbWatcher.start { [weak self] present in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.watcherGeneration += 1
                let gen = self.watcherGeneration
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard gen == self.watcherGeneration else { return }
                if present {
                    if !self.isConnected && !self.connectInFlight {
                        self.debugLog("USB watcher: device present -> auto-connect")
                        self.connect(force: false)
                    }
                } else if self.isConnected {
                    self.debugLog("USB watcher: device removed -> marking disconnected")
                    self.markDisconnected(
                        notice: DisconnectNotice(
                            symbol: "iphone.slash",
                            title: "Device disconnected",
                            message: "Plug in your Android phone, unlock it, and set USB to File Transfer.",
                            isError: false))
                }
            }
        }
    }

    private func makeSession() throws -> MTPDeviceSession {
        if useMockDevice {
            return MockMTPDeviceSession()
        }
        return try KalamSession()
    }

    @objc func handleConnect() {
        connect(force: true)
    }

    func connect(force: Bool = false) {
        if isConnected && !force { return }
        if connectInFlight && !force { return }

        connectInFlight = true
        cancelInlineRename()
        navigationTask?.cancel()
        navigationTask = nil
        navigationGeneration += 1
        connectionGeneration += 1
        let connGen = connectionGeneration

        let wasConnected = isConnected
        connectionState = .connecting
        if wasConnected {
            coordinator.cancelAll(reason: "Reconnecting…")
            infoPanel?.close()
            infoPanel = nil
            onConnectionStateChanged?(false)
        }

        items = []
        allItems = []
        storages = []
        selectedStorageIndex = 0
        deviceInfo = nil
        history.reset(to: "/")
        searchQuery = ""
        tableView.reloadData()
        applyChromeVisibility()
        emptyStateView.apply(.connecting)
        onBrowserStateChanged?()

        let previousSession = session
        session = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if connGen == self.connectionGeneration {
                    self.connectInFlight = false
                }
            }
            if let previousSession {
                _ = try? await previousSession.dispose()
            }
            guard connGen == self.connectionGeneration else { return }

            do {
                let newSession = try self.makeSession()
                let hardware = try await newSession.initialize()
                guard connGen == self.connectionGeneration else {
                    _ = try? await newSession.dispose()
                    return
                }
                let fetchedStorages = try await newSession.fetchStorages()
                guard connGen == self.connectionGeneration else {
                    _ = try? await newSession.dispose()
                    return
                }
                guard !fetchedStorages.isEmpty else {
                    _ = try? await newSession.dispose()
                    self.markDisconnected(
                        notice: DisconnectNotice(
                            symbol: "internaldrive",
                            title: "No storage available",
                            message: "Connected to \(hardware.displayName), but no storage volume was exposed. Unlock your phone and switch USB to File Transfer.",
                            isError: true))
                    return
                }

                self.session = newSession
                self.deviceInfo = hardware
                self.storages = fetchedStorages
                self.selectedStorageIndex = 0
                self.history.reset(to: "/")
                self.connectionState = .connected(hardware)

                let rootEntries = try await newSession.walk(
                    storageID: fetchedStorages[0].id,
                    path: "/",
                    skipHidden: !self.showHiddenFiles)
                guard connGen == self.connectionGeneration else { return }

                self.allItems = self.applySort(rootEntries.map(PaneItem.init(entry:)))
                self.applyFilter()
                self.tableView.reloadData()
                self.scrollToTop()
                self.applyChromeVisibility()
                self.updateBottomBars()
                self.updateEmptyState()
                self.onConnectionStateChanged?(true)
                self.onBrowserStateChanged?()
                self.view.window?.makeFirstResponder(self.tableView)
                self.runPromiseSelfTestIfEnabled()
            } catch {
                guard connGen == self.connectionGeneration else { return }
                self.debugLog("connection failed: \(error.localizedDescription)")
                self.markDisconnected(notice: Self.notice(for: error))
            }
        }
    }

    private func markDisconnected(notice: DisconnectNotice) {
        let oldSession = session
        session = nil
        if let oldSession {
            Task.detached {
                _ = try? await oldSession.dispose()
            }
        }

        cancelInlineRename()
        navigationTask?.cancel()
        navigationTask = nil
        navigationGeneration += 1
        coordinator.cancelAll(reason: "Device disconnected")

        infoPanel?.close()
        infoPanel = nil

        let wasConnected = isConnected
        connectionState = .disconnected(notice)
        deviceInfo = nil
        storages = []
        selectedStorageIndex = 0
        history.reset(to: "/")
        searchQuery = ""
        allItems = []
        items = []

        tableView.reloadData()
        statusBar.setBusy(false)
        applyChromeVisibility()
        emptyStateView.apply(.disconnected(
            symbol: notice.symbol,
            title: notice.title,
            message: notice.message,
            isError: notice.isError))

        if wasConnected {
            onConnectionStateChanged?(false)
        }
        onBrowserStateChanged?()
    }

    private static func notice(for error: Error) -> DisconnectNotice {
        guard let mtpError = error as? MTPError else {
            return DisconnectNotice(
                symbol: "exclamationmark.triangle",
                title: "Couldn’t connect",
                message: error.localizedDescription,
                isError: true)
        }
        switch mtpError {
        case let .kalam(type, _):
            switch type {
            case "ErrorMtpDetectFailed":
                return DisconnectNotice(
                    symbol: "iphone.slash",
                    title: "No device connected",
                    message: "Plug in your Android phone, unlock it, and set USB to File Transfer.",
                    isError: false)
            case "ErrorDeviceLocked":
                return DisconnectNotice(
                    symbol: "lock.iphone",
                    title: "Device is locked",
                    message: mtpError.friendlyDescription,
                    isError: true)
            case "ErrorAllowStorageAccess":
                return DisconnectNotice(
                    symbol: "hand.raised.circle",
                    title: "Allow access on your phone",
                    message: mtpError.friendlyDescription,
                    isError: true)
            case "ErrorMtpLockExists":
                return DisconnectNotice(
                    symbol: "cable.connector.slash",
                    title: "USB connection busy",
                    message: mtpError.friendlyDescription,
                    isError: true)
            case "ErrorNoStorage":
                return DisconnectNotice(
                    symbol: "internaldrive",
                    title: "No storage available",
                    message: mtpError.friendlyDescription,
                    isError: true)
            default:
                return DisconnectNotice(
                    symbol: "exclamationmark.triangle",
                    title: "Couldn’t connect",
                    message: mtpError.friendlyDescription,
                    isError: true)
            }
        default:
            return DisconnectNotice(
                symbol: "exclamationmark.triangle",
                title: "Couldn’t connect",
                message: mtpError.friendlyDescription,
                isError: true)
        }
    }

    // MARK: Navigation & reload

    private enum NavigationAction {
        case push(String, keepSearch: Bool)
        case back
        case forward
        case up
        case selectStorage(Int)
        case reload(selectPath: String?)
    }

    func navigate(to path: String) {
        let normalized = NavigationHistory.normalizePath(path)
        guard isConnected, normalized != history.currentPath else { return }
        performNavigation(.push(normalized, keepSearch: false))
    }

    func handleBack() {
        guard canGoBack else { return }
        performNavigation(.back)
    }

    func handleForward() {
        guard canGoForward else { return }
        performNavigation(.forward)
    }

    func handleUp() {
        guard canGoUp else { return }
        performNavigation(.up)
    }

    func selectStorage(at index: Int) {
        guard isConnected, index >= 0, index < storages.count else { return }
        if index == selectedStorageIndex && history.currentPath == "/" {
            reload()
            return
        }
        performNavigation(.selectStorage(index))
    }

    func reload(selectingPath: String? = nil) {
        guard isConnected else {
            connect(force: true)
            return
        }
        performNavigation(.reload(selectPath: selectingPath))
    }

    func goToFolder() {
        guard isConnected, let window = view.window else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let path = await SheetPrompts.promptGoToFolder(
                for: window,
                currentPath: self.history.currentPath) else { return }
            self.navigate(to: path)
        }
    }

    private func performNavigation(_ action: NavigationAction) {
        guard isConnected, let session else { return }
        cancelInlineRename()

        let targetStorageIdx: Int
        let targetPath: String
        let childToSelectAfterParentLoad: String?
        let shouldClearSearch: Bool

        switch action {
        case let .push(path, keepSearch):
            targetStorageIdx = selectedStorageIndex
            targetPath = path
            childToSelectAfterParentLoad = nil
            shouldClearSearch = !keepSearch
        case .back:
            guard let backPath = history.backTarget else { return }
            targetStorageIdx = selectedStorageIndex
            targetPath = backPath
            childToSelectAfterParentLoad = Self.directChildPath(of: backPath, leadingTo: history.currentPath)
            shouldClearSearch = true
        case .forward:
            guard let forwardPath = history.forwardTarget else { return }
            targetStorageIdx = selectedStorageIndex
            targetPath = forwardPath
            childToSelectAfterParentLoad = nil
            shouldClearSearch = true
        case .up:
            guard let parent = NavigationHistory.parentPath(of: history.currentPath) else { return }
            targetStorageIdx = selectedStorageIndex
            targetPath = parent
            childToSelectAfterParentLoad = history.currentPath
            shouldClearSearch = true
        case let .selectStorage(index):
            targetStorageIdx = index
            targetPath = "/"
            childToSelectAfterParentLoad = nil
            shouldClearSearch = true
        case .reload:
            targetStorageIdx = selectedStorageIndex
            targetPath = history.currentPath
            childToSelectAfterParentLoad = nil
            shouldClearSearch = false
        }

        guard targetStorageIdx >= 0, targetStorageIdx < storages.count else { return }
        let targetSID = storages[targetStorageIdx].id

        navigationTask?.cancel()
        navigationGeneration += 1
        let gen = navigationGeneration
        statusBar.setBusy(true)

        let savedSelection = Set(selectedItems.map(\.path))
        let savedScrollOrigin = scrollView.contentView.bounds.origin

        navigationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                if case .reload = action {
                    if let updated = try? await session.fetchStorages(), !updated.isEmpty {
                        guard !Task.isCancelled, gen == self.navigationGeneration else { return }
                        self.storages = updated
                        if let matched = updated.firstIndex(where: { $0.id == targetSID }) {
                            self.selectedStorageIndex = matched
                        }
                    }
                }

                let entries = try await session.walk(
                    storageID: targetSID,
                    path: targetPath,
                    skipHidden: !self.showHiddenFiles)
                guard !Task.isCancelled, gen == self.navigationGeneration, self.isConnected else { return }

                switch action {
                case .push:
                    self.history.commitPush(targetPath)
                case .back:
                    self.history.commitBack()
                case .forward:
                    self.history.commitForward()
                case .up:
                    self.history.commitPush(targetPath)
                case let .selectStorage(idx):
                    self.selectedStorageIndex = idx
                    self.history.reset(to: "/")
                case .reload:
                    break
                }

                if shouldClearSearch && !self.searchQuery.isEmpty {
                    self.searchQuery = ""
                }

                self.allItems = self.applySort(entries.map(PaneItem.init(entry:)))
                self.applyFilter()
                self.tableView.reloadData()

                switch action {
                case let .reload(selectPath):
                    if let selectPath,
                       let idx = self.items.firstIndex(where: { $0.path == selectPath }) {
                        self.tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
                        self.tableView.scrollRowToVisible(idx)
                    } else {
                        self.restoreSelection(savedSelection)
                        self.scrollView.contentView.scroll(to: savedScrollOrigin)
                        self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
                    }
                case .back, .up:
                    if let childPath = childToSelectAfterParentLoad,
                       let idx = self.items.firstIndex(where: { $0.path == childPath }) {
                        self.tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
                        self.tableView.scrollRowToVisible(idx)
                    } else {
                        self.tableView.deselectAll(nil)
                        self.scrollToTop()
                    }
                case .push, .forward, .selectStorage:
                    self.tableView.deselectAll(nil)
                    self.scrollToTop()
                }

                self.statusBar.setBusy(false)
                self.updateBottomBars()
                self.updateEmptyState()
                if shouldClearSearch {
                    self.onNavigationCommitted?()
                }
                self.onBrowserStateChanged?()
            } catch is CancellationError {
                return
            } catch {
                guard gen == self.navigationGeneration else { return }
                self.statusBar.setBusy(false)
                if let mtpError = error as? MTPError, mtpError.isDisconnectError {
                    self.markDisconnected(notice: Self.notice(for: mtpError))
                } else {
                    let message = (error as? MTPError)?.friendlyDescription ?? error.localizedDescription
                    self.statusBar.showMessage(message, isError: true)
                }
            }
        }
    }

    private static func directChildPath(of parent: String, leadingTo descendant: String) -> String? {
        let normParent = NavigationHistory.normalizePath(parent)
        let normDescendant = NavigationHistory.normalizePath(descendant)
        let prefix = normParent == "/" ? "/" : normParent + "/"
        guard normDescendant.hasPrefix(prefix) else { return nil }
        let remainder = normDescendant.dropFirst(prefix.count)
        guard let first = remainder.split(separator: "/").first else { return nil }
        return NavigationHistory.childPath(parent: normParent, name: String(first))
    }

    // MARK: Search & sort

    func setSearchQuery(_ query: String) {
        guard searchQuery != query else { return }
        searchQuery = query
        let selected = Set(selectedItems.map(\.path))
        applyFilter()
        tableView.reloadData()
        restoreSelection(selected)
        updateBottomBars()
        updateEmptyState()
        onBrowserStateChanged?()
    }

    func setSort(_ key: BrowserSortKey, ascending: Bool? = nil) {
        cancelInlineRename()
        if let ascending {
            sortAscending = ascending
        } else if sortKey == key {
            sortAscending.toggle()
        } else {
            sortAscending = true
        }
        sortKey = key
        tableView.sortDescriptors = [NSSortDescriptor(key: key.rawValue, ascending: sortAscending)]
        resortAndReload()
    }

    func setSortOrder(ascending: Bool) {
        setSort(sortKey, ascending: ascending)
    }

    private func resortAndReload() {
        let selected = Set(selectedItems.map(\.path))
        allItems = applySort(allItems)
        applyFilter()
        tableView.reloadData()
        restoreSelection(selected)
        updateBottomBars()
        onBrowserStateChanged?()
    }

    private func applySort(_ source: [PaneItem]) -> [PaneItem] {
        PaneItem.sortedFoldersFirst(source, key: sortKey, ascending: sortAscending)
    }

    private func applyFilter() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            items = allItems
        } else {
            items = allItems.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    private func restoreSelection(_ paths: Set<String>) {
        guard !paths.isEmpty else { return }
        let indexes = IndexSet(items.enumerated().compactMap {
            paths.contains($0.element.path) ? $0.offset : nil
        })
        tableView.selectRowIndexes(indexes, byExtendingSelection: false)
    }

    private func scrollToTop() {
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: View preferences

    func toggleShowHiddenFiles() {
        showHiddenFiles.toggle()
        UserDefaults.standard.set(showHiddenFiles, forKey: DefaultsKey.showHiddenFiles)
        if isConnected {
            reload()
        }
    }

    func togglePathBar() {
        showsPathBar.toggle()
        UserDefaults.standard.set(showsPathBar, forKey: DefaultsKey.showsPathBar)
        applyChromeVisibility()
    }

    func toggleStatusBar() {
        showsStatusBar.toggle()
        UserDefaults.standard.set(showsStatusBar, forKey: DefaultsKey.showsStatusBar)
        applyChromeVisibility()
    }

    private func applyChromeVisibility() {
        let showPath = isConnected && showsPathBar
        let showStatus = isConnected && showsStatusBar
        pathBar.isHidden = !showPath
        statusBar.isHidden = !showStatus
        pathBarHeightConstraint?.constant = showPath ? 26 : 0
        statusBarHeightConstraint?.constant = showStatus ? 22 : 0
    }

    private func updateBottomBars() {
        pathBar.update(
            path: history.currentPath,
            storages: storages,
            selectedStorageIndex: selectedStorageIndex,
            connected: isConnected)
        pathBar.toolTip = isConnected ? "\(deviceName):\(history.currentPath)" : nil
        statusBar.setDefaultText(defaultStatusText())
    }

    private func updateEmptyState() {
        guard isConnected else {
            if case .connecting = connectionState {
                emptyStateView.apply(.connecting)
            } else if case let .disconnected(notice) = connectionState {
                emptyStateView.apply(.disconnected(
                    symbol: notice.symbol,
                    title: notice.title,
                    message: notice.message,
                    isError: notice.isError))
            }
            return
        }
        if items.isEmpty {
            let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            emptyStateView.apply(.emptyFolder(isSearching: !trimmed.isEmpty, query: trimmed))
        } else {
            emptyStateView.apply(nil)
        }
    }

    private func defaultStatusText() -> String {
        guard isConnected else { return "" }
        let searching = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var text = searching
            ? "\(items.count) of \(allItems.count) items"
            : "\(items.count) item\(items.count == 1 ? "" : "s")"
        let selectedCount = tableView.selectedRowIndexes.count
        if selectedCount > 0 {
            text = "\(selectedCount) of \(items.count) selected"
        }
        if let storage = currentStorage {
            let available = ByteCountFormatter.string(
                fromByteCount: Int64(clamping: storage.freeSpace), countStyle: .file)
            text += ", \(available) available"
        }
        return text
    }

    // MARK: Transfer bar

    private func applyTransferState(_ state: TransferUIState) {
        transferDismissToken += 1
        let token = transferDismissToken
        transferBar.apply(state)
        view.needsLayout = true

        if state.isVisible && !state.isActive && !state.isError {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self, self.transferDismissToken == token else { return }
                self.coordinator.dismiss()
            }
        }
    }

    // MARK: Actions (open, upload, download, file ops, clipboard)

    @objc private func handleDoubleClick() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0, row < items.count else { return }
        let item = items[row]
        if item.isFolder {
            navigate(to: item.path)
        }
    }

    func openSelectedItem() {
        guard isConnected, selectedItems.count == 1, let item = selectedItems.first, item.isFolder else { return }
        navigate(to: item.path)
    }

    func handleUploadPanel() {
        presentUploadPanel(into: history.currentPath)
    }

    private func presentUploadPanel(into deviceDirectory: String) {
        guard isConnected, let window = view.window else {
            statusBar.showMessage("Device not connected.", isError: true)
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Upload"
        let folderName = deviceDirectory == "/"
            ? (currentStorage?.displayName ?? deviceName)
            : (deviceDirectory as NSString).lastPathComponent
        panel.message = "Choose files or folders to upload to “\(folderName)” on \(deviceName)."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, !panel.urls.isEmpty else { return }
            self.uploadURLs(panel.urls, into: deviceDirectory)
        }
    }

    private func uploadURLs(_ urls: [URL], into deviceDirectory: String) {
        guard isConnected, let session, !urls.isEmpty else { return }
        let label = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items"
        let targetStorageID = storageID
        let currentDir = history.currentPath

        coordinator.enqueue(TransferRequest(
            kind: .upload,
            label: label,
            session: session,
            storageID: targetStorageID,
            sources: urls.map(\.path),
            destination: deviceDirectory
        ) { [weak self] success in
            guard success else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isConnected, self.storageID == targetStorageID else { return }
                if self.history.currentPath == deviceDirectory || self.history.currentPath == currentDir {
                    self.reload()
                }
            }
        })
        statusBar.showMessage("Queued upload of \(label)…")
    }

    func handleDownload() {
        downloadItems(selectedItems)
    }

    private func downloadItems(_ targets: [PaneItem]) {
        guard isConnected, let session, !targets.isEmpty else { return }
        let paths = targets.map(\.path)
        let destination = downloadDirectory.path
        let label = targets.count == 1 ? targets[0].name : "\(targets.count) items"
        coordinator.enqueue(TransferRequest(
            kind: .download,
            label: label,
            session: session,
            storageID: storageID,
            sources: paths,
            destination: destination))
        statusBar.showMessage("Downloading \(label) to \(downloadDirectory.lastPathComponent)…")
    }

    func handleChooseDownloadFolder() {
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
            UserDefaults.standard.set(url.path, forKey: DefaultsKey.downloadFolder)
            self.statusBar.showMessage("Download folder: \(url.path)")
        }
    }

    func revealDownloadFolder() {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: downloadDirectory.path)
    }

    func handleGetInfo() {
        showGetInfo(for: selectedItems)
    }

    private func showGetInfo(for targets: [PaneItem]) {
        guard isConnected, !targets.isEmpty else { return }
        infoPanel?.close()
        let panel = InfoPanelController(
            items: targets,
            deviceName: deviceName,
            currentPath: history.currentPath,
            parentWindow: view.window)
        infoPanel = panel
        panel.showWindow(nil)
    }

    func createNewFolder() {
        guard isConnected, let window = view.window else { return }
        cancelInlineRename()
        let existingNames = allItems.map(\.name)
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let name = await SheetPrompts.promptNewFolder(
                for: window,
                existingNames: existingNames) else { return }
            let targetPath = NavigationHistory.childPath(parent: self.history.currentPath, name: name)
            let sid = self.storageID
            self.runDeviceMutation(errorTitle: "Could not create folder", selectAfterReload: targetPath) { session in
                try await session.makeDirectory(storageID: sid, path: targetPath)
            }
        }
    }

    func renameSelected() {
        guard isConnected, selectedItems.count == 1,
              let row = tableView.selectedRowIndexes.first,
              row >= 0, row < items.count else { return }
        cancelInlineRename()
        tableView.scrollRowToVisible(row)
        tableView.layoutSubtreeIfNeeded()

        guard let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? NameTableCellView else {
            return
        }
        let item = items[row]
        inlineEditingRow = row
        inlineEditingItem = item
        isCompletingInlineEdit = false
        let baseLen = DeviceFilenameValidator.baseNameUTF16Length(for: item.name, isFolder: item.isFolder)
        cell.beginInlineRename(baseNameUTF16Length: baseLen, delegate: self)
    }

    private func cancelInlineRename() {
        guard let row = inlineEditingRow, let item = inlineEditingItem else { return }
        isCompletingInlineEdit = true
        if row < tableView.numberOfRows,
           let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? NameTableCellView {
            cell.endInlineRename(revertTo: item.name)
        }
        inlineEditingRow = nil
        inlineEditingItem = nil
        isCompletingInlineEdit = false
        if let window = view.window, window.firstResponder is NSTextView {
            window.makeFirstResponder(tableView)
        }
    }

    private func commitRename(item: PaneItem, newName: String) {
        let validation = DeviceFilenameValidator.validate(
            newName,
            existingNames: allItems.map(\.name),
            ignoringCurrentName: item.name)
        switch validation {
        case let .invalid(reason):
            NSSound.beep()
            Task { @MainActor [weak self] in
                await SheetPrompts.showError(for: self?.view.window, title: "Cannot Rename", message: reason)
            }
        case let .valid(validName):
            guard validName != item.name else { return }
            let sid = storageID
            let renamedPath = NavigationHistory.childPath(parent: item.parentPath, name: validName)
            runDeviceMutation(errorTitle: "Could not rename “\(item.name)”", selectAfterReload: renamedPath) { session in
                try await session.rename(storageID: sid, path: item.path, newName: validName)
            }
        }
    }

    func deleteSelected() {
        deleteItems(selectedItems)
    }

    private func deleteItems(_ targets: [PaneItem]) {
        guard isConnected, !targets.isEmpty, let window = view.window else { return }
        cancelInlineRename()
        let paths = targets.map(\.path)
        let firstName = targets.first?.name
        let devName = deviceName
        let sid = storageID
        Task { @MainActor [weak self] in
            guard let self else { return }
            let confirmed = await SheetPrompts.confirmPermanentDelete(
                for: window,
                itemCount: paths.count,
                firstItemName: firstName,
                deviceName: devName)
            guard confirmed else { return }
            self.runDeviceMutation(errorTitle: "Could not delete", selectAfterReload: nil) { session in
                try await session.delete(storageID: sid, paths: paths)
            }
        }
    }

    private func runDeviceMutation(
        errorTitle: String,
        selectAfterReload: String?,
        _ operation: @escaping (MTPDeviceSession) async throws -> Void
    ) {
        guard isConnected, let session else {
            statusBar.showMessage("Device not connected.", isError: true)
            return
        }
        statusBar.setBusy(true)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await operation(session)
                self.reload(selectingPath: selectAfterReload)
            } catch {
                self.statusBar.setBusy(false)
                if let mtpError = error as? MTPError, mtpError.isDisconnectError {
                    self.markDisconnected(notice: Self.notice(for: mtpError))
                } else {
                    let message = (error as? MTPError)?.friendlyDescription ?? error.localizedDescription
                    await SheetPrompts.showError(for: self.view.window, title: errorTitle, message: message)
                }
            }
        }
    }

    // MARK: Clipboard

    func copySelectedNames() {
        let targets = selectedItems
        guard !targets.isEmpty else { return }
        let text = targets.map(\.name).joined(separator: "\n")
        copyStringToPasteboard(text)
        let noun = targets.count == 1 ? "“\(targets[0].name)”" : "\(targets.count) item names"
        statusBar.showMessage("Copied \(noun)")
    }

    func copySelectedPaths() {
        let targets = selectedItems
        guard !targets.isEmpty else { return }
        let text = targets.map(\.path).joined(separator: "\n")
        copyStringToPasteboard(text)
        let noun = targets.count == 1 ? "path" : "\(targets.count) paths"
        statusBar.showMessage("Copied \(noun)")
    }

    private func copyStringToPasteboard(_ string: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(string, forType: .string)
    }

    func pasteboardLocalFileURLs() -> [URL] {
        (NSPasteboard.general.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
    }

    func pasteFromClipboard() {
        guard isConnected else {
            statusBar.showMessage("Device not connected.", isError: true)
            return
        }
        let urls = pasteboardLocalFileURLs()
        guard !urls.isEmpty else {
            statusBar.showMessage("Copy files in Finder first, then press ⌘V to upload.")
            return
        }
        uploadURLs(urls, into: history.currentPath)
    }

    // MARK: NSTextFieldDelegate (inline rename)

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation) {
            cancelInlineRename()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard !isCompletingInlineEdit,
              let row = inlineEditingRow,
              let item = inlineEditingItem,
              let field = obj.object as? NSTextField else {
            return
        }
        isCompletingInlineEdit = true
        let entered = field.stringValue
        if row < tableView.numberOfRows,
           let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? NameTableCellView {
            cell.endInlineRename(revertTo: item.name)
        }
        inlineEditingRow = nil
        inlineEditingItem = nil
        isCompletingInlineEdit = false
        view.window?.makeFirstResponder(tableView)
        commitRename(item: item, newName: entered)
    }

    // MARK: NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        items.count
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard isConnected, let session, row >= 0, row < items.count else { return nil }
        let item = items[row]
        let handler = DeviceFilePromiseHandler(
            session: session,
            storageID: storageID,
            devicePath: item.path,
            fileName: item.name,
            isFolder: item.isFolder,
            transferEnqueuer: { [weak self] request in
                self?.coordinator.enqueue(request)
            })
        activePromiseHandlers.insert(handler)
        handler.onFinish = { [weak self] finished in
            self?.activePromiseHandlers.remove(finished)
        }
        let provider = NSFilePromiseProvider(fileType: handler.fileType, delegate: handler)
        provider.userInfo = handler
        return provider
    }

    func tableView(
        _ tableView: NSTableView,
        draggingSession session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        // Cancelled drag: writePromiseTo is never called, so release handlers that haven't started writing.
        if operation == [] {
            activePromiseHandlers = activePromiseHandlers.filter { $0.hasStartedWrite }
        }
    }

    // MARK: Drag destination (Finder -> Device)

    private func draggedFileURLs(from info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
    }

    func tableView(
        _ tableView: NSTableView,
        validateDrop info: NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard isConnected, !draggedFileURLs(from: info).isEmpty else { return [] }
        if row >= 0, row < items.count, items[row].isFolder {
            tableView.setDropRow(row, dropOperation: .on)
        } else {
            // Drop into the current directory: highlight the whole table instead of an insertion line.
            tableView.setDropRow(-1, dropOperation: .on)
        }
        return .copy
    }

    func tableView(
        _ tableView: NSTableView,
        acceptDrop info: NSDraggingInfo,
        row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        guard isConnected else { return false }
        let urls = draggedFileURLs(from: info)
        guard !urls.isEmpty else { return false }
        let destination: String
        if row >= 0, row < items.count, items[row].isFolder {
            destination = items[row].path
        } else {
            destination = history.currentPath
        }
        uploadURLs(urls, into: destination)
        return true
    }

    // MARK: NSTableViewDelegate

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let descriptor = tableView.sortDescriptors.first,
              let key = descriptor.key,
              let newSortKey = BrowserSortKey(rawValue: key) else { return }
        sortKey = newSortKey
        sortAscending = descriptor.ascending
        resortAndReload()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateBottomBars()
        onBrowserStateChanged?()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < items.count, let tableColumn,
              let key = BrowserSortKey(rawValue: tableColumn.identifier.rawValue) else {
            return nil
        }
        let item = items[row]
        switch key {
        case .name:
            let id = NSUserInterfaceItemIdentifier("NameCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NameTableCellView)
                ?? {
                    let view = NameTableCellView()
                    view.identifier = id
                    return view
                }()
            cell.configure(name: item.name, icon: FileIconProvider.shared.icon(for: item))
            return cell

        case .modified:
            let id = NSUserInterfaceItemIdentifier("ModifiedCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? MetadataTableCellView)
                ?? {
                    let view = MetadataTableCellView(alignment: .left, monospacedDigits: true)
                    view.identifier = id
                    return view
                }()
            cell.configure(text: item.modifiedText, toolTip: item.fullModifiedText)
            return cell

        case .size:
            let id = NSUserInterfaceItemIdentifier("SizeCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? MetadataTableCellView)
                ?? {
                    let view = MetadataTableCellView(alignment: .right, monospacedDigits: true)
                    view.identifier = id
                    return view
                }()
            cell.configure(text: item.sizeText, toolTip: item.isFolder ? nil : item.exactSizeText)
            return cell

        case .kind:
            let id = NSUserInterfaceItemIdentifier("KindCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? MetadataTableCellView)
                ?? {
                    let view = MetadataTableCellView(alignment: .left, monospacedDigits: false)
                    view.identifier = id
                    return view
                }()
            cell.configure(text: item.kindText, toolTip: nil)
            return cell
        }
    }

    // MARK: NSMenuDelegate (right-click context menu)

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === contextMenu else { return }
        menu.removeAllItems()
        guard isConnected else { return }

        let clicked = tableView.clickedRow
        if clicked >= 0 && clicked < items.count {
            if !tableView.selectedRowIndexes.contains(clicked) {
                tableView.selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
            }
            populateSelectionContextMenu(menu, items: selectedItems)
        } else {
            populateBackgroundContextMenu(menu)
        }
    }

    private func populateSelectionContextMenu(_ menu: NSMenu, items targets: [PaneItem]) {
        guard !targets.isEmpty else {
            populateBackgroundContextMenu(menu)
            return
        }

        if targets.count == 1, targets[0].isFolder {
            menu.addItem(makeMenuItem("Open", action: #selector(contextOpen)))
            menu.addItem(.separator())
        }

        menu.addItem(makeMenuItem("Download", action: #selector(contextDownload), symbol: "square.and.arrow.down"))
        menu.addItem(makeMenuItem("Get Info", action: #selector(contextGetInfo), symbol: "info.circle"))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("New Folder", action: #selector(contextNewFolder), symbol: "folder.badge.plus"))
        menu.addItem(makeMenuItem("Rename", action: #selector(contextRename), enabled: targets.count == 1))
        menu.addItem(makeMenuItem("Delete Immediately…", action: #selector(contextDelete), symbol: "trash"))
        menu.addItem(.separator())

        let copyNameTitle = targets.count == 1 ? "Copy Name" : "Copy Names"
        let copyPathTitle = targets.count == 1 ? "Copy Path" : "Copy Paths"
        menu.addItem(makeMenuItem(copyNameTitle, action: #selector(contextCopyNames), symbol: "doc.on.doc"))
        menu.addItem(makeMenuItem(copyPathTitle, action: #selector(contextCopyPaths)))
        menu.addItem(makeMenuItem("Paste", action: #selector(contextPaste), enabled: !pasteboardLocalFileURLs().isEmpty))
    }

    private func populateBackgroundContextMenu(_ menu: NSMenu) {
        menu.addItem(makeMenuItem("Upload…", action: #selector(contextUpload), symbol: "square.and.arrow.up"))
        menu.addItem(makeMenuItem("New Folder", action: #selector(contextNewFolder), symbol: "folder.badge.plus"))
        menu.addItem(makeMenuItem("Paste", action: #selector(contextPaste), enabled: !pasteboardLocalFileURLs().isEmpty))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Refresh", action: #selector(contextRefresh), symbol: "arrow.clockwise"))
        let hiddenTitle = showHiddenFiles ? "Hide Hidden Files" : "Show Hidden Files"
        menu.addItem(makeMenuItem(hiddenTitle, action: #selector(contextToggleHiddenFiles)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Choose Download Folder…", action: #selector(contextChooseDownloadFolder), symbol: "folder"))
    }

    private func makeMenuItem(
        _ title: String,
        action: Selector,
        symbol: String? = nil,
        enabled: Bool = true
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        if let symbol {
            item.image = Controls.menuImage(symbol)
        }
        return item
    }

    @objc private func contextOpen() { openSelectedItem() }
    @objc private func contextDownload() { handleDownload() }
    @objc private func contextGetInfo() { handleGetInfo() }
    @objc private func contextNewFolder() { createNewFolder() }
    @objc private func contextRename() { renameSelected() }
    @objc private func contextDelete() { deleteSelected() }
    @objc private func contextCopyNames() { copySelectedNames() }
    @objc private func contextCopyPaths() { copySelectedPaths() }
    @objc private func contextPaste() { pasteFromClipboard() }
    @objc private func contextUpload() { handleUploadPanel() }
    @objc private func contextRefresh() { reload() }
    @objc private func contextToggleHiddenFiles() { toggleShowHiddenFiles() }
    @objc private func contextChooseDownloadFolder() { handleChooseDownloadFolder() }

    // MARK: Dev promise self-test

    private func runPromiseSelfTestIfEnabled() {
        guard ProcessInfo.processInfo.environment["OPENMTP_PROMISE_SELFTEST"] == "1",
              !didPromiseSelfTest, isConnected, let session,
              let item = allItems.first(where: { !$0.isFolder }) else { return }
        didPromiseSelfTest = true
        let handler = DeviceFilePromiseHandler(
            session: session,
            storageID: storageID,
            devicePath: item.path,
            fileName: item.name,
            isFolder: item.isFolder,
            transferEnqueuer: { [weak self] request in
                self?.coordinator.enqueue(request)
            })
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
}
