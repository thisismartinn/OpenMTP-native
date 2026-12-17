import Foundation
import IOKit

// IOKit matching notifications fire a C callback with no context pointer
// we can use for captures, so events funnel through a shared box holding
// the current handler.
private final class USBWatcherBox: @unchecked Sendable {
    static let shared = USBWatcherBox()
    private let lock = NSLock()
    private var _handler: (@Sendable () -> Void)?

    var handler: (@Sendable () -> Void)? {
        get { lock.withLock { _handler } }
        set { lock.withLock { _handler = newValue } }
    }

    func fire() {
        handler?()
    }
}

private func usbDeviceCallback(refcon: UnsafeMutableRawPointer?, iterator: io_iterator_t) {
    var device = IOIteratorNext(iterator)
    while device != IO_OBJECT_NULL {
        IOObjectRelease(device)
        device = IOIteratorNext(iterator)
    }
    DispatchQueue.main.async { USBWatcherBox.shared.fire() }
}

/// Watches USB for Android/MTP devices appearing or disappearing using IOKit
/// matching notifications. Enumeration filters by known Android/MTP vendor IDs
/// (excluding USB hubs) so unrelated USB peripherals are ignored.
final class USBDeviceWatcher: @unchecked Sendable {
    struct DetectedDevice: Equatable {
        var vendorID: Int
        var productID: Int
        var name: String
    }

    /// Known Android & MTP vendor IDs (Google/Pixel/Nothing, Samsung, Motorola,
    /// Huawei/Honor, Xiaomi/Redmi/POCO, LG, Qualcomm, HTC, OnePlus, Sony,
    /// OPPO/Realme, vivo, ASUS, Lenovo, ZTE, MediaTek, Meta/Quest, Fairphone,
    /// Nokia/HMD, Amazon Kindle/Fire, Garmin, Onyx Boox/Rockchip).
    static let androidVendorIDs: Set<Int> = [
        0x18D1, // Google / Pixel / Nothing
        0x04E8, // Samsung
        0x22B8, // Motorola
        0x12D1, // Huawei / Honor
        0x2717, // Xiaomi / Redmi / POCO
        0x1004, // LG
        0x05C6, // Qualcomm
        0x0BB4, // HTC
        0x2A70, // OnePlus
        0x0FCE, // Sony
        0x22D9, // OPPO / Realme
        0x2D95, // vivo / iQOO
        0x0B05, // ASUS
        0x17EF, // Lenovo
        0x19D2, // ZTE
        0x0E8D, // MediaTek
        0x2833, // Meta / Quest
        0x3482, // Nothing (alt)
        0x35B2, // Nothing Technology
        0x2AE5, // Fairphone
        0x0421, // Nokia
        0x2E04, // HMD Global
        0x1949, // Amazon Kindle / Fire
        0x091E, // Garmin
        0x2207, // Rockchip / Onyx Boox
    ]

    private var port: IONotificationPortRef?
    private var matchedIterator: io_iterator_t = IO_OBJECT_NULL
    private var terminatedIterator: io_iterator_t = IO_OBJECT_NULL
    private var started = false
    private let lock = NSLock()

    deinit {
        stop()
    }

    static func detectAndroidDevices() -> [DetectedDevice] {
        var results: [DetectedDevice] = []
        var iterator: io_iterator_t = IO_OBJECT_NULL
        let matching = IOServiceMatching("IOUSBHostDevice")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS,
              iterator != IO_OBJECT_NULL else {
            return results
        }
        defer { IOObjectRelease(iterator) }
        var device = IOIteratorNext(iterator)
        while device != IO_OBJECT_NULL {
            let vendor = propertyInt(device, key: "idVendor")
            let deviceClass = propertyInt(device, key: "bDeviceClass")
            if let vendor, androidVendorIDs.contains(vendor), deviceClass != 9 {
                results.append(DetectedDevice(
                    vendorID: vendor,
                    productID: propertyInt(device, key: "idProduct") ?? 0,
                    name: propertyString(device, key: "USB Product Name") ?? "Android device"))
            }
            IOObjectRelease(device)
            device = IOIteratorNext(iterator)
        }
        return results
    }

    private static func propertyInt(_ entry: io_object_t, key: String) -> Int? {
        guard let cf = IORegistryEntryCreateCFProperty(
            entry, key as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively)) else {
            return nil
        }
        return (cf.takeRetainedValue() as? NSNumber)?.intValue
    }

    private static func propertyString(_ entry: io_object_t, key: String) -> String? {
        guard let cf = IORegistryEntryCreateCFProperty(
            entry, key as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively)) else {
            return nil
        }
        return cf.takeRetainedValue() as? String
    }

    /// - Parameter onChange: called on the main queue when an Android/MTP USB
    ///   device is attached or removed, passing whether any such device is present.
    func start(onChange: @escaping @Sendable (Bool) -> Void) {
        lock.withLock {
            guard !started else { return }
            started = true

            USBWatcherBox.shared.handler = {
                let present = !Self.detectAndroidDevices().isEmpty
                if ProcessInfo.processInfo.environment["OPENMTP_DEBUG"] == "1" {
                    FileHandle.standardError.write(Data(
                        "[OpenMTPNative/USB] change -> androidPresent=\(present)\n".utf8))
                }
                onChange(present)
            }

            guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
            self.port = port
            if let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() {
                CFRunLoopAddSource(CFRunLoopGetMain(), source, CFRunLoopMode.defaultMode)
            }

            let matched = IOServiceMatching("IOUSBHostDevice")
            _ = IOServiceAddMatchingNotification(
                port, kIOMatchedNotification, matched, usbDeviceCallback, nil, &matchedIterator)
            let terminated = IOServiceMatching("IOUSBHostDevice")
            _ = IOServiceAddMatchingNotification(
                port, kIOTerminatedNotification, terminated, usbDeviceCallback, nil, &terminatedIterator)

            // Both iterators must be drained immediately to arm future notifications.
            drain(matchedIterator)
            drain(terminatedIterator)

            if ProcessInfo.processInfo.environment["OPENMTP_DEBUG"] == "1" {
                let found = Self.detectAndroidDevices()
                FileHandle.standardError.write(Data(
                    "[OpenMTPNative/USB] watcher started, android devices present: \(found)\n".utf8))
            }
        }
    }

    func stop() {
        lock.withLock {
            guard started else { return }
            started = false
            USBWatcherBox.shared.handler = nil
            if let port {
                if let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() {
                    CFRunLoopRemoveSource(CFRunLoopGetMain(), source, CFRunLoopMode.defaultMode)
                }
                IONotificationPortDestroy(port)
                self.port = nil
            }
            if matchedIterator != IO_OBJECT_NULL {
                IOObjectRelease(matchedIterator)
                matchedIterator = IO_OBJECT_NULL
            }
            if terminatedIterator != IO_OBJECT_NULL {
                IOObjectRelease(terminatedIterator)
                terminatedIterator = IO_OBJECT_NULL
            }
        }
    }

    private func drain(_ iterator: io_iterator_t) {
        guard iterator != IO_OBJECT_NULL else { return }
        var device = IOIteratorNext(iterator)
        while device != IO_OBJECT_NULL {
            IOObjectRelease(device)
            device = IOIteratorNext(iterator)
        }
    }
}
