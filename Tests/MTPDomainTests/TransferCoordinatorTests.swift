import XCTest
import MTPDomain

final class TransferCoordinatorTests: XCTestCase {
    private final class BoolBox: @unchecked Sendable {
        var value: Bool?
        let lock = NSLock()
    }

    func testUploadCompletesAndUpdatesState() async throws {
        let mock = MockMTPDeviceSession()
        let coordinator = TransferCoordinator()
        let box = BoolBox()

        let success: Bool = await withCheckedContinuation { continuation in
            coordinator.enqueue(TransferRequest(
                kind: .upload, label: "photo.jpg", session: mock, storageID: 65537,
                sources: ["/tmp/photo.jpg"], destination: "/DCIM"
            ) { ok in
                box.lock.lock(); box.value = ok; box.lock.unlock()
                continuation.resume(returning: ok)
            })
        }

        XCTAssertTrue(success)
        let state = coordinator.state
        XCTAssertTrue(state.isVisible)
        XCTAssertFalse(state.isActive)
        XCTAssertEqual(state.progressPercent, 100)
        XCTAssertFalse(state.isError)

        let dcim = try await mock.walk(storageID: 65537, path: "/DCIM", skipHidden: true)
        XCTAssertTrue(dcim.contains { $0.name == "photo.jpg" })

        coordinator.dismiss()
        XCTAssertFalse(coordinator.state.isVisible)
    }

    func testDownloadCompletes() async throws {
        let mock = MockMTPDeviceSession()
        let coordinator = TransferCoordinator()

        let success: Bool = await withCheckedContinuation { continuation in
            coordinator.enqueue(TransferRequest(
                kind: .download, label: "hello.txt", session: mock, storageID: 65537,
                sources: ["/hello.txt"], destination: "/tmp"
            ) { ok in
                continuation.resume(returning: ok)
            })
        }
        XCTAssertTrue(success)
    }

    func testQueuedSecondTransferRunsAfterFirst() async throws {
        let mock = MockMTPDeviceSession()
        let coordinator = TransferCoordinator()
        let box = BoolBox()

        // Enqueue two back-to-back; the second's completion must fire.
        coordinator.enqueue(TransferRequest(
            kind: .download, label: "a", session: mock, storageID: 65537,
            sources: ["/hello.txt"], destination: "/tmp"))
        let second: Bool = await withCheckedContinuation { continuation in
            coordinator.enqueue(TransferRequest(
                kind: .download, label: "b", session: mock, storageID: 65537,
                sources: ["/hello.txt"], destination: "/tmp"
            ) { ok in
                box.lock.lock(); box.value = ok; box.lock.unlock()
                continuation.resume(returning: ok)
            })
        }
        XCTAssertTrue(second)
        XCTAssertEqual(box.value, true)
        XCTAssertEqual(coordinator.state.queuedCount, 0)
    }
}
