import Foundation

/// Hardware identity of a connected MTP device.
public struct DeviceHardwareInfo: Sendable, Equatable {
    public var manufacturer: String
    public var model: String
    public var deviceVersion: String
    public var serialNumber: String
    public var vendorID: Int
    public var productID: Int
    public var usbProduct: String

    public init(manufacturer: String, model: String, deviceVersion: String,
                serialNumber: String, vendorID: Int, productID: Int, usbProduct: String) {
        self.manufacturer = manufacturer
        self.model = model
        self.deviceVersion = deviceVersion
        self.serialNumber = serialNumber
        self.vendorID = vendorID
        self.productID = productID
        self.usbProduct = usbProduct
    }

    public var displayName: String {
        let manu = manufacturer.trimmingCharacters(in: .whitespaces)
        let mod = model.trimmingCharacters(in: .whitespaces)
        if manu.isEmpty { return mod.isEmpty ? usbProduct : mod }
        if mod.isEmpty { return manu }
        // Avoid "Xiaomi Xiaomi 17 Ultra…": many phones report the
        // manufacturer already as a prefix of the model string.
        if mod.lowercased().hasPrefix(manu.lowercased()) { return mod }
        return "\(manu) \(mod)"
    }
}

/// One storage volume on the device (internal memory, SD card, ...).
public struct MTPStorage: Sendable, Equatable, Identifiable {
    /// MTP storage ID (the `Sid` in Kalam's JSON, e.g. 65537 for internal).
    public var id: UInt32
    public var description: String
    public var volumeLabel: String
    public var totalCapacity: UInt64
    public var freeSpace: UInt64
    public var storageType: Int
    public var filesystemType: Int

    public init(id: UInt32, description: String, volumeLabel: String,
                totalCapacity: UInt64, freeSpace: UInt64,
                storageType: Int, filesystemType: Int) {
        self.id = id
        self.description = description
        self.volumeLabel = volumeLabel
        self.totalCapacity = totalCapacity
        self.freeSpace = freeSpace
        self.storageType = storageType
        self.filesystemType = filesystemType
    }

    public var displayName: String {
        if !description.isEmpty { return description }
        if !volumeLabel.isEmpty { return volumeLabel }
        return "Storage \(id)"
    }
}

/// One file or folder on the device.
public struct MTPEntry: Sendable, Equatable, Identifiable {
    public var objectID: UInt32 { id }
    public var id: UInt32
    public var name: String
    /// Full device path, e.g. "/DCIM/100ANDRO/IMG_0001.jpg".
    public var path: String
    public var parentPath: String
    public var isFolder: Bool
    public var size: Int64
    /// ISO8601 string exactly as Kalam reports it (`dateAdded`).
    public var dateAdded: String
    public var fileExtension: String
    public var parentID: UInt32

    public init(id: UInt32, name: String, path: String, parentPath: String,
                isFolder: Bool, size: Int64, dateAdded: String,
                fileExtension: String, parentID: UInt32) {
        self.id = id
        self.name = name
        self.path = path
        self.parentPath = parentPath
        self.isFolder = isFolder
        self.size = size
        self.dateAdded = dateAdded
        self.fileExtension = fileExtension
        self.parentID = parentID
    }

    private static let fractionalISO8601 = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let standardISO8601 = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    public var modifiedDate: Date? {
        // Kalam emits fractional seconds ("2026-09-26T19:13:12.000Z").
        // FormatStyle is a Sendable value type and avoids per-entry formatter allocs.
        if let date = try? Self.fractionalISO8601.parse(dateAdded) { return date }
        return try? Self.standardISO8601.parse(dateAdded)
    }
}

public struct FileExistence: Sendable, Equatable {
    public var path: String
    public var exists: Bool
    public init(path: String, exists: Bool) { self.path = path; self.exists = exists }
}

public struct TransferSize: Sendable, Equatable {
    public var total: Int64
    public var sent: Int64
    /// Percentage complete on a **0–100 scale** (Kalam's `Percent()` returns
    /// `(sent/total)*100`). Divide by 100 for `NSProgress` fractionCompleted.
    public var progress: Float
    public init(total: Int64, sent: Int64, progress: Float) {
        self.total = total; self.sent = sent; self.progress = progress
    }
}

public struct TransferPreprocess: Sendable, Equatable {
    public var fullPath: String
    public var name: String
    public var size: Int64
    public init(fullPath: String, name: String, size: Int64) {
        self.fullPath = fullPath; self.name = name; self.size = size
    }
}

public struct TransferProgress: Sendable, Equatable {
    public var fullPath: String
    public var name: String
    public var elapsedTime: Int64
    /// Transfer rate in MB/s, as reported by Kalam.
    public var speed: Double
    public var totalFiles: Int64
    public var totalDirectories: Int64
    public var filesSent: Int64
    public var filesSentProgress: Float
    public var activeFileSize: TransferSize
    public var bulkFileSize: TransferSize
    /// "InProgress" or "Completed" (Kalam's TransferStatus string).
    public var status: String

    public init(fullPath: String, name: String, elapsedTime: Int64, speed: Double,
                totalFiles: Int64, totalDirectories: Int64, filesSent: Int64,
                filesSentProgress: Float, activeFileSize: TransferSize,
                bulkFileSize: TransferSize, status: String) {
        self.fullPath = fullPath; self.name = name; self.elapsedTime = elapsedTime
        self.speed = speed; self.totalFiles = totalFiles
        self.totalDirectories = totalDirectories; self.filesSent = filesSent
        self.filesSentProgress = filesSentProgress; self.activeFileSize = activeFileSize
        self.bulkFileSize = bulkFileSize; self.status = status
    }
}

public enum TransferEvent: Sendable {
    case preprocess(TransferPreprocess)
    case progress(TransferProgress)
    case completed
    case failed(MTPError)
}
