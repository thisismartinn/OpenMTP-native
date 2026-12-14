import Foundation
import IOKit

// IOKit matching notifications fire a C callback with no context pointer
// we can use for captures, so (like the Kalam trampolines) events funnel
// through a shared box holding the current handler.
private final class USBWatcherBox: @unchecked Sendable {
    static let shared = USBWatcherBox()
    private let lock = NSLock()
    private var _handler: (() -> Void)?
    var handler: (() -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _handler }
        set { lock.lock(); defer { lock.unlock() }; _handler = newValue }
    }
    func fire() { handler?() }
}

private func usbDeviceCallback(refcon: UnsafeMutableRawPointer?, iterator: io_iterator_t) {
    var device = IOIteratorNext(iterator)
    while device != IO_OBJECT_NULL {
        IOObjectRelease(device)
        device = IOIteratorNext(iterator)
    }
    DispatchQueue.main.async { USBWatcherBox.shared.fire() }
}

/// Watches USB for Android/MTP devices appearing or disappearing, using
/// IOKit matching notifications. Enumeration filters by known Android
/// vendor IDs (and excludes hubs), so unrelated USB events are ignored.
final class USBDeviceWatcher: @unchecked Sendable {
    struct DetectedDevice: Equatable {
        var vendorID: Int
        var productID: Int
        var name: String
    }

    /// Google/Nothing (0x18D1), Samsung, Motorola, Huawei, Xiaomi, LG,
    /// Qualcomm, HTC, OnePlus/OPPO (0x2A70), Sony.
    static let androidVendorIDs: Set<Int> = [
        0x18D1, 0x04E8, 0x22B8, 0x12D1, 0x2717, 0x1004, 0x05C6, 0x0BB4, 0x2A70, 0x0FCE,
    ]

    private var port: IONotificationPortRef?
    private var matchedIterator: io_iterator_t = IO_OBJECT_NULL
    private var terminatedIterator: io_iterator_t = IO_OBJECT_NULL
    private var started = false
    private let lock = NSLock()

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

    /// - Parameter onChange: called on the main queue with whether any
    ///   Android USB device is currently present.
    func start(onChange: @escaping (Bool) -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard !started else { return }
        started = true

        USBWatcherBox.shared.handler = { [weak self] in
            guard let self else { return }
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
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, CFRunLoopMode.defaultMode)
        }

        let matched = IOServiceMatching("IOUSBHostDevice")
        _ = IOServiceAddMatchingNotification(
            port, kIOMatchedNotification, matched, usbDeviceCallback, nil, &matchedIterator)
        let terminated = IOServiceMatching("IOUSBHostDevice")
        _ = IOServiceAddMatchingNotification(
            port, kIOTerminatedNotification, terminated, usbDeviceCallback, nil, &terminatedIterator)
        // Drain the initial matched set so the first callback isn't a
        // stale replay of already-present devices.
        drain(matchedIterator)

        if ProcessInfo.processInfo.environment["OPENMTP_DEBUG"] == "1" {
            let found = Self.detectAndroidDevices()
            FileHandle.standardError.write(Data(
                "[OpenMTPNative/USB] watcher started, android devices present: \(found)\n".utf8))
        }
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        guard started else { return }
        started = false
        USBWatcherBox.shared.handler = nil
        if let port {
            if let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() {
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, CFRunLoopMode.defaultMode)
            }
            IONotificationPortDestroy(port)
            self.port = nil
        }
        if matchedIterator != IO_OBJECT_NULL { IOObjectRelease(matchedIterator); matchedIterator = IO_OBJECT_NULL }
        if terminatedIterator != IO_OBJECT_NULL { IOObjectRelease(terminatedIterator); terminatedIterator = IO_OBJECT_NULL }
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
