// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-30.

import SwiftUI

/// A macOS 27 split can restore the previous page's divider over the
/// current page's ideal width. Apply its own initial width on attachment.
struct SidebarWidthRestorer: NSViewRepresentable {
    let preferred: CGFloat

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.preferred = preferred }

    final class Anchor: NSView {
        var preferred: CGFloat = 0
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.restore() }
        }

        private func restore() {
            guard window != nil, preferred.isFinite, preferred > 0, !isHiddenOrHasHiddenAncestor else { return }
            var parent = superview
            while let view = parent {
                if let split = view as? NSSplitView {
                    // Only the nearest split can own this sidebar. Never change
                    // the surrounding inspector or reopen a collapsed column.
                    guard split.isVertical, split.arrangedSubviews.count == 2,
                          let sidebar = split.arrangedSubviews.first, isDescendant(of: sidebar),
                          !split.isSubviewCollapsed(sidebar), preferred < split.bounds.width else { return }
                    if abs(sidebar.frame.width - preferred) > 0.5 {
                        split.setPosition(preferred, ofDividerAt: 0)
                    }
                    return
                }
                parent = view.superview
            }
        }
    }
}
