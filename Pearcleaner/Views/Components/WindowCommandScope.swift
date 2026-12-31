// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-30.

import AppKit
import SwiftUI

/// Resolve the key window at invocation time. A main window can still carry
/// SwiftUI's active state while a sheet or Settings is becoming key.
enum WindowCommandScope: Equatable {
    case main, settings, packageReview, unavailable

    @MainActor
    static func resolve(in window: NSWindow?, mainActive: Bool, modal: Bool, busy: Bool) -> Self {
        guard let window, !modal, window.attachedSheet == nil,
              (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .unavailable }
        if window.sheetParent != nil {
            return window.identifier == .packageReview && !busy ? .packageReview : .unavailable
        }
        if window.frameAutosaveName == "settings" {
            if #available(macOS 27, *) { return .settings }
            return .unavailable
        }
        guard mainActive, !busy, !(window is NSPanel) else { return .unavailable }
        return .main
    }
}

/// A read-only popover may leave the application list as first responder.
/// Keep Escape inside the presented content while the user inspects it.
struct PopoverKeyboardFocus: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        let popover = content
            .focusable()
            .focused($focused)
            .onAppear { focused = true }
            .onExitCommand { dismiss() }
        if #available(macOS 14, *) {
            // Keep rings on interactive children, not on the entire popover.
            popover.focusEffectDisabled(focused)
        } else {
            popover
        }
    }
}
