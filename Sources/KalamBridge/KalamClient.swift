import Foundation
import MTPDomain

// MARK: - C callback trampolines
//
// Kalam's C ABI is `void (*)(char *json)` with no user-context pointer, so
// distinct @convention(c) trampolines for the three callback roles forward
// into a shared box. All Kalam calls are serialized on one queue (Kalam
// keeps global device state), which makes the box's "current handler"
// unambiguous. The JSON char* is copied to a Swift String synchronously
// here, while the pointer is still valid.

typealias KalamCallback = @convention(c) (UnsafePointer<CChar>?) -> Void
typealias KalamFnNoArg = @convention(c) (KalamCallback?) -> Void
typealias KalamFnOneArg = @convention(c) (UnsafePointer<CChar>?, KalamCallback?) -> Void
typealias KalamFnTransfer = @convention(c) (UnsafePointer<CChar>?, KalamCallback?, KalamCallback?, KalamCallback?) -> Void

final class KalamCallbackBox: @unchecked Sendable {
    static let shared = KalamCallbackBox()
    private let lock = NSLock()
    private var _done: ((String) -> Void)?
    private var _preprocess: ((String) -> Void)?
    private var _progress: ((String) -> Void)?

    var doneHandler: ((String) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _done }
        set { lock.lock(); defer { lock.unlock() }; _done = newValue }
    }
    var preprocessHandler: ((String) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _preprocess }
        set { lock.lock(); defer { lock.unlock() }; _preprocess = newValue }
    }
    var progressHandler: ((String) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _progress }
        set { lock.lock(); defer { lock.unlock() }; _progress = newValue }
    }

    func fireDone(_ json: UnsafePointer<CChar>?) { doneHandler?(Self.copy(json)) }
    func firePreprocess(_ json: UnsafePointer<CChar>?) { preprocessHandler?(Self.copy(json)) }
    func fireProgress(_ json: UnsafePointer<CChar>?) { progressHandler?(Self.copy(json)) }

    private static func copy(_ json: UnsafePointer<CChar>?) -> String {
        guard let json else { return "" }
        return String(cString: json)
    }
}

private func kalamDoneTrampoline(_ json: UnsafePointer<CChar>?) {
    KalamCallbackBox.shared.fireDone(json)
}
private func kalamPreprocessTrampoline(_ json: UnsafePointer<CChar>?) {
    KalamCallbackBox.shared.firePreprocess(json)
}
private func kalamProgressTrampoline(_ json: UnsafePointer<CChar>?) {
    KalamCallbackBox.shared.fireProgress(json)
}

// MARK: - Client

/// Loads `kalam-seg5.dylib` with `dlopen` (the same runtime-loading pattern
/// upstream uses via koffi) and invokes its FFI functions on a serial queue,
/// bridging callbacks to async/await.
public final class KalamClient: @unchecked Sendable {
    private let queue = DispatchQueue(
        label: "com.thisismartinn.OpenMTPNative.kalam", qos: .userInitiated)

    private let fnInitialize: KalamFnNoArg
    private let fnFetchDeviceInfo: KalamFnNoArg
    private let fnFetchStorages: KalamFnNoArg
    private let fnDispose: KalamFnNoArg
    private let fnWalk: KalamFnOneArg
    private let fnMakeDirectory: KalamFnOneArg
    private let fnRenameFile: KalamFnOneArg
    private let fnDeleteFile: KalamFnOneArg
    private let fnFileExists: KalamFnOneArg
    private let fnUploadFiles: KalamFnTransfer
    private let fnDownloadFiles: KalamFnTransfer

    public init(path: String) throws {
        let absolute: String
        if path.hasPrefix("/") {
            absolute = path
        } else {
            absolute = (FileManager.default.currentDirectoryPath as NSString)
                .appendingPathComponent(path)
        }
        guard let handle = dlopen(absolute, RTLD_NOW) else {
            let err = dlerror().map { String(cString: $0) } ?? "unknown dlopen error"
            throw MTPError.transport("dlopen(\(absolute)) failed: \(err)")
        }

        func symbol<T>(_ name: String, as type: T.Type) throws -> T {
            guard let pointer = dlsym(handle, name) else {
                throw MTPError.transport("dlsym(\(name)) failed in \(absolute)")
            }
            return unsafeBitCast(pointer, to: T.self)
        }
        fnInitialize = try symbol("Initialize", as: KalamFnNoArg.self)
        fnFetchDeviceInfo = try symbol("FetchDeviceInfo", as: KalamFnNoArg.self)
        fnFetchStorages = try symbol("FetchStorages", as: KalamFnNoArg.self)
        fnDispose = try symbol("Dispose", as: KalamFnNoArg.self)
        fnWalk = try symbol("Walk", as: KalamFnOneArg.self)
        fnMakeDirectory = try symbol("MakeDirectory", as: KalamFnOneArg.self)
        fnRenameFile = try symbol("RenameFile", as: KalamFnOneArg.self)
        fnDeleteFile = try symbol("DeleteFile", as: KalamFnOneArg.self)
        fnFileExists = try symbol("FileExists", as: KalamFnOneArg.self)
        fnUploadFiles = try symbol("UploadFiles", as: KalamFnTransfer.self)
        fnDownloadFiles = try symbol("DownloadFiles", as: KalamFnTransfer.self)
    }

