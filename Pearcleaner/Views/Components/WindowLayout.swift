// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-30.

import Foundation

/// A window may temporarily have less room than the user's saved console size.
/// Only dragging, resetting or an accessibility adjustment changes that preference.
struct WindowLayout: Equatable {
    static let minimumWidth: CGFloat = 860
    static let minimumHeight: CGFloat = 540

    let contentHeight: CGFloat
    let noticeHeight: CGFloat

    init(contentHeight: CGFloat, noticeHeight: CGFloat) {
        self.contentHeight = contentHeight.isFinite && contentHeight > 0
            ? contentHeight.rounded(.down) : Self.minimumHeight
        self.noticeHeight = noticeHeight.isFinite && noticeHeight > 0 ? noticeHeight.rounded(.up) : 0
    }

    func consoleLimit(reserving height: CGFloat) -> CGFloat {
        let remaining = contentHeight - noticeHeight - height
        // At low heights the title bar and several log lines must remain reachable.
        return min(ConsoleState.adjustableHeights.upperBound, max(96, remaining))
    }

    static func visibleConsole(_ stored: Double, limit: Double) -> Double {
        min(ConsoleState.clampedHeight(stored), limit)
    }

    static func canResizeConsole(limit: Double) -> Bool {
        limit.isFinite && limit > ConsoleState.adjustableHeights.lowerBound
    }

    static func resizeConsole(_ stored: Double, to requested: Double, limit: Double) -> Double {
        guard requested.isFinite, canResizeConsole(limit: limit) else { return stored }
        let displayed = visibleConsole(stored, limit: limit)
        let next = min(ConsoleState.clampedHeight(requested), limit)
        return displayed == next ? stored : next
    }

    /// Keep room for the splitter to move even with the console and notice open.
    static func packagePaneMinima(height: CGFloat) -> (list: CGFloat, detail: CGFloat) {
        let budget = max(0, height.isFinite ? height - 1 : 0)
        let list = max(90, min(130, (budget * 0.34).rounded(.down)))
        let detail = max(108, min(218, budget - list - 30))
        return (list, detail)
    }
}
