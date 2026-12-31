// Personal Pear Review additions. Distributed under LICENSE.md.
import Darwin
import Foundation

/// Sum logical bytes, counting each name (including hard links) and the link
/// itself for symlinks. Never traverse a link or change the process directory.
enum FileTreeSize {
    enum Work { case normal, appList, largeAppList, review }
    private static let priority = ReadPriority()
    private static let visibleFolders: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()

    /// Quick scrolling should cancel work for offscreen rows without
    /// starting a separate directory walk for every item that flashed by.
    static func visibleSize(_ url: URL, identity: FileReviewIdentity?) async -> Int64? {
        guard let identity, !Task.isCancelled else { return nil }
        let stop = Progress(totalUnitCount: -1)
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                visibleFolders.addOperation {
                    guard !stop.isCancelled, FileReviewIdentity(url) == identity else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let size = measure(url, cancellation: stop)
                    continuation.resume(returning: !stop.isCancelled && FileReviewIdentity(url) == identity ? size : nil)
                }
            }
        }, onCancel: { stop.cancel() })
    }

    // A live list walk can use a newer interactive measurement of that same
    // bundle. No result survives its active readers, and a review never
    // takes a value from the list or from an earlier review.
    private final class ListRead {
        let path: String
        var result: Int64?   // Accessed under ReadPriority.condition.
        init(_ url: URL) { path = url.path }
    }

    private final class ReadPriority: @unchecked Sendable {
        private let condition = NSCondition()
        private var reviews = 0
        private var readers: [ListRead] = []

        func register(_ read: ListRead) {
            condition.withLock { readers.append(read) }
        }

        func finish(_ read: ListRead, measured: Int64?) -> Int64? {
            condition.withLock {
                readers.removeAll { $0 === read }
                // A review supplies a whole bundle, never a subtree subtotal.
                return read.result ?? measured
            }
        }

        func review(_ url: URL, measure: () -> Int64?) -> Int64? {
            condition.withLock { reviews += 1 }
            let bytes = measure()
            condition.withLock {
                reviews -= 1
                if let bytes {
                    for reader in readers where reader.path == url.path {
                        reader.result = bytes
                    }
                }
                condition.broadcast()
            }
            return bytes
        }

        func yieldToReview(_ reader: ListRead) -> Bool {
            condition.withLock {
                if reviews > 0 && reader.result == nil {
                    // Bound the delay even if an interactive read stalls.
                    _ = condition.wait(until: Date(timeIntervalSinceNow: 0.1))
                }
                return reader.result != nil
            }
        }
    }

    static func measure(_ url: URL, cancellation: Progress? = nil, work: Work = .normal) -> Int64? {
        switch work {
        case .appList, .largeAppList:
            let reader = ListRead(url)
            priority.register(reader)
            let bytes = work == .largeAppList
                ? measureBundle(url, cancellation: cancellation, reader: reader)
                : walk(url, cancellation: cancellation, reader: reader)
            let result = priority.finish(reader, measured: bytes)
            return cancellation?.isCancelled == true ? nil : result
        case .review:
            return priority.review(url) { measureBundle(url, cancellation: cancellation) }
        case .normal:
            return walk(url, cancellation: cancellation)
        }
    }

    // Count shallow entries once, pruning each delegated subtree from the
    // physical walk. All subtrees of a list measurement share one reader.
    // A bounded frontier keeps unusually wide bundles on the serial path.
    private static func measureBundle(_ url: URL, cancellation: Progress?, reader: ListRead? = nil) -> Int64? {
        var subtrees: [URL] = []
        let shallow = walk(url, cancellation: cancellation, reader: reader) { subtree in
            guard subtrees.count < 4096 else { return false }
            subtrees.append(subtree)
            return true
        }
        guard var total = shallow, cancellation?.isCancelled != true else { return nil }
        guard !subtrees.isEmpty else { return total }

        let lock = NSLock()
        var failed = false
        let workers = min(3, subtrees.count, ProcessInfo.processInfo.activeProcessorCount)
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            var subtotal: Int64 = 0
            while let subtree = lock.withLock({ failed ? nil : subtrees.popLast() }) {
                guard let bytes = walk(subtree, cancellation: cancellation, reader: reader) else {
                    lock.withLock { failed = true }
                    return
                }
                let (sum, overflow) = subtotal.addingReportingOverflow(bytes)
                if overflow {
                    lock.withLock { failed = true }
                    return
                }
                subtotal = sum
            }
            lock.withLock {
                let (sum, overflow) = total.addingReportingOverflow(subtotal)
                failed = failed || overflow
                total = sum
            }
        }
        return failed || cancellation?.isCancelled == true ? nil : total
    }

    private static func walk(_ url: URL, cancellation: Progress?, reader: ListRead? = nil,
                             delegate: ((URL) -> Bool)? = nil) -> Int64? {
        guard cancellation?.isCancelled != true, let path = strdup(url.path) else { return nil }
        defer { free(path) }
        var roots: [UnsafeMutablePointer<CChar>?] = [path, nil]
        guard let tree = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return nil }
        defer { fts_close(tree) }

        var bytes: Int64 = 0
        var steps = 0
        while true {
            if steps.isMultiple(of: 128), cancellation?.isCancelled == true { return nil }
            if let reader, steps.isMultiple(of: 512), priority.yieldToReview(reader) { return nil }
            errno = 0
            guard let entry = fts_read(tree) else {
                return errno == 0 && cancellation?.isCancelled != true ? bytes : nil
            }
            steps += 1
            switch Int32(entry.pointee.fts_info) {
            case FTS_D:
                if let delegate, entry.pointee.fts_level == 4 {
                    let path = FileManager.default.string(
                        withFileSystemRepresentation: entry.pointee.fts_path,
                        length: Int(entry.pointee.fts_pathlen))
                    if delegate(URL(fileURLWithPath: path, isDirectory: true)),
                       fts_set(tree, entry, FTS_SKIP) != 0 { return nil }
                }
                continue
            case FTS_DP:
                continue
            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                guard let info = entry.pointee.fts_statp else { return nil }
                let (sum, overflow) = bytes.addingReportingOverflow(info.pointee.st_size)
                guard !overflow else { return nil }
                bytes = sum
            default:
                // A partial walk must never be mistaken for a complete one.
                return nil
            }
        }
    }
}