    /// Search order for the dylib: `$KALAM_DYLIB`, cwd-relative
    /// `Vendor/lib/arm64/kalam-seg5.dylib` (dev), executable-relative
    /// `../../Vendor/...` (SwiftPM `.build/debug`), then app-bundle
    /// `Contents/Frameworks/kalam-seg5.dylib`.
    public static func locateDylib() -> String? {
        let fm = FileManager.default
        func existing(_ path: String) -> String? { fm.fileExists(atPath: path) ? path : nil }

        if let env = ProcessInfo.processInfo.environment["KALAM_DYLIB"],
           let found = existing(env) { return found }

        let cwd = fm.currentDirectoryPath
        if let found = existing((cwd as NSString).appendingPathComponent("Vendor/lib/arm64/kalam-seg5.dylib")) {
            return found
        }

        if let exe = Bundle.main.executableURL {
            // .build/debug/<exe> -> repo root is three levels up from the exe dir's parent chain:
            // exeDir = .build/debug; root = exeDir/../.. 
            let exeDir = exe.deletingLastPathComponent()
            let root = exeDir.deletingLastPathComponent().deletingLastPathComponent()
            if let found = existing(root.appendingPathComponent("Vendor/lib/arm64/kalam-seg5.dylib").path) {
                return found
            }
            // Same directory as the executable (packaged .app: Contents/MacOS is one level
            // below Contents, Frameworks is a sibling).
            let frameworks = exeDir.deletingLastPathComponent()
                .appendingPathComponent("Frameworks/kalam-seg5.dylib")
            if let found = existing(frameworks.path) { return found }
        }

        if let found = existing(Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/kalam-seg5.dylib").path) {
            return found
        }
        return nil
    }

    public static func locateAndLoad() throws -> KalamClient {
        guard let path = locateDylib() else {
            throw MTPError.transport(
                "kalam-seg5.dylib not found (run ./Scripts/build-kalam.sh, or set KALAM_DYLIB)")
        }
        return try KalamClient(path: path)
    }

    // MARK: Raw calls (return the callback's JSON string)

    public func initialize() async throws -> String { try await call { self.fnInitialize($0) } }
    public func fetchDeviceInfo() async throws -> String { try await call { self.fnFetchDeviceInfo($0) } }
    public func fetchStorages() async throws -> String { try await call { self.fnFetchStorages($0) } }
    public func dispose() async throws -> String { try await call { self.fnDispose($0) } }

    public func walk(json: String) async throws -> String {
        try await call { cb in json.withCString { self.fnWalk($0, cb) } }
    }
    public func makeDirectory(json: String) async throws -> String {
        try await call { cb in json.withCString { self.fnMakeDirectory($0, cb) } }
    }
    public func renameFile(json: String) async throws -> String {
        try await call { cb in json.withCString { self.fnRenameFile($0, cb) } }
    }
    public func deleteFile(json: String) async throws -> String {
        try await call { cb in json.withCString { self.fnDeleteFile($0, cb) } }
    }
    public func fileExists(json: String) async throws -> String {
        try await call { cb in json.withCString { self.fnFileExists($0, cb) } }
    }

    public func uploadFiles(json: String,
                            preprocess: @escaping (String) -> Void,
                            progress: @escaping (String) -> Void) async throws -> String {
        try await call(preprocess: preprocess, progress: progress) { cbs in
            json.withCString { self.fnUploadFiles($0, cbs.0, cbs.1, cbs.2) }
        }
    }

    public func downloadFiles(json: String,
                              preprocess: @escaping (String) -> Void,
                              progress: @escaping (String) -> Void) async throws -> String {
        try await call(preprocess: preprocess, progress: progress) { cbs in
            json.withCString { self.fnDownloadFiles($0, cbs.0, cbs.1, cbs.2) }
        }
    }

    // MARK: Continuation plumbing

    private func call(_ invoke: @escaping (KalamCallback?) -> Void) async throws -> String {
        try await perform { box, done in
            box.doneHandler = done
            invoke(kalamDoneTrampoline)
            box.doneHandler = nil
        }
    }

    private func call(preprocess: @escaping (String) -> Void,
                      progress: @escaping (String) -> Void,
                      _ invoke: @escaping ((KalamCallback?, KalamCallback?, KalamCallback?)) -> Void) async throws -> String {
        try await perform { box, done in
            box.doneHandler = done
            box.preprocessHandler = preprocess
            box.progressHandler = progress
            invoke((kalamPreprocessTrampoline, kalamProgressTrampoline, kalamDoneTrampoline))
            box.doneHandler = nil
            box.preprocessHandler = nil
            box.progressHandler = nil
        }
    }

    private func perform(_ body: @escaping (KalamCallbackBox, @escaping (String) -> Void) -> Void) async throws -> String {
        let box = KalamCallbackBox.shared
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            queue.async {
                final class Once: @unchecked Sendable {
                    let lock = NSLock(); var resumed = false
                }
                let once = Once()
                let done: (String) -> Void = { json in
                    once.lock.lock(); defer { once.lock.unlock() }
                    if !once.resumed {
                        once.resumed = true
                        continuation.resume(returning: json)
                    }
                }
                body(box, done)
                once.lock.lock(); let already = once.resumed; once.lock.unlock()
                if !already {
                    continuation.resume(throwing: MTPError.transport(
                        "Kalam call returned without invoking its callback"))
                }
            }
        }
    }
}
