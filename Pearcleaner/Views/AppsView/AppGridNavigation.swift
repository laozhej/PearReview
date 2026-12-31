// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-30.

import SwiftUI

/// Supply the two expanded sections only. Each grid starts a fresh row,
/// including when the preceding section ends in a partial row.
struct AppGridNavigation {
    enum Direction { case left, right, up, down }

    let user: [URL]
    let system: [URL]
    let columns: Int

    static let spacing: CGFloat = 6
    static func columnCount(width: CGFloat, minimum: CGFloat = 94) -> Int {
        guard width.isFinite, minimum.isFinite, minimum > 0, width >= minimum else { return 1 }
        let count = (width + spacing) / (minimum + spacing)
        return count < CGFloat(Int.max) ? Int(count) : 1
    }

    func destination(from current: URL?, direction: Direction, rightToLeft: Bool = false) -> URL? {
        let forward = direction == .down || direction == (rightToLeft ? .left : .right)
        let userIndex = current.flatMap { user.firstIndex(of: $0) }
        guard let index = userIndex ?? current.flatMap({ system.firstIndex(of: $0) }) else {
            return forward ? user.first ?? system.first : system.last ?? user.last
        }

        let inUser = userIndex != nil
        let section = inUser ? user : system
        let adjacent = inUser ? system : user
        let canCross = !adjacent.isEmpty && inUser == forward
        let stride = max(1, min(columns, max(user.count, system.count)))
        let column = index % stride
        switch direction {
        case .left, .right:
            let next = index + (forward ? 1 : -1)
            if section.indices.contains(next) { return section[next] }
            guard canCross else { return current }
            return forward ? adjacent.first : adjacent.last
        case .up:
            if index >= stride { return section[index - stride] }
            guard canCross else { return current }
            let lastRow = (adjacent.count - 1) / stride * stride
            return adjacent[min(lastRow + column, adjacent.count - 1)]
        case .down:
            if index - column + stride < section.count {
                return section[min(index + stride, section.count - 1)]
            }
            guard canCross else { return current }
            return adjacent[min(column, adjacent.count - 1)]
        }
    }
}

/// After a sidebar switches from List to a focusable grid, AppKit can leave
/// the new scroll view out of the window's key loop until the first Tab.
/// Refresh only on attachment, after SwiftUI installs the replacement
/// layout. Do not override another control that took focus in the meantime.
struct AppSidebarKeyLoop: NSViewRepresentable {
    let ready: (Bool) -> Void

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.ready = ready }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.ready = nil }

    final class Anchor: NSView {
        var ready: ((Bool) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let window, self?.window === window else { return }
                window.recalculateKeyViewLoop()
                let unclaimed = window.firstResponder == nil || window.firstResponder === window
                self?.ready?(window.isKeyWindow && window.attachedSheet == nil && unclaimed)
            }
        }
    }
}
