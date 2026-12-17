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

    public var isDisconnectError: Bool {
        switch self {
        case .notConnected:
            return true
        case let .kalam(type, message):
            if type == "ErrorDeviceChanged" || type == "ErrorMtpDetectFailed" || type == "ErrorDeviceSetup" {
                return true
            }
            let lower = message.lowercased()
            return lower.contains("no such device")
                || lower.contains("libusb_error_no_device")
                || lower.contains("device not found")
                || lower.contains("eof")
        case let .transport(message):
            let lower = message.lowercased()
            return lower.contains("no such device") || lower.contains("not connected")
        case .invalidResponse:
            return false
        }
    }

    public var friendlyDescription: String {
        switch self {
        case .notConnected:
            return "No device connected. Plug in your Android phone, unlock it, and set USB to File Transfer."
        case let .kalam(type, message):
            switch type {
            case "ErrorMtpDetectFailed":
                return "No Android device detected. Plug in your phone, unlock it, and choose File Transfer (MTP) in the USB notification."
            case "ErrorDeviceLocked":
                return "Your Android device is locked. Unlock the screen and try connecting again."
            case "ErrorAllowStorageAccess":
                return "Storage access wasn’t allowed on your phone. Unlock it, tap Allow if prompted, and switch USB to File Transfer."
            case "ErrorMtpLockExists":
                return "Another app (such as Android File Transfer or Preview) is using the USB connection. Quit it and reconnect."
            case "ErrorMultipleDevice":
                return "Multiple MTP devices are connected. Keep only one device plugged in and try again."
            case "ErrorNoStorage":
                return "Connected, but the phone didn’t expose any storage. Unlock it and select File Transfer (MTP)."
            case "ErrorStorageFull":
                return "Not enough free space on the device storage."
            case "ErrorDeviceChanged", "ErrorDeviceSetup":
                return "The USB connection changed or dropped. Unlock your phone and reconnect."
            case "ErrorFileNotFound":
                return message.isEmpty ? "The item could not be found on the device." : "Item not found: \(message)"
            case "ErrorFilePermission":
                return "Permission denied by the device."
            case "ErrorInvalidPath":
                return message.isEmpty ? "Invalid device path." : "Invalid path: \(message)"
            case "ErrorLocalFileRead":
                return message.isEmpty ? "Could not read the selected local file." : "Could not read local file: \(message)"
            case "ErrorFileTransfer":
                return message.isEmpty ? "The file transfer failed." : "Transfer failed: \(message)"
            default:
                return errorDescription ?? "Device error."
            }
        case let .transport(message):
            return message
        case let .invalidResponse(message):
            return "Unexpected response from device: \(message)"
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
