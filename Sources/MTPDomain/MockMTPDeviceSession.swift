import Foundation

/// In-memory fake device: lets the whole UI run (and be tested) with no
/// phone attached. One storage ("Internal shared storage", Sid 65537 —
/// matching a real Nothing phone) and a small fixed folder tree.
public final class MockMTPDeviceSession: MTPDeviceSession, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [MTPEntry] = []
    private var nextID: UInt32 = 100

    public let hardware = DeviceHardwareInfo(
        manufacturer: "Mock", model: "Virtual Phone", deviceVersion: "1.0",
        serialNumber: "MOCK0000", vendorID: 6353, productID: 20194,
        usbProduct: "MockPhone")

    public init() {
        let now = "2026-12-14T10:00:00.000Z"
        func folder(_ id: UInt32, _ name: String, _ parent: String) -> MTPEntry {
            MTPEntry(id: id, name: name, path: parent == "/" ? "/\(name)" : "\(parent)/\(name)",
                     parentPath: parent, isFolder: true, size: 0, dateAdded: now,
                     fileExtension: "", parentID: 0)
        }
        func file(_ id: UInt32, _ name: String, _ parent: String, _ size: Int64) -> MTPEntry {
            let ext = (name as NSString).pathExtension
            return MTPEntry(id: id, name: name,
                            path: parent == "/" ? "/\(name)" : "\(parent)/\(name)",
                            parentPath: parent, isFolder: false, size: size,
                            dateAdded: now, fileExtension: ext, parentID: 0)
        }
        entries = [
            folder(2, "DCIM", "/"), folder(3, "Download", "/"), folder(4, "Pictures", "/"),
            folder(5, "Music", "/"), folder(6, "Documents", "/"), folder(7, "Movies", "/"),
            folder(20, "100ANDRO", "/DCIM"),
            file(21, "IMG_0001.jpg", "/DCIM/100ANDRO", 4_200_000),
            file(22, "IMG_0002.jpg", "/DCIM/100ANDRO", 3_900_000),
            file(30, "report.pdf", "/Download", 850_000),
            file(31, "backup.zip", "/Download", 12_400_000),
            file(40, "notes.txt", "/Documents", 12_000),
            file(50, "song.mp3", "/Music", 9_800_000),
            file(60, "hello.txt", "/", 42),
        ]
    }

    public func initialize() async throws -> DeviceHardwareInfo { hardware }

    public func fetchStorages() async throws -> [MTPStorage] {
        [MTPStorage(id: 65537, description: "Internal shared storage", volumeLabel: "",
                    totalCapacity: 241_151_193_088, freeSpace: 155_814_060_032,
                    storageType: 3, filesystemType: 2)]
    }

    public func walk(storageID: UInt32, path: String, skipHidden: Bool) async throws -> [MTPEntry] {
        lock.lock(); defer { lock.unlock() }
        return entries.filter { $0.parentPath == path && !(skipHidden && $0.name.hasPrefix(".")) }
    }

    public func makeDirectory(storageID: UInt32, path: String) async throws {
        lock.lock(); defer { lock.unlock() }
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        guard !entries.contains(where: { $0.path == path }) else { return }
        let id = nextID; nextID += 1
        entries.append(MTPEntry(id: id, name: name, path: path, parentPath: parent.isEmpty ? "/" : parent,
                                isFolder: true, size: 0, dateAdded: "2026-12-14T10:00:00.000Z",
                                fileExtension: "", parentID: 0))
    }

    public func rename(storageID: UInt32, path: String, newName: String) async throws {
        lock.lock(); defer { lock.unlock() }
        guard let i = entries.firstIndex(where: { $0.path == path }) else {
            throw MTPError.kalam(type: "ErrorFileNotFound", message: path)
        }
        let parent = entries[i].parentPath
        let oldPrefix = entries[i].path
        let newPath = parent == "/" ? "/\(newName)" : "\(parent)/\(newName)"
        for j in entries.indices where entries[j].path == oldPrefix || entries[j].path.hasPrefix(oldPrefix + "/") {
            entries[j].path = newPath + entries[j].path.dropFirst(oldPrefix.count)
            if j == i { entries[j].name = newName }
        }
    }

    public func delete(storageID: UInt32, paths: [String]) async throws {
        lock.lock(); defer { lock.unlock() }
        entries.removeAll { e in paths.contains { e.path == $0 || e.path.hasPrefix($0 + "/") } }
    }

    public func fileExists(storageID: UInt32, paths: [String]) async throws -> [FileExistence] {
        lock.lock(); defer { lock.unlock() }
        return paths.map { path in
            FileExistence(path: path, exists: entries.contains { $0.path == path })
        }
    }

    public func upload(storageID: UInt32, sources: [String], destination: String,
                       preprocessFiles: Bool) -> AsyncStream<TransferEvent> {
        makeTransferStream(kind: "upload", sources: sources, destination: destination)
    }

    public func download(storageID: UInt32, sources: [String], destination: String,
                         preprocessFiles: Bool) -> AsyncStream<TransferEvent> {
        makeTransferStream(kind: "download", sources: sources, destination: destination)
    }

    // Mock transfers just emit a few synthetic progress events and (for
    // uploads) register the files in the tree.
    private func makeTransferStream(kind: String, sources: [String], destination: String) -> AsyncStream<TransferEvent> {
        AsyncStream { continuation in
            let task = Task {
                if kind == "download" {
                    self.writeMockDownloads(sources: sources, destination: destination)
                }
                var sent: Int64 = 0
                let total: Int64 = 10_000_000
                for source in sources {
                    let name = (source as NSString).lastPathComponent
                    continuation.yield(.preprocess(TransferPreprocess(fullPath: source, name: name, size: total)))
                    for step in 1...3 {
                        sent = Int64(Double(total) * Double(step) / 3.0)
                        continuation.yield(.progress(TransferProgress(
                            fullPath: name, name: name, elapsedTime: 0, speed: 42.0,
                            totalFiles: Int64(sources.count), totalDirectories: 0,
                            filesSent: step == 3 ? 1 : 0, filesSentProgress: Float(step) / 3 * 100,
                            activeFileSize: TransferSize(total: total, sent: sent, progress: Float(step) / 3 * 100),
                            bulkFileSize: TransferSize(total: total, sent: sent, progress: Float(step) / 3 * 100),
                            status: step == 3 ? "Completed" : "InProgress")))
                        try? await Task.sleep(nanoseconds: 30_000_000)
                        if Task.isCancelled { break }
                    }
                }
                if kind == "upload" {
                    try? await makeDirectory(storageID: 65537, path: destination)
                    lock.lock()
                    for source in sources {
                        let name = (source as NSString).lastPathComponent
                        let p = destination == "/" ? "/\(name)" : "\(destination)/\(name)"
                        if !entries.contains(where: { $0.path == p }) {
                            let id = nextID; nextID += 1
                            entries.append(MTPEntry(id: id, name: name, path: p, parentPath: destination,
                                                    isFolder: false, size: total,
                                                    dateAdded: "2026-12-14T10:00:00.000Z",
                                                    fileExtension: (name as NSString).pathExtension, parentID: 0))
                        }
                    }
                    lock.unlock()
                }
                continuation.yield(.completed)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Mock downloads materialize files under the destination directory
    /// (mirroring Kalam's source-parent-relative mapping), so promise
    /// handlers and download flows can be exercised without hardware.
    private func writeMockDownloads(sources: [String], destination: String) {
        lock.lock()
        let snapshot = entries
        lock.unlock()
        let fm = FileManager.default
        for source in sources {
            let parent = (source as NSString).deletingLastPathComponent
            let prefix = parent == "/" ? "/" : parent + "/"
            for e in snapshot where e.path == source || e.path.hasPrefix(source + "/") {
                let rel = e.path.hasPrefix(prefix) ? String(e.path.dropFirst(prefix.count)) : e.name
                let dest = (destination as NSString).appendingPathComponent(rel)
                if e.isFolder {
                    try? fm.createDirectory(atPath: dest, withIntermediateDirectories: true)
                } else {
                    try? fm.createDirectory(
                        atPath: (dest as NSString).deletingLastPathComponent,
                        withIntermediateDirectories: true)
                    let bytes = Data(repeating: 0xAB, count: Int(min(max(e.size, 0), 16_000_000)))
                    try? bytes.write(to: URL(fileURLWithPath: dest))
                }
            }
        }
    }

    public func dispose() async throws {}
}
