// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-30.

import SwiftUI

extension Notification.Name {
    static let focusPackageFiles = Notification.Name("FocusPackageFiles")
    static let focusUtilitySearch = Notification.Name("FocusUtilitySearch")
}

extension NSUserInterfaceItemIdentifier {
    static let packageReview = NSUserInterfaceItemIdentifier("Pearcleaner.PackageReview")
}

/// Only the current window receives Find. Split views also reveal their
/// sidebar before focusing, independently of the file review's own filter.
struct UtilitySearchBar: View {
    @Binding var text: String
    var placeholder = String(localized: "Search")
    var submit: (() -> Void)? = nil
    @State private var request = 0
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        NativeSearchField(text: $text, placeholder: placeholder, request: request, submit: submit)
            .frame(maxWidth: .infinity)
            .onReceive(NotificationCenter.default.publisher(for: .focusUtilitySearch)) { _ in
                if activeState == .key { request &+= 1 }
            }
    }
}

// AppKit can reapply its intrinsic height during an appearance or focus
// change, between SwiftUI measurements. Keep both layout passes in sync.
private final class UtilitySearchField: NSSearchField {
    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        if #available(macOS 27, *) { size.height = max(28, size.height) }
        return size
    }
}

/// Keep the native focus ring, Escape and clear button, and leave marked text
/// to the input method. Pressing Return to confirm Chinese text isn't a submit.
struct NativeSearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder = String(localized: "Search")
    var identifier = "utility-search"
    var request = 0
    var submit: (() -> Void)?
    @Environment(\.isEnabled) private var enabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = UtilitySearchField()
        if #available(macOS 27, *) { field.controlSize = .large }
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        field.setAccessibilityIdentifier(identifier)
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: NSSearchField, context: Context) -> CGSize? {
        guard #available(macOS 27, *), let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: field.intrinsicContentSize.height)
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        let coordinator = context.coordinator
        coordinator.owner = self
        // SwiftUI can restore the enclosing form's regular size after makeNSView.
        if #available(macOS 27, *), field.controlSize != .large { field.controlSize = .large }
        if field.placeholderString != placeholder {
            field.placeholderString = placeholder
            field.setAccessibilityLabel(placeholder)
        }
        if field.isEnabled != enabled { field.isEnabled = enabled }
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
        if request != coordinator.lastRequest {
            coordinator.lastRequest = request
            DispatchQueue.main.async { [weak field] in
                guard let field, field.isEnabled, field.window?.isKeyWindow == true else { return }
                field.selectText(nil)
            }
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var owner: NativeSearchField
        var lastRequest = 0
        init(_ owner: NativeSearchField) { self.owner = owner }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            if owner.text != field.stringValue { owner.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText(),
                  !owner.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let submit = owner.submit else { return false }
            submit()
            return true
        }
    }
}
