// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// Logical bytes are observations, never estimates of space that removal would free.
/// Window reports reuse their review. Only an explicit CLI flag starts a new walk.
struct ReportSizes {
    let values: [URL: Int64]
    let unknown: Set<URL>
    let issues: [FileScanIssue]

    init(_ values: [URL: Int64], unknown: Set<URL> = [], issues: [FileScanIssue] = []) {
        self.values = values
        self.unknown = unknown
        self.issues = issues
    }

    subscript(_ url: URL) -> Int64? {
        guard !unknown.contains(url), let value = values[url], value >= 0 else { return nil }
        return value
    }

    static func measure(_ paths: [URL], reviewed: [URL: FileReviewIdentity], timeout: TimeInterval = 15,
                        read: @escaping (URL, Progress) -> Int64? = { FileTreeSize.measure($0, cancellation: $1) }) -> Self {
        struct Observation { let bytes: Int64? }
        let scan = FileDetailScan.read(paths, cancellation: Progress(totalUnitCount: -1),
                                       timeout: timeout) { path, stop -> Observation? in
            guard !stop.isCancelled, let expected = reviewed[path], FileReviewIdentity(path) == expected else { return nil }
            let bytes = read(path, stop)
            guard !stop.isCancelled, FileReviewIdentity(path) == expected else { return nil }
            return Observation(bytes: bytes)
        }
        var issues = scan.issues
        let reported = Set(issues.map(\.path))
        for path in paths where scan.values[path] == nil && !reported.contains(path.path) {
            issues.append(.detail(path: path.path, changed: true))
        }
        return Self(scan.values.compactMapValues(\.bytes), issues: issues)
    }
}
