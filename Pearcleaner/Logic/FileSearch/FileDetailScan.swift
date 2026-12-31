// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// A size walk, icon lookup or mount may stall after the directory listing
/// finished. Return only work delivered during this request's time budget.
enum FileDetailScan {
    static func read<Value>(
        _ paths: [URL], cancellation: Progress, timeout: TimeInterval = 15,
        privacyIdleTimeout: TimeInterval? = nil,
        measure: @escaping (URL, Progress) -> Value?
    ) -> (values: [URL: Value], issues: [FileScanIssue]) {
        guard !paths.isEmpty, !cancellation.isCancelled else { return ([:], []) }
        let stop = Progress(totalUnitCount: -1)
        let lock = NSLock()
        var values: [URL: Value] = [:]
        let files = Dictionary(paths.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let issues = FileScanSession.collect(paths: paths.map(\.path), timeout: timeout, cancellation: cancellation,
                                             privacyIdleTimeout: privacyIdleTimeout) { path, session in
            guard session.isActive, let url = files[path],
                  let value = autoreleasepool(invoking: { measure(url, stop) }) else { return }
            lock.withLock { if session.isActive { values[url] = value } }
        }
        stop.cancel()
        guard !cancellation.isCancelled else { return ([:], []) }
        return lock.withLock { (values, issues) }
    }
}
