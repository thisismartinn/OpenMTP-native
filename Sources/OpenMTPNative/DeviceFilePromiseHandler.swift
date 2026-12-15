import AppKit
import Foundation
import MTPDomain
import UniformTypeIdentifiers

/// Backs one dragged device file/folder for drag-to-Finder/Desktop via
/// `NSFilePromiseProvider`. The provider's delegate is weak, so the
/// handler retains itself through `provider.userInfo` (the pasteboard
/// retains the provider for the duration of the drag session).
final class DeviceFilePromiseHandler: NSObject, NSFilePromiseProviderDelegate {
    private let session: MTPDeviceSession
    private let storageID: UInt32
    private let devicePath: String
    private let fileName: String
    private let isFolder: Bool
    /// When set (normal app launches), downloads go through the shared
    /// TransferCoordinator so drag-out transfers show the progress bar
    /// and queue behind other transfers. Nil falls back to a direct
    /// session download (dev self-test).
    private let transferEnqueuer: ((TransferRequest) -> Void)?

    /// Called when the promised write finishes (the pane unregisters
    /// its strong reference so the handler can deallocate).
    var onFinish: ((DeviceFilePromiseHandler) -> Void)?

    var fileType: String {
        if isFolder { return UTType.directory.identifier }
        let ext = (fileName as NSString).pathExtension
        return UTType(filenameExtension: ext)?.identifier ?? UTType.data.identifier
    }

    init(session: MTPDeviceSession, storageID: UInt32, devicePath: String,
         fileName: String, isFolder: Bool,
         transferEnqueuer: ((TransferRequest) -> Void)? = nil) {
        self.session = session
        self.storageID = storageID
        self.devicePath = devicePath
        self.fileName = fileName
        self.isFolder = isFolder
        self.transferEnqueuer = transferEnqueuer
        super.init()
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String {
        fileName
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        let session = self.session
        let storageID = self.storageID
        let devicePath = self.devicePath
        let fileName = self.fileName
        Task {
            let fm = FileManager.default
            let staging = fm.temporaryDirectory
                .appendingPathComponent("openmtp-promise-\(UUID().uuidString)")
            var resultError: Error?
            do {
                try fm.createDirectory(at: staging, withIntermediateDirectories: true)
                var succeeded = false
                if let transferEnqueuer {
                    // Route through the coordinator: progress bar + queueing.
                    succeeded = await withCheckedContinuation { continuation in
                        transferEnqueuer(TransferRequest(
                            kind: .download, label: fileName, session: session,
                            storageID: storageID, sources: [devicePath],
                            destination: staging.path) { success in
                                continuation.resume(returning: success)
                            })
                    }
                    if !succeeded {
                        resultError = MTPError.transport("download did not complete")
                    }
                } else {
                    let stream = session.download(storageID: storageID, sources: [devicePath],
                                                  destination: staging.path, preprocessFiles: false)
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
                        resultError = MTPError.transport("download stream ended without completing")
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
            self.onFinish?(self)
            completionHandler(resultError)
        }
    }
}
