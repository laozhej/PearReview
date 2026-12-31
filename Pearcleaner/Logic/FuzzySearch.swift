// Modified for the personal Pear Review build on 2026-12-30.

import Foundation

protocol FuzzySearchable {
    var searchableString: String { get }
}

/// Fold the entire string once. Lossy per-character ASCII conversion could
/// turn unrelated non-Latin characters into the same placeholder.
struct FuzzyQuery {
    private let pattern: [Character]
    private let hasSeparators: Bool

    init(_ query: String) {
        // Width folding leaves an ideographic space intact. Treat pasted
        // whitespace as one word separator without joining distinct words.
        let words = Self.fold(query).split(whereSeparator: \.isWhitespace)
        hasSeparators = words.count > 1
        pattern = Array(words.joined(separator: " "))
    }

    private static func fold(_ string: String) -> String {
        if string.utf8.allSatisfy({ $0 < 0x80 }) { return string.lowercased() }
        return string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                              locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Preserve the original subsequence scoring: consecutive letters earn
    /// 1, 2, 3... points. A partially matched query never counts as a hit.
    func score(in name: String) -> Int {
        guard !pattern.isEmpty else { return 0 }
        var next = 0
        var run = 0
        var total = 0
        var previousWasSpace = false
        for raw in Self.fold(name) {
            // Normalize the name while scoring it. Keep the original spelling
            // for display, including nonbreaking spaces in localized names.
            let space = hasSeparators && (previousWasSpace || pattern[next] == " ") && raw.isWhitespace
            if space && previousWasSpace { continue }
            previousWasSpace = space
            let character: Character = space ? " " : raw
            if character == pattern[next] {
                run += 1
                total += run
                next += 1
                if next == pattern.count { return total }
            } else {
                run = 0
            }
        }
        return 0
    }
}

extension Collection where Element: FuzzySearchable {
    func fuzzySearch(query: String) -> [Element] {
        let pattern = FuzzyQuery(query)
        return compactMap { item -> (item: Element, weight: Int)? in
            let weight = pattern.score(in: item.searchableString)
            return weight > 0 ? (item, weight) : nil
        }
        .sorted { $0.weight > $1.weight }
        .map(\.item)
    }
}
