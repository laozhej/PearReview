// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

struct FileScanIssue: Identifiable, Hashable {
    enum Kind: String {
        case permission, timedOut, notStarted, sizeUnavailable, other
    }

    var id: String { kind.rawValue + ":" + path }
    let path: String
    let kind: Kind
    let reason: String

    /// Optional search locations often do not exist. Only report errors for
    /// locations that failed for another reason, using the OS error codes.
    init?(path: String, error: Error) {
        var current: NSError? = error as NSError
        var seen = Set<ObjectIdentifier>()
        while let cause = current, seen.insert(ObjectIdentifier(cause)).inserted {
            switch (cause.domain, cause.code) {
            case (NSCocoaErrorDomain, NSFileNoSuchFileError),
                 (NSCocoaErrorDomain, NSFileReadNoSuchFileError),
                 (NSPOSIXErrorDomain, Int(ENOENT)):
                return nil
            case (NSCocoaErrorDomain, NSFileReadNoPermissionError),
                 (NSCocoaErrorDomain, NSFileWriteNoPermissionError),
                 (NSPOSIXErrorDomain, Int(EACCES)),
                 (NSPOSIXErrorDomain, Int(EPERM)):
                self.init(path: path, kind: .permission, reason: cause.localizedDescription)
                return
            default:
                current = cause.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        self.init(path: path, kind: .other, reason: error.localizedDescription)
    }

    static func detail(path: String, changed: Bool) -> Self {
        if changed {
            return Self(path: path, kind: .other,
                        reason: String(localized: "The item changed or became unavailable during the scan."))
        }
        return Self(path: path, kind: .sizeUnavailable, reason: String(localized: "Size unavailable"))
    }

    init(path: String, kind: Kind, reason: String) {
        self.path = path
        self.kind = kind
        self.reason = reason
    }
}

/// Each directory job gets its own handle, including when overlapping searches
/// reach the same path. All handles share the deadline and the four workers.
final class FileScanSession: @unchecked Sendable {
    private let scheduler: Scheduler
    private let jobID: Int

    private init(scheduler: Scheduler, jobID: Int) {
        self.scheduler = scheduler
        self.jobID = jobID
    }

    var isActive: Bool { scheduler.isActive }

    func reading(path: String) {
        scheduler.markReading(jobID, path: path)
    }

    func recordFailure(path: String, error: Error) {
        if let issue = FileScanIssue(path: path, error: error) {
            scheduler.record(issue)
        }
    }

    func enqueue(path: String, privacySensitive: Bool = false,
                 read: @escaping (FileScanSession) -> Void) {
        scheduler.add(path: path, isRoot: false, privacySensitive: privacySensitive, read: read)
    }

    static func collect(
        paths: [String], timeout: TimeInterval = 15, cancellation: Progress? = nil,
        privacyIdleTimeout: TimeInterval? = nil,
        read: @escaping (String, FileScanSession) -> Void
    ) -> [FileScanIssue] {
        // A cancelled GUI request is discarded by the caller, never a completed result.
        guard cancellation?.isCancelled != true else { return [] }
        let scheduler = Scheduler(timeout: timeout, privacyIdleTimeout: privacyIdleTimeout)
        var scheduled = Set<String>()
        for path in paths where scheduled.insert(path).inserted {
            scheduler.add(path: path, isRoot: true) { session in read(path, session) }
        }
        return scheduler.run(cancellation: cancellation)
    }

    // Cancelling an Operation cannot interrupt open(2). While macOS holds
    // a privacy read, later reviews wait for that same path without piling
    // up more system calls. A waiting review can still leave on its own
    // deadline. It always performs a fresh read once it gets the slot.
    private final class PrivacyReads: @unchecked Sendable {
        private let condition = NSCondition()
        private var active: Set<String> = []

        func perform(path: String, session: FileScanSession, read: (FileScanSession) -> Void) {
            condition.lock()
            while active.contains(path), session.isActive { condition.wait() }
            guard session.isActive else {
                condition.unlock()
                return
            }
            active.insert(path)
            condition.unlock()
            defer {
                condition.lock()
                active.remove(path)
                condition.broadcast()
                condition.unlock()
            }
            read(session)
        }

        func sessionEnded() {
            condition.withLock { condition.broadcast() }
        }
    }

    private static let privacyReads = PrivacyReads()

    private final class Scheduler: @unchecked Sendable {
        private struct Job {
            var path: String
            let ordinary: Bool
            var started = false
        }

        // Classify a known privacy surface for scheduling only. The OS error,
        // if any, still determines the reported issue. Match directory boundaries.
        private static let privacyDirectories: [(path: String, descendants: String)] = {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let paths = [
                "Desktop", "Documents", "Downloads",
                "Library/Calendars", "Library/CloudStorage", "Library/Mail", "Library/Messages",
                "Library/Mobile Documents", "Library/Reminders", "Library/Safari",
                "Library/Application Support/AddressBook", "Library/Application Support/com.apple.TCC",
                // These can stall even when reached as ordinary Application Support children.
                "Library/Application Support/CallHistoryTransactions", "Library/Application Support/CallHistoryDB",
                "Library/Application Support/CloudDocs", "Library/Application Support/MobileSync",
                "Library/Caches/com.apple.Music",
                "Library/Application Support/com.apple.sharedfilelist"
            ].map { home + "/" + $0 } + ["/Library/Application Support/com.apple.TCC"]
            return paths.map { ($0, $0 + "/") }
        }()

        private static let containerPrefixes: [String] = {
            let library = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/"
            return [library + "Containers/", library + "Group Containers/"]
        }()

        private static func usesPrivacyQueue(_ path: String) -> Bool {
            // Listing the top-level Containers directory is ordinary work.
            // Opening individual containers can require separate authorization.
            privacyDirectories.contains { path == $0.path || path.hasPrefix($0.descendants) }
                || containerPrefixes.contains(where: path.hasPrefix)
        }

        private let generalQueue = OperationQueue()
        private let privacyQueue = OperationQueue()
        private let wake = DispatchSemaphore(value: 0)
        private let privacyIdleTimeout: TimeInterval?
        // Measure a blocked privacy read from its own last progress. Work on
        // other queues cannot keep resetting this timer. Ordinary jobs always
        // get their full budget, even when the privacy timer has expired.
        private var lastPrivacyProgress: DispatchTime?
        private var ordinaryPending = 0
        private let lock = NSLock()
        private let deadline: DispatchTime
        private var closed = false
        private var nextID = 0
        private var pending: [Int: Job] = [:]
        private var failures: [String: FileScanIssue] = [:]

        init(timeout: TimeInterval, privacyIdleTimeout: TimeInterval?) {
            self.privacyIdleTimeout = privacyIdleTimeout
            deadline = .now() + timeout
            // A stalled privacy request may occupy its worker until the OS
            // returns. Reserve independent capacity for the ordinary reads.
            generalQueue.maxConcurrentOperationCount = 3
            privacyQueue.maxConcurrentOperationCount = 1
            for queue in [generalQueue, privacyQueue] {
                queue.qualityOfService = .userInitiated
                queue.isSuspended = true
            }
        }

        private var withinDeadline: Bool { !closed && DispatchTime.now() < deadline }

        var isActive: Bool {
            lock.withLock { withinDeadline }
        }

        func add(path: String, isRoot: Bool, privacySensitive: Bool = false,
                 read: @escaping (FileScanSession) -> Void) {
            let ordinary = !privacySensitive && !Self.usesPrivacyQueue(path)
            let queue = ordinary ? generalQueue : privacyQueue
            lock.withLock {
                // Register every initial root even if the deadline is already up.
                guard isRoot || withinDeadline else { return }
                let id = nextID
                nextID += 1
                pending[id] = Job(path: path, ordinary: ordinary)
                if ordinary { ordinaryPending += 1 }
                let operation = BlockOperation {
                    guard self.markReading(id, path: path) else { return }
                    let session = FileScanSession(scheduler: self, jobID: id)
                    if ordinary {
                        read(session)
                    } else {
                        FileScanSession.privacyReads.perform(path: path, session: session, read: read)
                    }
                    self.lock.withLock {
                        guard self.withinDeadline else { return }
                        self.pending[id] = nil
                        if ordinary {
                            self.ordinaryPending -= 1
                        } else {
                            self.lastPrivacyProgress = .now()
                        }
                        if self.pending.isEmpty || (ordinary && self.ordinaryPending == 0 && self.privacyIdleTimeout != nil) {
                            self.wake.signal()
                        }
                    }
                }
                operation.queuePriority = isRoot ? .normal : .low
                queue.addOperation(operation)
            }
        }

        @discardableResult
        func markReading(_ id: Int, path: String) -> Bool {
            lock.withLock {
                guard withinDeadline, var job = pending[id] else { return false }
                job.path = path
                job.started = true
                pending[id] = job
                if !job.ordinary {
                    if lastPrivacyProgress == nil && ordinaryPending == 0 && privacyIdleTimeout != nil {
                        wake.signal()
                    }
                    lastPrivacyProgress = .now()
                }
                return true
            }
        }

        func record(_ issue: FileScanIssue) {
            lock.withLock {
                guard withinDeadline else { return }
                failures[issue.id] = issue
            }
        }

        func run(cancellation: Progress?) -> [FileScanIssue] {
            // Signal on cancellation, all work finishing, or ordinary work draining.
            // Even if the OS holds a worker, the caller can still leave immediately.
            cancellation?.cancellationHandler = { [wake] in wake.signal() }
            if cancellation?.isCancelled != true {
                generalQueue.isSuspended = false
                privacyQueue.isSuspended = false
            }

            lock.lock()
            while !pending.isEmpty && cancellation?.isCancelled != true {
                // Only interactive scans opt in. Do not cut off ordinary jobs or
                // a privacy worker that is still making progress through files.
                var limit = deadline
                if let privacyIdleTimeout, let lastPrivacyProgress, ordinaryPending == 0 {
                    limit = min(deadline, lastPrivacyProgress + privacyIdleTimeout)
                }
                if DispatchTime.now() >= limit { break }
                lock.unlock()
                _ = wake.wait(timeout: limit)
                lock.lock()
            }
            closed = true
            lock.unlock()
            // Wake waiters only after releasing the scheduler lock. They
            // check session.isActive while holding their own condition.
            FileScanSession.privacyReads.sessionEnded()
            cancellation?.cancellationHandler = nil
            let issues = lock.withLock { () -> [FileScanIssue] in
                if cancellation?.isCancelled == true { return [] }
                for job in pending.values {
                    let kind: FileScanIssue.Kind = job.started ? .timedOut : .notStarted
                    let reason = job.started
                        ? "The scan was still reading this location when the time limit was reached."
                        : "The time limit was reached before this location could be scanned."
                    let issue = FileScanIssue(path: job.path, kind: kind, reason: reason)
                    failures[issue.id] = issue
                }
                return failures.values.sorted { ($0.path, $0.kind.rawValue) < ($1.path, $1.kind.rawValue) }
            }
            generalQueue.cancelAllOperations()
            privacyQueue.cancelAllOperations()
            // A cancellation may have raced with the initial root setup.
            generalQueue.isSuspended = false
            privacyQueue.isSuspended = false
            return issues
        }
    }
}

/// Read-only GUI state. Only the request that owns this preview can advance it.
struct FileScanPreview {
    enum Stage: Int { case directories, spotlight, sizes }
    let request: Progress
    private(set) var stage: Stage = .directories
    private(set) var paths: [URL] = []

    mutating func update(for request: Progress, stage: Stage, paths: [URL]) {
        guard self.request === request, !request.isCancelled, stage.rawValue >= self.stage.rawValue else { return }
        self.stage = stage
        self.paths = paths
    }
}
