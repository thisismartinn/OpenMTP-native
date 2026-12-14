import Foundation
import KalamBridge
import MTPDomain

// Phase 2 exit test: the Swift equivalent of Scripts/kalam-probe.c.
// Usage: swift run kalam-swift-probe   (phone connected, MTP/File-Transfer mode)

@main
struct KalamProbe {
    static func main() async {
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
