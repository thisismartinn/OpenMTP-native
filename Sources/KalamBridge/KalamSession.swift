import Foundation
import MTPDomain

/// Real-hardware `MTPDeviceSession` backed by the Kalam dylib.
public final class KalamSession: MTPDeviceSession, @unchecked Sendable {
    private let client: KalamClient

    public init(client: KalamClient) { self.client = client }

    public convenience init(locatingDylibAt path: String? = nil) throws {
        if let path {
            try self.init(client: KalamClient(path: path))
        } else {
            try self.init(client: KalamClient.locateAndLoad())
        }
    }

    public func initialize() async throws -> DeviceHardwareInfo {
        let data: WireInitializeData = try KalamWire.unwrap(
            WireInitializeData.self, fromJSON: try await client.initialize())
        let d = data.mtpDeviceInfo, u = data.usbDeviceInfo
        return DeviceHardwareInfo(
            manufacturer: d.manufacturer, model: d.model,
            deviceVersion: d.deviceVersion, serialNumber: d.serialNumber,
            vendorID: u.idVendor, productID: u.idProduct, usbProduct: u.product)
    }

    public func fetchStorages() async throws -> [MTPStorage] {
        let wire: [WireStorageData] = try KalamWire.unwrapArray(
            [WireStorageData].self, fromJSON: try await client.fetchStorages())
        return wire.map {
            MTPStorage(id: $0.sid, description: $0.info.storageDescription,
                       volumeLabel: $0.info.volumeLabel,
                       totalCapacity: $0.info.maxCapability,
                       freeSpace: $0.info.freeSpaceInBytes,
                       storageType: $0.info.storageType,
                       filesystemType: $0.info.filesystemType)
        }
    }

    public func walk(storageID: UInt32, path: String, skipHidden: Bool) async throws -> [MTPEntry] {
        let input = WireWalkInput(storageId: storageID, fullPath: path, recursive: false,
                                  skipDisallowedFiles: false, skipHiddenFiles: skipHidden)
        let wire: [WireEntry] = try KalamWire.unwrapArray(
            [WireEntry].self, fromJSON: try await client.walk(json: KalamWire.encodeJSON(input)))
        return wire.map {
            MTPEntry(id: $0.objectID, name: $0.name, path: $0.path, parentPath: $0.parentPath,
                     isFolder: $0.isFolder, size: $0.size, dateAdded: $0.dateAdded,
                     fileExtension: $0.fileExtension, parentID: $0.parentID)
        }
    }

    public func makeDirectory(storageID: UInt32, path: String) async throws {
        let input = WireMakeDirectoryInput(storageId: storageID, fullPath: path)
        try KalamWire.unwrapBool(
            fromJSON: try await client.makeDirectory(json: KalamWire.encodeJSON(input)))
    }

    public func rename(storageID: UInt32, path: String, newName: String) async throws {
        let input = WireRenameInput(storageId: storageID, fullPath: path, newFileName: newName)
        try KalamWire.unwrapBool(
            fromJSON: try await client.renameFile(json: KalamWire.encodeJSON(input)))
    }

    public func delete(storageID: UInt32, paths: [String]) async throws {
        let input = WireFilesInput(storageId: storageID, files: paths)
        try KalamWire.unwrapBool(
            fromJSON: try await client.deleteFile(json: KalamWire.encodeJSON(input)))
    }

    public func fileExists(storageID: UInt32, paths: [String]) async throws -> [FileExistence] {
        let input = WireFilesInput(storageId: storageID, files: paths)
        let wire: [WireFileExists] = try KalamWire.unwrapArray(
            [WireFileExists].self, fromJSON: try await client.fileExists(json: KalamWire.encodeJSON(input)))
        return wire.map { FileExistence(path: $0.fullpath, exists: $0.exists) }
    }

