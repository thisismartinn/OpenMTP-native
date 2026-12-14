import CryptoKit
import Foundation
import KalamBridge
import MTPDomain

// Usage:
//   swift run kalam-swift-probe                     list the device root (Phase 2 exit test)
//   swift run kalam-swift-probe --integration-test  upload/download round-trip on a real device
//
// Integration test is non-destructive: it works inside a uniquely-named
// folder it creates on the device, and deletes that folder afterwards.

@main
struct KalamProbe {
    static func main() async {
        if CommandLine.arguments.contains("--integration-test") {
            await IntegrationProbe.run()
            return
        }
        await listRoot()
    }

    static func listRoot() async {
        do {
            let session = try KalamSession()
            let device = try await session.initialize()
            print("device: \(device.displayName) (serial ****\(device.serialNumber.suffix(4)))")
            print("usb: vendor=\(device.vendorID) product=\(device.productID)")

            let storages = try await session.fetchStorages()
            for s in storages {
                print("storage: Sid=\(s.id) \"\(s.displayName)\" "
                      + "\(ByteCountFormatter.string(fromByteCount: Int64(s.totalCapacity), countStyle: .binary)) total, "
                      + "\(ByteCountFormatter.string(fromByteCount: Int64(s.freeSpace), countStyle: .binary)) free")
            }
            guard let storage = storages.first else {
                print("no storages reported")
                return
            }
            let entries = try await session.walk(storageID: storage.id, path: "/", skipHidden: true)
            print("root entries (\(entries.count)):")
            for e in entries {
                print("  \(e.isFolder ? "[dir] " : "[file]")\(e.name)" + (e.isFolder ? "/" : " (\(e.size) bytes)"))
            }
            try await session.dispose()
            print("PROBE_OK")
        } catch {
            FileHandle.standardError.write(Data("PROBE_FAILED: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}

enum IntegrationProbe {
    private static func sha256Hex(ofFileAt path: String) throws -> String {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func drain(_ stream: AsyncStream<TransferEvent>, label: String) async -> Bool {
        var completed = false
        for await event in stream {
            switch event {
            case let .preprocess(p):
                print("  [\(label)] preprocess: \(p.name) (\(p.size) bytes)")
            case let .progress(p):
                print("  [\(label)] progress: \(Int(p.bulkFileSize.progress))% "
                      + "\(ByteCountFormatter.string(fromByteCount: p.bulkFileSize.sent, countStyle: .binary)) "
                      + "at \(String(format: "%.1f", p.speed)) MB/s (\(p.status))")
            case .completed:
                completed = true
            case let .failed(error):
                print("  [\(label)] FAILED: \(error.localizedDescription)")
                return false
            }
        }
        return completed
    }

    static func run() async {
        var step = "setup"
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let deviceFolder = "/OpenMTPNativeTest-\(stamp)"
        let fileName = "openmtp-test.bin"
        let renamedName = "openmtp-test-renamed.bin"
        // Basename must be fileName: Kalam uploads preserve the source basename.
        let localSource = fm.temporaryDirectory
            .appendingPathComponent("openmtp-int-\(stamp)/\(fileName)").path
        let localDownloadDir = fm.temporaryDirectory
            .appendingPathComponent("openmtp-test-download-\(stamp)").path

        func cleanup(_ session: MTPDeviceSession?) async {
            if let session {
                _ = try? await session.delete(storageID: currentStorageID, paths: [deviceFolder])
                _ = try? await session.dispose()
            }
            try? fm.removeItem(atPath: (localSource as NSString).deletingLastPathComponent)
            try? fm.removeItem(atPath: localDownloadDir)
        }
        var currentStorageID: UInt32 = 0
        var session: MTPDeviceSession?

        do {
            step = "session+initialize"
            let realSession = try KalamSession()
            session = realSession
            let device = try await realSession.initialize()
            print("STEP \(step): PASS — \(device.displayName)")

            step = "fetchStorages"
            let storages = try await realSession.fetchStorages()
            guard let storage = storages.first else {
                throw MTPError.invalidResponse("no storages reported")
            }
            currentStorageID = storage.id
            print("STEP \(step): PASS — Sid=\(storage.id) \"\(storage.displayName)\"")

            step = "walk(/)"
            let root = try await realSession.walk(storageID: storage.id, path: "/", skipHidden: true)
            print("STEP \(step): PASS — \(root.count) root entries")

            step = "makeDirectory(\(deviceFolder))"
            try await realSession.makeDirectory(storageID: storage.id, path: deviceFolder)
            print("STEP \(step): PASS")

            step = "fileExists(created folder)"
            let exists1 = try await realSession.fileExists(storageID: storage.id, paths: [deviceFolder])
            guard exists1.first?.exists == true else {
                throw MTPError.invalidResponse("folder not found after makeDirectory: \(exists1)")
            }
            print("STEP \(step): PASS")

            step = "create local test file (5 MB, deterministic pattern)"
            var payload = Data(count: 5_000_000)
            for i in payload.indices { payload[i] = UInt8(i % 251) }
            try fm.createDirectory(atPath: (localSource as NSString).deletingLastPathComponent,
                                   withIntermediateDirectories: true)
            try payload.write(to: URL(fileURLWithPath: localSource))
            let sourceHash = try sha256Hex(ofFileAt: localSource)
            print("STEP \(step): PASS — sha256=\(sourceHash.prefix(16))…")

            step = "upload(\(fileName) -> \(deviceFolder))"
            let uploaded = await drain(
                realSession.upload(storageID: storage.id, sources: [localSource],
                                   destination: deviceFolder, preprocessFiles: true),
                label: "upload")
            guard uploaded else { throw MTPError.transport("upload stream did not complete") }
            print("STEP \(step): PASS")

            step = "walk(test folder) verifies upload"
            let deviceFile = "\(deviceFolder)/\(fileName)"
            let inside = try await realSession.walk(storageID: storage.id, path: deviceFolder, skipHidden: true)
            guard inside.contains(where: { $0.name == fileName && $0.size == 5_000_000 }) else {
                throw MTPError.invalidResponse("uploaded file missing/wrong size: \(inside.map(\.name))")
            }
            print("STEP \(step): PASS — \(inside.count) entr\(inside.count == 1 ? "y" : "ies")")

            step = "rename on device"
            try await realSession.rename(storageID: storage.id, path: deviceFile, newName: renamedName)
            let renamedPath = "\(deviceFolder)/\(renamedName)"
            let exists2 = try await realSession.fileExists(storageID: storage.id, paths: [deviceFile, renamedPath])
            guard exists2.count == 2, exists2[0].exists == false, exists2[1].exists == true else {
                throw MTPError.invalidResponse("rename verification failed: \(exists2)")
            }
            print("STEP \(step): PASS")

            step = "download(\(renamedName) -> local)"
            try fm.createDirectory(atPath: localDownloadDir, withIntermediateDirectories: true)
            let downloaded = await drain(
                realSession.download(storageID: storage.id, sources: [renamedPath],
                                     destination: localDownloadDir, preprocessFiles: true),
                label: "download")
            guard downloaded else { throw MTPError.transport("download stream did not complete") }
            print("STEP \(step): PASS")

            step = "verify downloaded bytes (sha256)"
            let downloadedPath = (localDownloadDir as NSString).appendingPathComponent(renamedName)
            guard fm.fileExists(atPath: downloadedPath) else {
                // Kalam may preserve the device folder structure under the destination.
                let found = (try? fm.subpathsOfDirectory(atPath: localDownloadDir)) ?? []
                throw MTPError.invalidResponse("downloaded file not at expected path; found: \(found)")
            }
            let downloadedHash = try sha256Hex(ofFileAt: downloadedPath)
            guard downloadedHash == sourceHash else {
                throw MTPError.invalidResponse("hash mismatch: source \(sourceHash) vs downloaded \(downloadedHash)")
            }
            print("STEP \(step): PASS — hashes identical")

            step = "delete file on device"
            try await realSession.delete(storageID: storage.id, paths: [renamedPath])
            let exists3 = try await realSession.fileExists(storageID: storage.id, paths: [renamedPath])
            guard exists3.first?.exists == false else {
                throw MTPError.invalidResponse("file still exists after delete")
            }
            print("STEP \(step): PASS")

            step = "cleanup test folder on device"
            do {
                try await realSession.delete(storageID: storage.id, paths: [deviceFolder])
                print("STEP \(step): PASS — folder removed")
            } catch {
                print("STEP \(step): WARN — could not delete empty folder (\(error.localizedDescription)); "
                      + "please delete \(deviceFolder) on the phone manually")
            }

            await cleanup(realSession)
            print("INTEGRATION_OK")
        } catch {
            print("STEP \(step): FAILED — \(error.localizedDescription)")
            await cleanup(session)
            print("INTEGRATION_FAILED at step: \(step)")
            exit(1)
        }
    }
}
