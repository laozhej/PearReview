// Personal Pear Review additions. Distributed under LICENSE.md.
import Combine
import Foundation

/// One ordering request owns a snapshot. A new search, another heading click
/// or leaving the page invalidates it before it can update the table.
@MainActor
final class FileSearchOrdering: ObservableObject {
    typealias Row = FileSearchResult
    @Published private(set) var pending = false
    private var task: Task<Void, Never>?

    deinit { task?.cancel() }

    func cancel() {
        task?.cancel()
        task = nil
        pending = false
    }

    func sort(_ rows: [Row], using order: [KeyPathComparator<Row>],
              publish: @escaping @MainActor ([Row]) -> Void) {
        task?.cancel()
        guard rows.count > 1, !order.isEmpty else {
            task = nil
            pending = false
            publish(rows)
            return
        }
        pending = true
        task = Task { [weak self] in
            guard let result = try? await Self.sorted(rows, using: order),
                  !Task.isCancelled, let self else { return }
            self.task = nil
            self.pending = false
            publish(result)
        }
    }

    func waitForResults() async { await task?.value }

    // Specialize exactly the comparators the table creates. A custom collation
    // on the same key path must still use its original comparison semantics.
    private typealias Compare = (Row, Row) -> ComparisonResult

    private nonisolated static func comparison(_ key: KeyPathComparator<Row>) -> Compare {
        let order = key.order
        let text = String.StandardComparator(.localizedStandard, order: order)
        if key == .init(\.name, order: order) {
            return { text.compare($0.name, $1.name) }
        }
        if key == .init(\.type, order: order) {
            // Most rows share the same few extensions. Avoid locale work on identical bytes.
            return { a, b in
                if a.type.utf8.elementsEqual(b.type.utf8) { return .orderedSame }
                return text.compare(a.type, b.type)
            }
        }
        if key == .init(\.size, order: order) {
            return { a, b in
                if a.size == b.size { return .orderedSame }
                return (a.size < b.size) == (order == .forward) ? .orderedAscending : .orderedDescending
            }
        }
        if key == .init(\.dateModified, order: order) {
            return { order == .forward ? $0.dateModified.compare($1.dateModified) : $1.dateModified.compare($0.dateModified) }
        }
        return { key.compare($0, $1) }
    }

    @concurrent
    static func sorted(_ rows: [Row], using order: [KeyPathComparator<Row>]) async throws -> [Row] {
        try Task.checkCancellation()
        let keys = order.map(comparison)
        var comparisons = 0
        // Swift's stable sort retains arrival order when every key ties.
        return try rows.sorted { a, b in
            comparisons &+= 1
            if comparisons.isMultiple(of: 256) { try Task.checkCancellation() }
            for compare in keys {
                let result = compare(a, b)
                if result != .orderedSame { return result == .orderedAscending }
            }
            return false
        }
    }
}
