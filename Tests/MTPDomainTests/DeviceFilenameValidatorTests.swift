import XCTest
import MTPDomain

final class DeviceFilenameValidatorTests: XCTestCase {
    func testValidationRejectsInvalidNames() {
        XCTAssertEqual(DeviceFilenameValidator.validate("   "), .invalid("Name cannot be empty."))
        XCTAssertEqual(DeviceFilenameValidator.validate("."), .invalid("“.” is reserved and cannot be used."))
        XCTAssertEqual(DeviceFilenameValidator.validate(".."), .invalid("“..” is reserved and cannot be used."))
        XCTAssertEqual(DeviceFilenameValidator.validate("a/b"), .invalid("Names cannot contain “/”."))
        XCTAssertEqual(DeviceFilenameValidator.validate("a\0b"), .invalid("Names cannot contain null characters."))
    }

    func testValidationChecksCaseInsensitiveCollisions() {
        let existing = ["DCIM", "Photo.jpg"]
        XCTAssertEqual(
            DeviceFilenameValidator.validate("dcim", existingNames: existing),
            .invalid("An item named “dcim” already exists in this folder."))
        // Renaming Photo.jpg -> photo.jpg ignores its own existing name.
        XCTAssertEqual(
            DeviceFilenameValidator.validate("photo.jpg", existingNames: existing, ignoringCurrentName: "Photo.jpg"),
            .valid("photo.jpg"))
        XCTAssertEqual(
            DeviceFilenameValidator.validate("  New Notes.txt  ", existingNames: existing),
            .valid("New Notes.txt"))
    }

    func testSuggestedNewFolderName() {
        XCTAssertEqual(DeviceFilenameValidator.suggestedNewFolderName(existingNames: []), "Untitled Folder")
        XCTAssertEqual(
            DeviceFilenameValidator.suggestedNewFolderName(existingNames: ["untitled folder", "Untitled Folder 2"]),
            "Untitled Folder 3")
    }

    func testBaseNameSelectionUTF16Length() {
        XCTAssertEqual(DeviceFilenameValidator.baseNameUTF16Length(for: "IMG_0001.jpg", isFolder: false), 8)
        XCTAssertEqual(DeviceFilenameValidator.baseNameUTF16Length(for: "archive.tar.gz", isFolder: false), 11)
        XCTAssertEqual(DeviceFilenameValidator.baseNameUTF16Length(for: "My.Folder", isFolder: true), 9)
        XCTAssertEqual(DeviceFilenameValidator.baseNameUTF16Length(for: ".nomedia", isFolder: false), 8)
        XCTAssertEqual(DeviceFilenameValidator.baseNameUTF16Length(for: "README", isFolder: false), 6)
    }
}
