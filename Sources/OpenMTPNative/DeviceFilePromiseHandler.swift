import AppKit
import Foundation
import MTPDomain
import UniformTypeIdentifiers

/// Backs one dragged device file/folder for drag-to-Finder/Desktop via
/// `NSFilePromiseProvider`. The provider's delegate is weak, so the
/// handler retains itself through `provider.userInfo` and the browser
/// holds active handlers on `@MainActor` until completion or drag end.
final class DeviceFilePromiseHandler: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.thisismartinn.OpenMTPNative.filePromises"
        queue.maxConcurrentOperationCount = 4
        return queue
    }()

    private let session: MTPDeviceSession
    private let storageID: UInt32
    private let devicePath: String
    private let fileName: String
    private let isFolder: Bool
    private let transferEnqueuer: (@MainActor @Sendable (TransferRequest) -> Void)?
    private let stateLock = NSLock()
    private var _hasStartedWrite = false
    private var _onFinish: (@MainActor @Sendable (DeviceFilePromiseHandler) -> Void)?

    /// Called on `@MainActor` when the promised write finishes.
    var onFinish: (@MainActor @Sendable (DeviceFilePromiseHandler) -> Void)? {
        get { stateLock.withLock { _onFinish } }
        set { stateLock.withLock { _onFinish = newValue } }
    }

    var hasStartedWrite: Bool {
        stateLock.withLock { _hasStartedWrite }
    }

    var fileType: String {
        if isFolder { return UTType.directory.identifier }
        let ext = (fileName as NSString).pathExtension
        return UTType(filenameExtension: ext)?.identifier ?? UTType.data.identifier
    }

    init(
        session: MTPDeviceSession,
        storageID: UInt32,
        devicePath: String,
        fileName: String,
        isFolder: Bool,
        transferEnqueuer: (@MainActor @Sendable (TransferRequest) -> Void)? = nil
    ) {
        self.session = session
        self.storageID = storageID
        self.devicePath = devicePath
        self.fileName = fileName
        self.isFolder = isFolder
        self.transferEnqueuer = transferEnqueuer
        super.init()
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        Self.promiseQueue
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String {
        fileName
    }

    func filePromiseProvider(
        _ provider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        stateLock.withLock { _hasStartedWrite = true }
        let session = self.session
        let storageID = self.storageID
        let devicePath = self.devicePath
        let fileName = self.fileName
        let transferEnqueuer = self.transferEnqueuer

        Task {
            let fm = FileManager.default
            // Stage on the destination volume when possible so moving to `url` is atomic.
            let staging = (try? fm.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: url,
                create: true
            )) ?? fm.temporaryDirectory.appendingPathComponent("openmtp-promise-\(UUID().uuidString)")

            var resultError: Error?
            do {
                try fm.createDirectory(at: staging, withIntermediateDirectories: true)
                var succeeded = false
                if let transferEnqueuer {
                    succeeded = await withCheckedContinuation { continuation in
                        Task { @MainActor in
                            transferEnqueuer(TransferRequest(
                                kind: .download,
                                label: fileName,
                                session: session,
                                storageID: storageID,
                                sources: [devicePath],
                                destination: staging.path
                            ) { success in
                                continuation.resume(returning: success)
                            })
                        }
                    }
                    if !succeeded {
                        resultError = MTPError.transport("Download did not complete")
                    }
                } else {
                    let stream = session.download(
                        storageID: storageID,
                        sources: [devicePath],
                        destination: staging.path,
                        preprocessFiles: false)
                    for await event in stream {
                        switch event {
                        case .completed:
                            succeeded = true
                        case let .failed(error):
                            resultError = error
                        default:
                            break
                        }
                        if succeeded || resultError != nil { break }
                    }
                    if resultError == nil && !succeeded {
                        resultError = MTPError.transport("Download stream ended without completing")
                    }
                }

                if resultError == nil {
                    let downloaded = staging.appendingPathComponent(fileName)
                    if fm.fileExists(atPath: url.path) {
                        try fm.removeItem(at: url)
                    }
                    try fm.moveItem(at: downloaded, to: url)
                }
            } catch {
                resultError = error
            }

            try? fm.removeItem(at: staging)
            let finishHandler = self.onFinish
            await MainActor.run {
                finishHandler?(self)
            }
            completionHandler(resultError)
        }
    }
}
