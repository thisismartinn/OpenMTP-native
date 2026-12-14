import Foundation

public enum MTPError: Error, LocalizedError, Equatable, Sendable {
    /// Kalam returned a non-empty `error`/`errorType` (e.g. "ErrorFileNotFound").
    case kalam(type: String, message: String)
    /// The dylib could not be loaded / a symbol was missing / call failed to dispatch.
    case transport(String)
    /// Response JSON did not match the expected envelope/shape.
    case invalidResponse(String)
    case notConnected

    public var errorDescription: String? {
        switch self {
        case let .kalam(type, message):
            return message.isEmpty ? type : "\(type): \(message)"
        case let .transport(message): return "Transport error: \(message)"
        case let .invalidResponse(message): return "Invalid response: \(message)"
        case .notConnected: return "No device connected."
        }
    }
}

/// A session with one MTP device. Two implementations exist:
/// `KalamSession` (real hardware, in KalamBridge) and `MockMTPDeviceSession`
/// (in-memory fake for UI development/tests without a phone).
public protocol MTPDeviceSession: AnyObject, Sendable {
    func initialize() async throws -> DeviceHardwareInfo
    func fetchStorages() async throws -> [MTPStorage]
    func walk(storageID: UInt32, path: String, skipHidden: Bool) async throws -> [MTPEntry]
    func makeDirectory(storageID: UInt32, path: String) async throws
    func rename(storageID: UInt32, path: String, newName: String) async throws
    func delete(storageID: UInt32, paths: [String]) async throws
    func fileExists(storageID: UInt32, paths: [String]) async throws -> [FileExistence]

    /// - Note: Kalam has no cancel API. Cancelling the stream's task stops
    ///   event delivery in Swift but does not abort the Go-side transfer,
    ///   which runs to completion on the serial Kalam queue.
    func upload(storageID: UInt32, sources: [String], destination: String,
                preprocessFiles: Bool) -> AsyncStream<TransferEvent>
    func download(storageID: UInt32, sources: [String], destination: String,
                  preprocessFiles: Bool) -> AsyncStream<TransferEvent>

    func dispose() async throws
}
