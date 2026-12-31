// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// One synchronous consumer on a background worker. Start, freeze and stop
/// the query on its own serial operation queue, including in a CLI process
/// whose main thread may be waiting for the scan to finish.
final class SpotlightGather: @unchecked Sendable {
    enum Status { case ready, unavailable, cancelled, timedOut }

    private let query: NSMetadataQuery
    private let queue = OperationQueue()
    private let signal = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var outcome: Status?
    // Read or changed only on queue.
    private var observation: NSObjectProtocol?
    private var started = false

    init(_ query: NSMetadataQuery) {
        self.query = query
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        query.operationQueue = queue
    }

    private func finish(_ value: Status) {
        lock.withLock {
            guard outcome == nil else { return }
            outcome = value
            signal.signal()
        }
    }

    private func begin() {
        guard lock.withLock({ outcome == nil }) else { return }
        observation = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering,
                                                               object: query, queue: nil) { [weak self] _ in
            self?.queue.addOperation { [weak self] in
                guard let self, self.started, self.lock.withLock({ self.outcome == nil }) else { return }
                self.query.disableUpdates()
                self.finish(.ready)
            }
        }
        started = query.start()
        if !started { finish(.unavailable) }
    }

    /// Only the ready path can enumerate results. The caller must call stop()
    /// after consuming them. A slow provider cannot keep the caller waiting.
    func wait(deadline: DispatchTime, cancellation: Progress) -> Status {
        guard !cancellation.isCancelled else { return .cancelled }
        guard .now() < deadline else { return .timedOut }
        queue.addOperation { self.begin() }
        while true {
            if cancellation.isCancelled { finish(.cancelled); return .cancelled }
            if DispatchTime.now() >= deadline { finish(.timedOut); return .timedOut }
            if let value = lock.withLock({ outcome }) { return value }
            _ = signal.wait(timeout: min(deadline, .now() + .milliseconds(50)))
        }
    }

    func stop() {
        queue.addOperation {
            if let observation = self.observation {
                NotificationCenter.default.removeObserver(observation)
                self.observation = nil
            }
            if self.started {
                self.started = false
                self.query.stop()
            }
        }
    }
}
