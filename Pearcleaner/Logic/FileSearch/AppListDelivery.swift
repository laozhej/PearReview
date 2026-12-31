// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-29.

import Foundation

/// Compare precomputed keys in Finder-style numeric order (Tool 2, Tool 10).
/// A literal tie-break keeps zero-padded names in a stable order.
enum AppNameOrder {
    static func ascending(_ lhs: String, _ rhs: String) -> Bool {
        switch lhs.compare(rhs, options: .numeric) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return lhs < rhs
        }
    }
}

/// Show the first rows immediately. Combine subsequent worker completions into
/// a single UI update per interval, including a final flush before reporting ready.
@MainActor
final class AppListDelivery<Row> {
    private let progress: Progress
    private let apply: ([Row]) -> Void
    private var pending: [Row] = []
    private var scheduled: Task<Void, Never>?
    private var started = false
    private var finished = false

    init(progress: Progress, apply: @escaping ([Row]) -> Void) {
        self.progress = progress
        self.apply = apply
    }

    func append(_ rows: [Row]) {
        guard !finished, !progress.isCancelled, !rows.isEmpty else { return }
        if !started {
            started = true
            apply(rows)
            return
        }
        pending.append(contentsOf: rows)
        guard scheduled == nil else { return }
        scheduled = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
            self?.flush()
        }
    }

    func finish() {
        finished = true
        scheduled?.cancel()
        flush()
    }

    private func flush() {
        scheduled = nil
        let rows = pending
        pending = []
        if !progress.isCancelled, !rows.isEmpty { apply(rows) }
    }
}
