import Foundation
import MTPDomain

// MARK: - Wire format
//
// These structs mirror, field for field, the JSON Kalam (Go) emits and
// accepts. Note the inconsistent casing inherited from Go: device/storage
// structs have no json tags (PascalCase field names), while the
// send_to_js structs use camelCase tags. Inputs are defined in structs.go
// of the vendored kalam-src. Do not "normalize" these casings.

struct KalamEnvelope<T: Decodable>: Decodable {
    var errorType: String
    var error: String
    var data: T?
}

struct WireDeviceInfo: Decodable {
    var standardVersion: Int
    var mtpVersion: Int
    var mtpExtension: String
    var manufacturer: String
    var model: String
    var deviceVersion: String
    var serialNumber: String

    enum CodingKeys: String, CodingKey {
        case standardVersion = "StandardVersion"
        case mtpVersion = "MTPVersion"
        case mtpExtension = "MTPExtension"
        case manufacturer = "Manufacturer"
        case model = "Model"
        case deviceVersion = "DeviceVersion"
        case serialNumber = "SerialNumber"
    }
}

struct WireUSBInfo: Decodable {
    var idVendor: Int
    var idProduct: Int
    var device: Int
    var manufacturer: String
    var product: String
    var serialNumber: String

    enum CodingKeys: String, CodingKey {
        case idVendor = "IdVendor"
        case idProduct = "IdProduct"
        case device = "Device"
        case manufacturer = "Manufacturer"
        case product = "Product"
        case serialNumber = "SerialNumber"
    }
}

struct WireInitializeData: Decodable {
    var mtpDeviceInfo: WireDeviceInfo
    var usbDeviceInfo: WireUSBInfo
    // keys already camelCase via send_to_js tags: mtpDeviceInfo / usbDeviceInfo
}

struct WireStorageInfo: Decodable {
    var storageType: Int
    var filesystemType: Int
    var accessCapability: Int
    var maxCapability: UInt64
    var freeSpaceInBytes: UInt64
    var freeSpaceInImages: UInt32
    var storageDescription: String
    var volumeLabel: String

    enum CodingKeys: String, CodingKey {
        case storageType = "StorageType"
        case filesystemType = "FilesystemType"
        case accessCapability = "AccessCapability"
        case maxCapability = "MaxCapability"
        case freeSpaceInBytes = "FreeSpaceInBytes"
        case freeSpaceInImages = "FreeSpaceInImages"
        case storageDescription = "StorageDescription"
        case volumeLabel = "VolumeLabel"
    }
}

struct WireStorageData: Decodable {
    var sid: UInt32
    var info: WireStorageInfo

    enum CodingKeys: String, CodingKey {
        case sid = "Sid"
        case info = "Info"
    }
}

struct WireEntry: Decodable {
    var size: Int64
    var isFolder: Bool
    var dateAdded: String
    var name: String
    var path: String
    var parentPath: String
    var fileExtension: String
    var parentID: UInt32
    var objectID: UInt32

    enum CodingKeys: String, CodingKey {
        case size, isFolder, dateAdded, name, path, parentPath
        case fileExtension = "extension"
        case parentID = "parentId"
        case objectID = "objectId"
    }
}

struct WireFileExists: Decodable {
    var fullpath: String
    var exists: Bool
}

struct WirePreprocess: Decodable {
    var fullPath: String
    var name: String
    var size: Int64
}

struct WireTransferSize: Decodable {
    var total: Int64
    var sent: Int64
    var progress: Float
}

struct WireProgress: Decodable {
    var fullPath: String
    var name: String
    var elapsedTime: Int64
    var speed: Double
    var totalFiles: Int64
    var totalDirectories: Int64
    var filesSent: Int64
    var filesSentProgress: Float
    var activeFileSize: WireTransferSize
    var bulkFileSize: WireTransferSize
    var status: String
}

// MARK: Inputs (Encodable)

struct WireWalkInput: Encodable {
    var storageId: UInt32
    var fullPath: String
    var recursive: Bool
    var skipDisallowedFiles: Bool
    var skipHiddenFiles: Bool
}

struct WireMakeDirectoryInput: Encodable {
    var storageId: UInt32
    var fullPath: String
}

struct WireRenameInput: Encodable {
    var storageId: UInt32
    var fullPath: String
    var newFileName: String
}

/// Note the capital-F `Files` key: that is the actual json tag in Go
/// (`json:"Files"`), and Go's decoder is case-insensitive on unmarshal,
/// but we emit it exactly as upstream's JS does.
struct WireFilesInput: Encodable {
    var storageId: UInt32
    var files: [String]

    enum CodingKeys: String, CodingKey {
        case storageId
        case files = "Files"
    }
}

struct WireTransferInput: Encodable {
    var storageId: UInt32
    var sources: [String]
    var destination: String
    var preprocessFiles: Bool
}

// MARK: - Decoding helpers

enum KalamWire {
    static func unwrap<T: Decodable>(_ type: T.Type, fromJSON json: String) throws -> T {
        let envelope: KalamEnvelope<T>
        do {
            envelope = try JSONDecoder().decode(KalamEnvelope<T>.self, from: Data(json.utf8))
        } catch {
            throw MTPError.invalidResponse("could not decode Kalam envelope: \(error)")
        }
        if !envelope.error.isEmpty || !envelope.errorType.isEmpty {
            throw MTPError.kalam(type: envelope.errorType, message: envelope.error)
        }
        guard let data = envelope.data else {
            throw MTPError.invalidResponse("Kalam envelope has no data and no error")
        }
        return data
    }

    /// Like unwrap, but a null `data` means an empty list, not an error.
    /// Kalam returns `data: null` for empty folders (nil slice marshals
    /// to null), which previously surfaced as a bogus "invalid response".
    static func unwrapArray<T: Decodable>(_ type: [T].Type, fromJSON json: String) throws -> [T] {
        let envelope: KalamEnvelope<[T]>
        do {
            envelope = try JSONDecoder().decode(KalamEnvelope<[T]>.self, from: Data(json.utf8))
        } catch {
            throw MTPError.invalidResponse("could not decode Kalam envelope: \(error)")
        }
        if !envelope.error.isEmpty || !envelope.errorType.isEmpty {
            throw MTPError.kalam(type: envelope.errorType, message: envelope.error)
        }
        return envelope.data ?? []
    }

    static func unwrapBool(fromJSON json: String) throws {
        _ = try unwrap(Bool.self, fromJSON: json)
    }

    static func encodeJSON<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(value)
        return String(decoding: data, as: UTF8.self)
    }
}
