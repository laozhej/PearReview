// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-29.

/// Window-local page history. Search text, sheets and controls aren't pages.
struct NavigationHistory<Page: Equatable> {
    private(set) var current: Page?
    private var previous: [Page] = []
    private var next: [Page] = []

    var canGoBack: Bool { !previous.isEmpty }
    var canGoForward: Bool { !next.isEmpty }

    mutating func visit(_ page: Page) {
        // A history traversal is also reflected by the selection binding.
        guard current != page else { return }
        if let current {
            previous.append(current)
            if previous.count > 60 { previous.removeFirst() }
        }
        current = page
        while previous.last == page { previous.removeLast() }
        next.removeAll(keepingCapacity: true)
    }

    /// Drop inaccessible pages without creating history entries for automatic redirects.
    mutating func prune(keeping include: (Page) -> Bool) {
        func cleaned(_ stack: [Page]) -> [Page] {
            var result = [Page]()
            for page in stack where include(page) && result.last != page {
                result.append(page)
            }
            return result
        }
        previous = cleaned(previous)
        next = cleaned(next)
        while let page = previous.last, page == current { previous.removeLast() }
        while let page = next.last, page == current { next.removeLast() }
        if let current, !include(current) { self.current = nil }
    }

    mutating func goBack() -> Page? {
        guard let current, let page = previous.popLast() else { return nil }
        next.append(current)
        self.current = page
        return page
    }

    mutating func goForward() -> Page? {
        guard let current, let page = next.popLast() else { return nil }
        previous.append(current)
        self.current = page
        return page
    }
}
