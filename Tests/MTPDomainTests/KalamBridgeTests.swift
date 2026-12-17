import XCTest
@testable import KalamBridge
import MTPDomain

final class KalamBridgeTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: name, withExtension: "json")
        let unwrapped = try XCTUnwrap(url)
        return try String(contentsOf: unwrapped, encoding: .utf8)
    }

    // MARK: Real captured JSON (Nothing A069P, serial redacted)

    func testInitializeFixtureDecodes() throws {
        let data: WireInitializeData = try KalamWire.unwrap(
            WireInitializeData.self, fromJSON: fixture("initialize"))
        XCTAssertEqual(data.mtpDeviceInfo.manufacturer, "Nothing")
        XCTAssertEqual(data.mtpDeviceInfo.model, "A069P")
        XCTAssertEqual(data.mtpDeviceInfo.mtpExtension, "microsoft.com: 1.0; android.com: 1.0;")
        XCTAssertEqual(data.usbDeviceInfo.idVendor, 6353)
        XCTAssertEqual(data.usbDeviceInfo.idProduct, 20194)
    }

    func testStoragesFixtureDecodes() throws {
        let storages: [WireStorageData] = try KalamWire.unwrap(
            [WireStorageData].self, fromJSON: fixture("storages"))
        XCTAssertEqual(storages.count, 1)
        XCTAssertEqual(storages[0].sid, 65537)
        XCTAssertEqual(storages[0].info.storageDescription, "Internal shared storage")
        XCTAssertEqual(storages[0].info.maxCapability, 241_151_193_088)
        XCTAssertEqual(storages[0].info.freeSpaceInBytes, 155_814_060_032)
    }

    func testWalkFixtureDecodesFoldersAndFiles() throws {
        let entries: [WireEntry] = try KalamWire.unwrap(
            [WireEntry].self, fromJSON: fixture("walk"))
        XCTAssertEqual(entries.count, 3)
        let folder = entries[0]
        XCTAssertTrue(folder.isFolder)
        XCTAssertEqual(folder.name, "Pictures")
        XCTAssertEqual(folder.path, "/Pictures")
        XCTAssertEqual(folder.parentPath, "/")
        let file = entries[2]
        XCTAssertFalse(file.isFolder)
        XCTAssertEqual(file.fileExtension, "jpg")
        XCTAssertEqual(file.size, 4_200_000)
        XCTAssertEqual(file.objectID, 99)
    }

    func testWalkEntryModifiedDateParsesFractionalSeconds() throws {
        // Kalam emits "2026-09-26T19:13:12.000Z"; the plain ISO8601
        // formatter rejects fractional seconds (regression test).
        let entries: [WireEntry] = try KalamWire.unwrap(
            [WireEntry].self, fromJSON: fixture("walk"))
        let folder = entries[0]
        let entry = MTPEntry(id: folder.objectID, name: folder.name, path: folder.path,
                             parentPath: folder.parentPath, isFolder: folder.isFolder,
                             size: folder.size, dateAdded: folder.dateAdded,
                             fileExtension: folder.fileExtension, parentID: folder.parentID)
        XCTAssertTrue(entry.dateAdded.contains("."))
        XCTAssertNotNil(entry.modifiedDate)
    }

    func testErrorEnvelopeThrowsKalamError() throws {
        XCTAssertThrowsError(
            try KalamWire.unwrap(Bool.self, fromJSON: fixture("error"))
        ) { error in
            XCTAssertEqual(error as? MTPError,
                           .kalam(type: "ErrorFileNotFound", message: "file not found: /nope"))
        }
    }

    func testNullDataEnvelopeDecodesAsEmptyArray() throws {
        // Empty folders: Kalam marshals a nil slice as data:null with
        // no error. This previously threw "envelope has no data".
        let entries: [WireEntry] = try KalamWire.unwrapArray(
            [WireEntry].self,
            fromJSON: #"{"errorType":"","error":"","data":null}"#)
        XCTAssertEqual(entries.count, 0)
        let storages: [WireStorageData] = try KalamWire.unwrapArray(
            [WireStorageData].self,
            fromJSON: #"{"errorType":"","error":"","data":null}"#)
        XCTAssertEqual(storages.count, 0)
    }

    func testSuccessBoolEnvelopeUnwraps() throws {
        XCTAssertNoThrow(try KalamWire.unwrapBool(
            fromJSON: #"{"errorType":"","error":"","data":true}"#))
    }

    // MARK: Input encoding must match Go's expected json tags

    func testWalkInputEncodingKeys() throws {
        let json = try KalamWire.encodeJSON(WireWalkInput(
            storageId: 65537, fullPath: "/", recursive: false,
            skipDisallowedFiles: false, skipHiddenFiles: true))
        XCTAssertTrue(json.contains(#""storageId":65537"#), json)
        XCTAssertTrue(json.contains(#""fullPath":"/""#), json)
        XCTAssertTrue(json.contains(#""skipHiddenFiles":true"#), json)
    }

    func testFilesInputUsesCapitalFilesKey() throws {
        let json = try KalamWire.encodeJSON(WireFilesInput(
            storageId: 1, files: ["/a.txt", "/b.txt"]))
        XCTAssertTrue(json.contains(#""Files":"/a.txt""#) == false, json) // array, not scalar
        XCTAssertTrue(json.contains(#""Files":["/a.txt","/b.txt"]"#), json)
    }

    func testRenameInputEncoding() throws {
        let json = try KalamWire.encodeJSON(WireRenameInput(
            storageId: 1, fullPath: "/old.txt", newFileName: "new.txt"))
        XCTAssertTrue(json.contains(#""newFileName":"new.txt""#), json)
        XCTAssertTrue(json.contains(#""fullPath":"/old.txt""#), json)
    }

    func testDisplayNameDedupesManufacturerPrefix() {
        // Real Xiaomi reporting: manufacturer "Xiaomi",
        // model "Xiaomi 17 Ultra by Leica" must not become
        // "Xiaomi Xiaomi 17 Ultra by Leica".
        let xiaomi = DeviceHardwareInfo(
            manufacturer: "Xiaomi", model: "Xiaomi 17 Ultra by Leica",
            deviceVersion: "1.0", serialNumber: "X", vendorID: 0x2717,
            productID: 0, usbProduct: "Xiaomi")
        XCTAssertEqual(xiaomi.displayName, "Xiaomi 17 Ultra by Leica")

        let nothing = DeviceHardwareInfo(
            manufacturer: "Nothing", model: "A069P",
            deviceVersion: "1.0", serialNumber: "N", vendorID: 6353,
            productID: 20194, usbProduct: "KERA-QRD_SN:6920874D")
        XCTAssertEqual(nothing.displayName, "Nothing A069P")
    }

    // MARK: Mock session end-to-end (in-memory, no hardware)

    func testMockSessionWalkMakeRenameDelete() async throws {
        let mock = MockMTPDeviceSession()
        let device = try await mock.initialize()
        XCTAssertEqual(device.displayName, "Mock Virtual Phone")

        let storages = try await mock.fetchStorages()
        let sid = try XCTUnwrap(storages.first).id

        let root = try await mock.walk(storageID: sid, path: "/", skipHidden: true)
        XCTAssertTrue(root.contains { $0.name == "DCIM" && $0.isFolder })
        XCTAssertTrue(root.contains { $0.name == "hello.txt" && !$0.isFolder })

        let dcim = try await mock.walk(storageID: sid, path: "/DCIM/100ANDRO", skipHidden: true)
        XCTAssertEqual(dcim.map(\.name), ["IMG_0001.jpg", "IMG_0002.jpg"])

        try await mock.makeDirectory(storageID: sid, path: "/NewFolder")
        let afterMake = try await mock.walk(storageID: sid, path: "/", skipHidden: true)
        XCTAssertTrue(afterMake.contains { $0.name == "NewFolder" })

        try await mock.rename(storageID: sid, path: "/hello.txt", newName: "renamed.txt")
        let exists = try await mock.fileExists(storageID: sid, paths: ["/hello.txt", "/renamed.txt"])
        XCTAssertEqual(exists, [FileExistence(path: "/hello.txt", exists: false),
                                FileExistence(path: "/renamed.txt", exists: true)])

        try await mock.delete(storageID: sid, paths: ["/renamed.txt"])
        let afterDelete = try await mock.walk(storageID: sid, path: "/", skipHidden: true)
        XCTAssertFalse(afterDelete.contains { $0.name == "renamed.txt" })
    }

    func testMockUploadRegistersFileAndEmitsProgress() async throws {
        let mock = MockMTPDeviceSession()
        var sawProgress = false
        var sawCompleted = false
        for await event in mock.upload(storageID: 65537, sources: ["/tmp/photo.jpg"],
                                       destination: "/DCIM", preprocessFiles: true) {
            switch event {
            case .preprocess: break
            case .progress: sawProgress = true
            case .completed: sawCompleted = true
            case .failed: XCTFail("mock upload should not fail")
            }
        }
        XCTAssertTrue(sawProgress)
        XCTAssertTrue(sawCompleted)
        let dcim = try await mock.walk(storageID: 65537, path: "/DCIM", skipHidden: true)
        XCTAssertTrue(dcim.contains { $0.name == "photo.jpg" })
    }

    func testFolderRenameUpdatesDescendantParentPaths() async throws {
        let mock = MockMTPDeviceSession()
        try await mock.rename(storageID: 65537, path: "/DCIM", newName: "CameraRoll")

        let children = try await mock.walk(storageID: 65537, path: "/CameraRoll", skipHidden: true)
        XCTAssertEqual(children.map(\.name), ["100ANDRO"])
        XCTAssertEqual(children.first?.path, "/CameraRoll/100ANDRO")
        XCTAssertEqual(children.first?.parentPath, "/CameraRoll")

        let photos = try await mock.walk(storageID: 65537, path: "/CameraRoll/100ANDRO", skipHidden: true)
        XCTAssertEqual(photos.map(\.name), ["IMG_0001.jpg", "IMG_0002.jpg"])
    }

    func testMTPErrorFriendlyDescriptionsAndDisconnectDetection() {
        XCTAssertTrue(MTPError.notConnected.isDisconnectError)
        XCTAssertTrue(MTPError.kalam(type: "ErrorDeviceChanged", message: "").isDisconnectError)
        XCTAssertTrue(MTPError.kalam(type: "ErrorGeneral", message: "LIBUSB_ERROR_NO_DEVICE").isDisconnectError)
        XCTAssertFalse(MTPError.kalam(type: "ErrorFileNotFound", message: "/nope").isDisconnectError)

        XCTAssertTrue(
            MTPError.kalam(type: "ErrorDeviceLocked", message: "").friendlyDescription.contains("locked"))
        XCTAssertTrue(
            MTPError.kalam(type: "ErrorMtpLockExists", message: "").friendlyDescription.contains("Another app"))
    }
}
