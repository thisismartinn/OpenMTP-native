import Foundation

/// One queued upload or download job.
public struct TransferRequest: Sendable {
    public enum Kind: Sendable { case upload, download }

    public var kind: Kind
    public var label: String
    public var session: any MTPDeviceSession
    public var storageID: UInt32
    /// Local paths for uploads, device paths for downloads.
    public var sources: [String]
    /// Device directory for uploads, local directory for downloads.
    public var destination: String
    /// Called on completion (true = succeeded) on an arbitrary queue.
    public var completion: (@Sendable (Bool) -> Void)?

    public init(kind: Kind, label: String, session: any MTPDeviceSession,
                storageID: UInt32, sources: [String], destination: String,
                completion: (@Sendable (Bool) -> Void)? = nil) {
        self.kind = kind
        self.label = label
        self.session = session
        self.storageID = storageID
        self.sources = sources
        self.destination = destination
        self.completion = completion
    }
}

public struct TransferUIState: Sendable, Equatable {
    public var isVisible = false
    public var title = ""
    public var detail = ""
    /// 0–100 (Kalam's percent scale).
    public var progressPercent: Float = 0
    public var speedMBs: Double = 0
    public var isActive = false
    public var canCancel = false
    public var queuedCount = 0
    public var isError = false
    public init() {}
}

/// Serializes transfers (one at a time, rest queued) and publishes
/// UI-facing state on the main queue.
public final class TransferCoordinator: @unchecked Sendable {
    /// Invoked on the main queue whenever `state` changes.
    public var onStateChange: (@Sendable (TransferUIState) -> Void)?

    private let lock = NSLock()
    private var _state = TransferUIState()
    private var queue: [TransferRequest] = []
    private var activeRequest: TransferRequest?
    private var activeTask: Task<Void, Never>?
    private var cancelled = false

    public private(set) var state: TransferUIState {
        get { lock.lock(); defer { lock.unlock() }; return _state }
        set { lock.lock(); _state = newValue; lock.unlock() }
    }

    public init() {}

    public func enqueue(_ request: TransferRequest) {
        lock.lock()
        queue.append(request)
        let starting = !isRunningLocked
        lock.unlock()
        if starting {
            pump()
        } else {
            updateQueuedCount()
        }
    }

    /// Cancelling stops event delivery; Kalam has no cancel API, so the
    /// Go-side transfer may still run to completion in the background.
    public func cancelActive() {
        lock.lock()
        cancelled = true
        lock.unlock()
        activeTask?.cancel()
        var s = state
        s.canCancel = false
        s.detail = "Cancelling… (the device transfer may finish in the background)"
        setState(s)
    }

    public func dismiss() {
        lock.lock()
        let running = activeRequest != nil
        lock.unlock()
        guard !running else { return }
        setState(TransferUIState())
    }

    // MARK: Internals

    private var isRunningLocked: Bool { activeRequest != nil }

    private func setState(_ s: TransferUIState) {
        state = s
        let handler = onStateChange
        DispatchQueue.main.async { handler?(s) }
    }

    private func updateQueuedCount() {
        var s = state
        s.queuedCount = queueCount()
        setState(s)
    }

    private func queueCount() -> Int {
        lock.lock(); defer { lock.unlock() }; return queue.count
    }

    private func pump() {
        lock.lock()
        guard activeRequest == nil, !queue.isEmpty else { lock.unlock(); return }
        let request = queue.removeFirst()
        activeRequest = request
        cancelled = false
        let remaining = queue.count
        lock.unlock()

        var s = TransferUIState()
        s.isVisible = true
        s.isActive = true
        s.canCancel = true
        s.queuedCount = remaining
        s.title = "\(request.kind == .upload ? "Uploading" : "Downloading") \(request.label)"
        s.detail = remaining > 0 ? "\(remaining) queued" : "Starting…"
        setState(s)

        let task = Task { [weak self] in
            guard let self else { return }
            let stream: AsyncStream<TransferEvent>
            switch request.kind {
            case .upload:
                stream = request.session.upload(storageID: request.storageID,
                                                sources: request.sources,
                                                destination: request.destination,
                                                preprocessFiles: true)
            case .download:
                stream = request.session.download(storageID: request.storageID,
                                                  sources: request.sources,
                                                  destination: request.destination,
                                                  preprocessFiles: true)
            }

            var succeeded = false
            var failure: MTPError?
            for await event in stream {
                if self.isCancelled() { break }
                switch event {
                case let .preprocess(p):
                    var st = self.state
                    st.detail = "Preparing \(p.name) (\(Self.bytes(p.size)))"
                    self.setState(st)
                case let .progress(p):
                    var st = self.state
                    st.progressPercent = min(100, max(0, p.bulkFileSize.progress))
                    st.speedMBs = p.speed
                    st.detail = "\(Self.bytes(p.bulkFileSize.sent)) of \(Self.bytes(p.bulkFileSize.total))"
                        + (p.speed > 0 ? " • \(String(format: "%.1f", p.speed)) MB/s" : "")
                    self.setState(st)
                case .completed:
                    succeeded = true
                case let .failed(error):
                    failure = error
                }
                if failure != nil { break }
            }
            if self.isCancelled() { succeeded = false }
            self.finish(request, succeeded: succeeded, failure: failure)
        }
        lock.lock()
        activeTask = task
        lock.unlock()
    }

    private func isCancelled() -> Bool {
        lock.lock(); defer { lock.unlock() }; return cancelled
    }

    private func finish(_ request: TransferRequest, succeeded: Bool, failure: MTPError?) {
        lock.lock()
        activeRequest = nil
        activeTask = nil
        let hasNext = !queue.isEmpty
        lock.unlock()

        request.completion?(succeeded)

        if hasNext {
            pump()
            return
        }
        var s = state
        s.isActive = false
        s.canCancel = false
        s.queuedCount = 0
        if let failure {
            s.title = "\(request.label) failed"
            s.detail = failure.localizedDescription
            s.isError = true
        } else if succeeded {
            s.title = "\(request.label) done"
            s.detail = "Completed"
            s.progressPercent = 100
            s.isError = false
        } else {
            s.title = "\(request.label) cancelled"
            s.detail = "Cancelled in app (device may have finished in the background)"
            s.isError = false
        }
        setState(s)
    }

    private static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .binary)
    }
}
