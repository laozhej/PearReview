// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation
import Combine

struct FileSearchSelection {
    let rows: [FileSearchResult]
    let hiddenCount: Int
    let mayEdit: Bool
    private let selected: Set<UUID>

    init(results: [FileSearchResult], selected: Set<UUID>) {
        self.selected = selected
        rows = results
        if selected.isEmpty {
            hiddenCount = 0
            mayEdit = false
        } else {
            var visible = 0
            var valid = true
            for row in rows where selected.contains(row.id) {
                visible += 1
                if !row.isEditable { valid = false }
                if visible == selected.count { break }
            }
            hiddenCount = selected.count - visible
            mayEdit = valid && hiddenCount == 0
        }
    }

    var hasEditable: Bool { rows.contains(where: \.isEditable) }
    var all: Bool {
        !selected.isEmpty && hasEditable && rows.allSatisfy { !$0.isEditable || selected.contains($0.id) }
    }

    /// Only construct an ID set for an explicit bulk action.
    var editable: Set<UUID> { Set(rows.lazy.filter(\.isEditable).map(\.id)) }
    var toggled: Set<UUID> { all ? selected.subtracting(editable) : selected.union(editable) }
    func permits(_ id: UUID) -> Bool { rows.contains { $0.id == id && $0.isEditable } }
}

/// Keep the quick filter off the main actor. Only the current filter can
/// publish, and batches arriving during a filter are included exactly once.
@MainActor
final class FileSearchFilter: ObservableObject {
    @Published private(set) var rows: [FileSearchResult] = []
    @Published private(set) var pending = false
    private var term = ""
    private var task: Task<Void, Never>?
    private var incoming: [FileSearchResult] = []

    func update(_ text: String, in results: [FileSearchResult]) {
        task?.cancel()
        task = nil
        incoming.removeAll()
        term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            rows = []
            pending = false
            return
        }
        pending = true
        task = Task { [weak self, term] in
            var matches = await Self.find(term, in: results)
            guard let self, !Task.isCancelled else { return }
            while !self.incoming.isEmpty {
                let next = self.incoming
                self.incoming = []
                let more = await Self.find(term, in: next)
                guard !Task.isCancelled else { return }
                matches += more
            }
            self.rows = matches
            self.pending = false
            self.task = nil
        }
    }

    func append(_ batch: [FileSearchResult]) {
        guard !term.isEmpty else { return }
        if pending { incoming += batch }
        else { rows += batch.filter { Self.matches($0, term: term) } }
    }

    func visible(in results: [FileSearchResult]) -> [FileSearchResult] {
        term.isEmpty ? results : rows
    }

    private nonisolated static func matches(_ row: FileSearchResult, term: String) -> Bool {
        row.name.localizedCaseInsensitiveContains(term) || row.url.path.localizedCaseInsensitiveContains(term)
    }

    private nonisolated static func find(_ term: String, in results: [FileSearchResult]) async -> [FileSearchResult] {
        var rows = [FileSearchResult]()
        for (index, row) in results.enumerated() {
            if index.isMultiple(of: 128) && Task.isCancelled { return [] }
            if matches(row, term: term) { rows.append(row) }
        }
        return rows
    }

    func waitForResults() async { await task?.value }
}

extension FileSearchResult {
    /// A row may no longer refer to the file that was searched. Rename only
    /// within its original directory and never overwrite a sibling.
    func renamed(to name: String) throws -> Self {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != ".", name != "..", !name.contains("/"), !name.contains("\0"),
              isEditable else { throw CocoaError(.fileWriteInvalidFileName) }
        let destination = url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: isDirectory)
        guard let identity, FileReviewIdentity(url) == identity, FileReviewSelection.canSelect(destination)
        else { throw CocoaError(.fileReadUnknown) }
        try FileManager.default.moveItem(at: url, to: destination)
        let ext = destination.pathExtension
        return Self(id: id, url: destination, name: name,
                    type: isDirectory ? "Folder" : (ext.isEmpty ? "File" : ext.uppercased()),
                    size: size, dateModified: dateModified, isDirectory: isDirectory, identity: identity)
    }
}