    public func upload(storageID: UInt32, sources: [String], destination: String,
                       preprocessFiles: Bool) -> AsyncStream<TransferEvent> {
        transfer { callbacks in
            let input = WireTransferInput(storageId: storageID, sources: sources,
                                          destination: destination, preprocessFiles: preprocessFiles)
            return try await self.client.uploadFiles(
                json: KalamWire.encodeJSON(input),
                preprocess: callbacks.preprocess, progress: callbacks.progress)
        }
    }

    public func download(storageID: UInt32, sources: [String], destination: String,
                         preprocessFiles: Bool) -> AsyncStream<TransferEvent> {
        transfer { callbacks in
            let input = WireTransferInput(storageId: storageID, sources: sources,
                                          destination: destination, preprocessFiles: preprocessFiles)
            return try await self.client.downloadFiles(
                json: KalamWire.encodeJSON(input),
                preprocess: callbacks.preprocess, progress: callbacks.progress)
        }
    }

    public func dispose() async throws {
        try KalamWire.unwrapBool(fromJSON: try await client.dispose())
    }

    // MARK: Transfer stream plumbing

    private struct TransferCallbacks {
        var preprocess: (String) -> Void
        var progress: (String) -> Void
    }

    private func transfer(
        _ operation: @escaping (TransferCallbacks) async throws -> String
    ) -> AsyncStream<TransferEvent> {
        AsyncStream { continuation in
            let callbacks = TransferCallbacks(
                preprocess: { json in
                    if let event = Self.preprocessEvent(fromJSON: json) {
                        continuation.yield(event)
                    }
                },
                progress: { json in
                    if let event = Self.progressEvent(fromJSON: json) {
                        continuation.yield(event)
                    }
                })
            let task = Task {
                do {
                    let doneJSON = try await operation(callbacks)
                    try KalamWire.unwrapBool(fromJSON: doneJSON)
                    continuation.yield(.completed)
                } catch let error as MTPError {
                    continuation.yield(.failed(error))
                } catch {
                    continuation.yield(.failed(.transport(String(describing: error))))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                // Kalam has no cancel API: the Go transfer keeps running on
                // the serial queue; we only stop delivering events.
                task.cancel()
            }
        }
    }

    private static func preprocessEvent(fromJSON json: String) -> TransferEvent? {
        guard let wire: WirePreprocess = try? KalamWire.unwrap(WirePreprocess.self, fromJSON: json) else {
            return envelopeFailure(fromJSON: json)
        }
        return .preprocess(TransferPreprocess(fullPath: wire.fullPath, name: wire.name, size: wire.size))
    }

    private static func progressEvent(fromJSON json: String) -> TransferEvent? {
        guard let wire: WireProgress = try? KalamWire.unwrap(WireProgress.self, fromJSON: json) else {
            return envelopeFailure(fromJSON: json)
        }
        return .progress(TransferProgress(
            fullPath: wire.fullPath, name: wire.name, elapsedTime: wire.elapsedTime,
            speed: wire.speed, totalFiles: wire.totalFiles,
            totalDirectories: wire.totalDirectories, filesSent: wire.filesSent,
            filesSentProgress: wire.filesSentProgress,
            activeFileSize: TransferSize(total: wire.activeFileSize.total,
                                         sent: wire.activeFileSize.sent,
                                         progress: wire.activeFileSize.progress),
            bulkFileSize: TransferSize(total: wire.bulkFileSize.total,
                                       sent: wire.bulkFileSize.sent,
                                       progress: wire.bulkFileSize.progress),
            status: wire.status))
    }

    private static func envelopeFailure(fromJSON json: String) -> TransferEvent? {
        // Distinguish "envelope carried an error" from "undecodable noise".
        guard let envelope = try? JSONDecoder().decode(
            KalamEnvelope<Bool>.self, from: Data(json.utf8)),
              !envelope.error.isEmpty || !envelope.errorType.isEmpty
        else { return nil }
        return .failed(.kalam(type: envelope.errorType, message: envelope.error))
    }
}
