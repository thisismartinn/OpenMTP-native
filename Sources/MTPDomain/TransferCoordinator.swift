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
    public var kind: TransferRequest.Kind?
    public var title = ""
    public var detail = ""
    /// 0–100 (Kalam's percent scale).
    public var progressPercent: Float = 0
    public var isIndeterminate = false
    public var speedMBs: Double = 0
    public var isActive = false
    public var canCancel = false
    public var queuedCount = 0
    public var isError = false
    public var failedCount = 0
    public var destinationPath: String?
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
    private var batchFailures: [(label: String, message: String)] = []

    public var state: TransferUIState {
        lock.withLock { _state }
    }

    public init() {}

    public func enqueue(_ request: TransferRequest) {
        let starting: Bool = lock.withLock {
            if activeRequest == nil && queue.isEmpty {
                batchFailures.removeAll()
            }
            queue.append(request)
            return activeRequest == nil
        }
        if starting {
            pump()
        } else {
            mutateState { s, queued in
                s.queuedCount = queued
                if s.isActive && s.isIndeterminate && queued > 0 && s.detail == "Starting…" {
                    s.detail = "\(queued) queued"
                }
            }
        }
    }

    /// Cancelling stops event delivery; Kalam has no cancel API, so the
    /// Go-side transfer may still run to completion in the background.
    public func cancelActive() {
        let taskToCancel: Task<Void, Never>? = lock.withLock {
            cancelled = true
            return activeTask
        }
        taskToCancel?.cancel()
        mutateState { s, _ in
            s.canCancel = false
            s.isIndeterminate = true
            s.detail = "Cancelling… (the device transfer may finish in the background)"
        }
    }

    /// Cancels any active transfer and drains all queued requests (invoking their
    /// completion callbacks with `false` so pending promise continuations never hang).
    public func cancelAll(reason: String = "Device disconnected") {
        let (taskToCancel, dropped): (Task<Void, Never>?, [TransferRequest]) = lock.withLock {
            cancelled = true
            let pending = queue
            queue.removeAll()
            batchFailures.removeAll()
            if activeRequest == nil {
                _state = TransferUIState()
            } else {
                _state.canCancel = false
                _state.queuedCount = 0
                _state.isIndeterminate = true
                _state.detail = reason
            }
            let snapshot = _state
            let handler = onStateChange
            DispatchQueue.main.async { handler?(snapshot) }
            return (activeTask, pending)
        }
        taskToCancel?.cancel()
        for req in dropped {
            req.completion?(false)
        }
    }

    public func dismiss() {
        let running = lock.withLock {
            guard activeRequest == nil else { return true }
            batchFailures.removeAll()
            _state = TransferUIState()
            let snapshot = _state
            let handler = onStateChange
            DispatchQueue.main.async { handler?(snapshot) }
            return false
        }
        _ = running
    }

    // MARK: Internals

    private func mutateState(_ body: (inout TransferUIState, Int) -> Void) {
        lock.withLock {
            body(&_state, queue.count)
            let snapshot = _state
            let handler = onStateChange
            DispatchQueue.main.async { handler?(snapshot) }
        }
    }

    private func mutateStateIfNotCancelled(_ body: (inout TransferUIState, Int) -> Void) {
        lock.withLock {
            guard !cancelled else { return }
            body(&_state, queue.count)
            let snapshot = _state
            let handler = onStateChange
            DispatchQueue.main.async { handler?(snapshot) }
        }
    }

    private func pump() {
        let request: TransferRequest? = lock.withLock {
            guard activeRequest == nil, !queue.isEmpty else { return nil }
            let req = queue.removeFirst()
            activeRequest = req
            cancelled = false

            var s = TransferUIState()
            s.isVisible = true
            s.kind = req.kind
            s.isActive = true
            s.canCancel = true
            s.isIndeterminate = true
            s.queuedCount = queue.count
            s.title = "\(req.kind == .upload ? "Uploading" : "Downloading") \(req.label)"
            s.detail = queue.isEmpty ? "Starting…" : "Starting… • \(queue.count) queued"
            _state = s
            let handler = onStateChange
            DispatchQueue.main.async { handler?(s) }
            return req
        }
        guard let request else { return }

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
                    self.mutateStateIfNotCancelled { st, queued in
                        st.isIndeterminate = true
                        st.queuedCount = queued
                        var detail = "Preparing \(p.name) (\(Self.bytes(p.size)))"
                        if queued > 0 { detail += " • \(queued) queued" }
                        st.detail = detail
                    }
                case let .progress(p):
                    self.mutateStateIfNotCancelled { st, queued in
                        st.queuedCount = queued
                        if p.bulkFileSize.total > 0 {
                            st.isIndeterminate = false
                            st.progressPercent = min(100, max(0, p.bulkFileSize.progress))
                        } else {
                            st.isIndeterminate = true
                        }
                        st.speedMBs = p.speed
                        var detail = "\(Self.bytes(p.bulkFileSize.sent)) of \(Self.bytes(p.bulkFileSize.total))"
                        if p.speed > 0 {
                            detail += " • \(String(format: "%.1f", p.speed)) MB/s"
                        }
                        if queued > 0 {
                            detail += " • \(queued) queued"
                        }
                        st.detail = detail
                    }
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
        lock.withLock {
            activeTask = task
        }
    }

    private func isCancelled() -> Bool {
        lock.withLock { cancelled }
    }

    private func finish(_ request: TransferRequest, succeeded: Bool, failure: MTPError?) {
        let hasNext: Bool = lock.withLock {
            activeRequest = nil
            activeTask = nil
            if let failure {
                batchFailures.append((label: request.label, message: failure.friendlyDescription))
            }
            return !queue.isEmpty
        }

        request.completion?(succeeded)

        if hasNext {
            pump()
            return
        }

        lock.withLock {
            var s = _state
            s.kind = request.kind
            s.isActive = false
            s.canCancel = false
            s.isIndeterminate = false
            s.queuedCount = 0

            if !batchFailures.isEmpty {
                let count = batchFailures.count
                s.isError = true
                s.failedCount = count
                if count == 1 {
                    s.title = "\(batchFailures[0].label) failed"
                    s.detail = batchFailures[0].message
                } else {
                    s.title = "\(count) transfers failed"
                    s.detail = batchFailures.last?.message ?? "Some transfers failed"
                }
                s.destinationPath = nil
            } else if succeeded {
                s.title = "\(request.label) done"
                s.detail = "Completed"
                s.progressPercent = 100
                s.isError = false
                s.failedCount = 0
                s.destinationPath = request.kind == .download ? request.destination : nil
            } else {
                s.title = "\(request.label) cancelled"
                s.detail = "Cancelled in app (device may have finished in the background)"
                s.isError = false
                s.failedCount = 0
                s.destinationPath = nil
            }
            batchFailures.removeAll()
            _state = s
            let handler = onStateChange
            DispatchQueue.main.async { handler?(s) }
        }
    }

    private static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
}
