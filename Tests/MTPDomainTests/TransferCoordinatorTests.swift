import XCTest
import MTPDomain

final class TransferCoordinatorTests: XCTestCase {
    private final class BoolBox: @unchecked Sendable {
        var value: Bool?
        let lock = NSLock()
    }

    private final class FailingSession: MTPDeviceSession, @unchecked Sendable {
        func initialize() async throws -> DeviceHardwareInfo {
            DeviceHardwareInfo(manufacturer: "Test", model: "Phone", deviceVersion: "1",
                               serialNumber: "1", vendorID: 1, productID: 1, usbProduct: "Test")
        }
        func fetchStorages() async throws -> [MTPStorage] { [] }
        func walk(storageID: UInt32, path: String, skipHidden: Bool) async throws -> [MTPEntry] { [] }
        func makeDirectory(storageID: UInt32, path: String) async throws {}
        func rename(storageID: UInt32, path: String, newName: String) async throws {}
        func delete(storageID: UInt32, paths: [String]) async throws {}
        func fileExists(storageID: UInt32, paths: [String]) async throws -> [FileExistence] { [] }
        func upload(storageID: UInt32, sources: [String], destination: String,
                    preprocessFiles: Bool) -> AsyncStream<TransferEvent> {
            AsyncStream { continuation in
                continuation.yield(.failed(.kalam(type: "ErrorStorageFull", message: "")))
                continuation.finish()
            }
        }
        func download(storageID: UInt32, sources: [String], destination: String,
                      preprocessFiles: Bool) -> AsyncStream<TransferEvent> {
            AsyncStream { continuation in
                continuation.yield(.failed(.kalam(type: "ErrorFileNotFound", message: "/missing")))
                continuation.finish()
            }
        }
        func dispose() async throws {}
    }

    private final class SlowSession: MTPDeviceSession, @unchecked Sendable {
        func initialize() async throws -> DeviceHardwareInfo {
            DeviceHardwareInfo(manufacturer: "Slow", model: "Phone", deviceVersion: "1",
                               serialNumber: "1", vendorID: 1, productID: 1, usbProduct: "Slow")
        }
        func fetchStorages() async throws -> [MTPStorage] { [] }
        func walk(storageID: UInt32, path: String, skipHidden: Bool) async throws -> [MTPEntry] { [] }
        func makeDirectory(storageID: UInt32, path: String) async throws {}
        func rename(storageID: UInt32, path: String, newName: String) async throws {}
        func delete(storageID: UInt32, paths: [String]) async throws {}
        func fileExists(storageID: UInt32, paths: [String]) async throws -> [FileExistence] { [] }
        func upload(storageID: UInt32, sources: [String], destination: String,
                    preprocessFiles: Bool) -> AsyncStream<TransferEvent> {
            download(storageID: storageID, sources: sources, destination: destination, preprocessFiles: preprocessFiles)
        }
        func download(storageID: UInt32, sources: [String], destination: String,
                      preprocessFiles: Bool) -> AsyncStream<TransferEvent> {
            AsyncStream { continuation in
                let task = Task {
                    continuation.yield(.preprocess(TransferPreprocess(fullPath: "/big.bin", name: "big.bin", size: 5000)))
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
        func dispose() async throws {}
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
                box.lock.withLock { box.value = ok }
                continuation.resume(returning: ok)
            })
        }

        XCTAssertTrue(success)
        let state = coordinator.state
        XCTAssertTrue(state.isVisible)
        XCTAssertFalse(state.isActive)
        XCTAssertEqual(state.progressPercent, 100)
        XCTAssertFalse(state.isError)
        XCTAssertNil(state.destinationPath)

        let dcim = try await mock.walk(storageID: 65537, path: "/DCIM", skipHidden: true)
        XCTAssertTrue(dcim.contains { $0.name == "photo.jpg" })

        coordinator.dismiss()
        XCTAssertFalse(coordinator.state.isVisible)
    }

    func testDownloadCompletesAndExposesDestination() async throws {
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
        XCTAssertEqual(coordinator.state.destinationPath, "/tmp")
        XCTAssertEqual(coordinator.state.kind, .download)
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
                box.lock.withLock { box.value = ok }
                continuation.resume(returning: ok)
            })
        }
        XCTAssertTrue(second)
        XCTAssertEqual(box.lock.withLock { box.value }, true)
        XCTAssertEqual(coordinator.state.queuedCount, 0)
    }

    func testFailureInBatchIsNotSwallowedByFollowingSuccess() async throws {
        let failing = FailingSession()
        let mock = MockMTPDeviceSession()
        let coordinator = TransferCoordinator()

        let settled = expectation(description: "batch settled with error state")
        final class FulfillOnce: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func run(_ block: () -> Void) {
                let shouldRun = lock.withLock {
                    guard !done else { return false }
                    done = true
                    return true
                }
                if shouldRun { block() }
            }
        }
        let once = FulfillOnce()
        coordinator.onStateChange = { state in
            if state.isVisible && !state.isActive && state.isError {
                once.run { settled.fulfill() }
            }
        }

        coordinator.enqueue(TransferRequest(
            kind: .upload, label: "bad.jpg", session: failing, storageID: 65537,
            sources: ["/tmp/bad.jpg"], destination: "/DCIM"))

        let secondSucceeded: Bool = await withCheckedContinuation { continuation in
            coordinator.enqueue(TransferRequest(
                kind: .download, label: "hello.txt", session: mock, storageID: 65537,
                sources: ["/hello.txt"], destination: "/tmp"
            ) { ok in
                continuation.resume(returning: ok)
            })
        }
        XCTAssertTrue(secondSucceeded)
        await fulfillment(of: [settled], timeout: 2.0)
        XCTAssertTrue(coordinator.state.isError)
        XCTAssertEqual(coordinator.state.failedCount, 1)
        XCTAssertEqual(coordinator.state.title, "bad.jpg failed")
    }

    func testCancelAllCompletesQueuedContinuationsWithFalse() async throws {
        let slow = SlowSession()
        let coordinator = TransferCoordinator()

        let exp1 = expectation(description: "first cancelled")
        let exp2 = expectation(description: "second dropped")
        let result1 = BoolBox()
        let result2 = BoolBox()

        coordinator.enqueue(TransferRequest(
            kind: .download, label: "first", session: slow, storageID: 65537,
            sources: ["/big.bin"], destination: "/tmp"
        ) { ok in
            result1.lock.withLock { result1.value = ok }
            exp1.fulfill()
        })
        coordinator.enqueue(TransferRequest(
            kind: .download, label: "second", session: slow, storageID: 65537,
            sources: ["/big2.bin"], destination: "/tmp"
        ) { ok in
            result2.lock.withLock { result2.value = ok }
            exp2.fulfill()
        })

        try? await Task.sleep(nanoseconds: 20_000_000)
        coordinator.cancelAll()
        await fulfillment(of: [exp1, exp2], timeout: 2.0)

        XCTAssertEqual(result1.lock.withLock { result1.value }, false)
        XCTAssertEqual(result2.lock.withLock { result2.value }, false)
        XCTAssertEqual(coordinator.state.queuedCount, 0)
    }
}
