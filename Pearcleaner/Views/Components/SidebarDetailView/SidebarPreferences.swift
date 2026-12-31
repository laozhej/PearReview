// Modified for the personal Pear Review build on 2026-12-29.

import Foundation

/// The previous app encoded list/grid choice in the divider position.
/// Keep that behavior until the user explicitly picks a layout.
enum AppListLayout: String, CaseIterable {
    case automatic, list, grid

    func usesGrid(width: CGFloat) -> Bool {
        switch self {
        case .automatic: return width > 316
        case .list: return false
        case .grid: return true
        }
    }
}

enum SidebarPreferences {
    static let defaultWidth: CGFloat = 265

    /// The outer inspector already reduces the proposed width of the split.
    /// Ignore the transient zero/small proposals during window attachment.
    static func limits(_ range: ClosedRange<CGFloat>, available: CGFloat?, minimumDetail: CGFloat) -> ClosedRange<CGFloat> {
        guard let available, available.isFinite, available >= range.lowerBound + minimumDetail else { return range }
        return range.lowerBound...min(range.upperBound, (available - minimumDetail).rounded(.down))
    }

    static func width(_ value: Double?, in range: ClosedRange<CGFloat>) -> CGFloat {
        guard let value, value.isFinite, value > 0 else {
            return min(max(defaultWidth, range.lowerBound), range.upperBound)
        }
        return min(max(value.rounded(), range.lowerBound), range.upperBound)
    }
}
