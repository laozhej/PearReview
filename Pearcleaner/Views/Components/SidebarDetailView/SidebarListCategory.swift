// Modified for the personal Pear Review build on 2026-12-29.

import Foundation

struct SidebarListCategory<Item: Identifiable>: Identifiable {
    // Use the stable source key, independent of its localized label and position.
    let id: String
    let items: [Item]
    let isScanning: Bool

    init?(id: String, items: [Item], isScanning: Bool, matching query: String) where Item: FuzzySearchable {
        let matches = query.isEmpty ? items : items.fuzzySearch(query: query)
        guard !matches.isEmpty || isScanning else { return nil }
        self.id = id
        self.items = matches
        self.isScanning = isScanning
    }

    func shows(_ selection: Item.ID, collapsed: Set<String>) -> Bool {
        !collapsed.contains(id) && items.contains { $0.id == selection }
    }
}

/// A search gets its own temporary disclosures. Clearing it restores every saved
/// preference, including an explicitly saved empty set meaning "expand all".
struct SidebarListFilter {
    var text = "" {
        didSet {
            if oldValue != text { collapsedMatches.removeAll() }
        }
    }
    private var collapsedMatches: Set<String> = []

    var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func collapsedIDs(from data: Data, defaults: Set<String>) -> Set<String> {
        guard query.isEmpty else { return collapsedMatches }
        return (try? JSONDecoder().decode(Set<String>.self, from: data)) ?? defaults
    }

    mutating func updateCollapsedIDs(_ ids: Set<String>) -> Data? {
        guard query.isEmpty else {
            collapsedMatches = ids
            return nil
        }
        return try? JSONEncoder().encode(ids)
    }
}