/// Start a fresh bundle measurement while directory matching runs. The result
/// belongs only to this request. A top-level timestamp cannot validate a size.
final class BundleSizeRead: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.tools.PearReview.bundleSize", qos: .userInitiated)
    private var bytes: Int64?
    let identity: FileReviewIdentity?

    init(url: URL, cancellation: Progress) {
        identity = FileReviewIdentity(url)
        queue.async { self.bytes = FileTreeSize.measure(url, cancellation: cancellation, work: .review) }
    }

    func result() -> Int64? { queue.sync { bytes } }
}

/// Indexed sizes affect scheduling only. Workers share a cursor even without
/// Spotlight, so a slow bundle can't strand other work in the same batch.
final class AppListSizePlan: @unchecked Sendable {
    private let lock = NSLock()
    private let order: [Int]
    private let splitIndex: Int?
    private var nextIndex = 0
    let workers: Int

    init(hints: [Int64], processors: Int = ProcessInfo.processInfo.activeProcessorCount) {
        let cores = max(1, processors)
        workers = min(hints.count, cores, min(4, max(2, cores / 4)))
        if hints.contains(where: { $0 > 0 }) {
            order = hints.indices.sorted {
                hints[$0] == hints[$1] ? $0 < $1 : hints[$0] > hints[$1]
            }
        } else {
            order = Array(hints.indices)
        }
        // On larger Macs reserve at most two extra readers for one large
        // bundle. Nested parallelism for every app increases disk contention.
        if cores >= 12, let first = order.first, hints[first] >= 1_073_741_824 {
            splitIndex = first
        } else {
            splitIndex = nil
        }
    }

    func work(for index: Int) -> FileTreeSize.Work {
        index == splitIndex ? .largeAppList : .appList
    }

    func next() -> Int? {
        lock.withLock {
            guard nextIndex < order.count else { return nil }
            defer { nextIndex += 1 }
            return order[nextIndex]
        }
    }
}
