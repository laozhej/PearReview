// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2027-01-01.

import AppKit
import SwiftUI
import XCTest

/// Exercise the actual controls without starting the app or making a window key.
@MainActor
private final class TestWindow: NSWindow {
    var settings = false
    var simulatedKey: Bool?
    override var isKeyWindow: Bool { simulatedKey ?? super.isKeyWindow }
    private(set) var keyLoopUpdates = 0
    override func recalculateKeyViewLoop() {
        keyLoopUpdates += 1
        super.recalculateKeyViewLoop()
    }

    weak var sampleParent: NSWindow?
    weak var sampleChild: NSWindow?
    override var frameAutosaveName: NSWindow.FrameAutosaveName { settings ? "settings" : "" }
    override var sheetParent: NSWindow? { sampleParent }
    override var attachedSheet: NSWindow? { sampleChild }
}

final class NativeControlTests: XCTestCase {
    @MainActor private func window() -> TestWindow {
        _ = NSApplication.shared
        let window = TestWindow(contentRect: NSRect(x: 0, y: 0, width: 245, height: 70),
                                styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    @MainActor private func search(in view: NSView) -> NSSearchField? {
        if let field = view as? NSSearchField { return field }
        for child in view.subviews {
            if let field = search(in: child) { return field }
        }
        return nil
    }

    @MainActor private func split(width: CGFloat, sidebarWidth: CGFloat,
                                  attach: (NSSplitView) -> Void) -> NSSplitView {
        let split = NSSplitView(frame: NSRect(x: 0, y: 0, width: width, height: 300))
        split.isVertical = true
        split.dividerStyle = .thin
        let sidebar = NSView(frame: NSRect(x: 0, y: 0, width: sidebarWidth, height: 300))
        // Start with non-overlapping panes. AppKit can reorder overlapping
        // views on first layout, especially when the inspector is narrower.
        let contentX = sidebarWidth + split.dividerThickness
        let content = NSView(frame: NSRect(x: contentX, y: 0, width: width - contentX, height: 300))
        split.addArrangedSubview(sidebar)
        split.addArrangedSubview(content)
        attach(split)
        split.layoutSubtreeIfNeeded()
        split.adjustSubviews()
        split.setPosition(sidebarWidth, ofDividerAt: 0)
        XCTAssertTrue(split.arrangedSubviews.first === sidebar)
        XCTAssertEqual(sidebar.frame.width, sidebarWidth, accuracy: 1)
        return split
    }

    @MainActor private func afterAttachment() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @MainActor
    func testGridRefreshesOnlyItsOwnKeyLoopWithoutStealingFocus() async throws {
        let host = window()
        let other = window()
        defer { host.close(); other.close() }
        host.autorecalculatesKeyViewLoop = false
        other.autorecalculatesKeyViewLoop = false
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 160, height: 30))
        let pane = try XCTUnwrap(host.contentView)
        pane.addSubview(editor)
        XCTAssertTrue(host.makeFirstResponder(editor))
        let hostCount = host.keyLoopUpdates
        let otherCount = other.keyLoopUpdates
        let anchor = AppSidebarKeyLoop.Anchor(frame: pane.bounds)
        pane.addSubview(anchor)
        await afterAttachment()
        XCTAssertEqual(host.keyLoopUpdates, hostCount + 1)
        XCTAssertEqual(other.keyLoopUpdates, otherCount)
        XCTAssertTrue(host.firstResponder === editor)
        XCTAssertNil(anchor.hitTest(NSPoint(x: 10, y: 10)))
        anchor.frame.size.width -= 12
        await afterAttachment()
        XCTAssertEqual(host.keyLoopUpdates, hostCount + 1)
    }

    @MainActor
    func testLayoutFocusIsOfferedOnlyToAnUnclaimedKeyWindow() async throws {
        let host = window()
        let sheet = window()
        defer { host.sampleChild = nil; host.simulatedKey = nil; host.close(); sheet.close() }
        let pane = try XCTUnwrap(host.contentView)
        let anchor = AppSidebarKeyLoop.Anchor(frame: pane.bounds)
        var offers = [Bool]()
        anchor.ready = { offers.append($0) }
        func attach() async {
            anchor.removeFromSuperview()
            pane.addSubview(anchor)
            await afterAttachment()
        }

        host.simulatedKey = false
        await attach()
        host.simulatedKey = true
        await attach()
        host.sampleChild = sheet
        await attach()
        host.sampleChild = nil
        let editor = NSTextView(frame: pane.bounds)
        pane.addSubview(editor)
        XCTAssertTrue(host.makeFirstResponder(editor))
        await attach()
        XCTAssertEqual(offers, [false, true, false, false])
        XCTAssertTrue(host.firstResponder === editor)
    }

    @MainActor
    func testDetachedGridDoesNotRebuildThePreviousWindowKeyLoop() async throws {
        let old = window()
        let current = window()
        defer { old.close(); current.close() }
        old.autorecalculatesKeyViewLoop = false
        current.autorecalculatesKeyViewLoop = false
        let oldCount = old.keyLoopUpdates
        let currentCount = current.keyLoopUpdates
        let anchor = AppSidebarKeyLoop.Anchor(frame: .zero)
        try XCTUnwrap(old.contentView).addSubview(anchor)
        anchor.removeFromSuperview()
        try XCTUnwrap(current.contentView).addSubview(anchor)
        await afterAttachment()
        XCTAssertEqual(old.keyLoopUpdates, oldCount)
        XCTAssertEqual(current.keyLoopUpdates, currentCount + 1)
    }

    @MainActor
    func testSidebarRestoresOnAttachmentAndLeavesSubsequentDragsAlone() async throws {
        let host = window()
        defer { host.close() }
        host.setContentSize(NSSize(width: 1040, height: 300))
        let columns = split(width: 1040, sidebarWidth: 252) { host.contentView = $0 }
        let sidebar = try XCTUnwrap(columns.arrangedSubviews.first)
        XCTAssertEqual(sidebar.frame.width, 252, accuracy: 1)
        let marker = SidebarWidthRestorer.Anchor(frame: sidebar.bounds)
        marker.preferred = 374
        sidebar.addSubview(marker)
        await afterAttachment()
        XCTAssertEqual(sidebar.frame.width, 374, accuracy: 1)
        XCTAssertNil(marker.hitTest(NSPoint(x: 4, y: 4)))
        columns.setPosition(269, ofDividerAt: 0)
        marker.preferred = 300
        await afterAttachment()
        XCTAssertEqual(sidebar.frame.width, 269, accuracy: 1)
        marker.removeFromSuperview()
        sidebar.addSubview(marker)
        await afterAttachment()
        XCTAssertEqual(sidebar.frame.width, 300, accuracy: 1)
    }

    @MainActor
    func testSidebarDoesNotResizeInspectorOrHiddenColumns() async throws {
        let host = window()
        defer { host.close() }
        host.setContentSize(NSSize(width: 1040, height: 300))
        let outer = split(width: 1040, sidebarWidth: 750) { host.contentView = $0 }
        let pane = try XCTUnwrap(outer.arrangedSubviews.first)
        let inner = split(width: pane.bounds.width, sidebarWidth: 245) { pane.addSubview($0) }
        let sidebar = try XCTUnwrap(inner.arrangedSubviews.first)
        await afterAttachment()
        XCTAssertEqual(pane.frame.width, 750, accuracy: 1)
        XCTAssertEqual(sidebar.frame.width, 245, accuracy: 1)
        let marker = SidebarWidthRestorer.Anchor(frame: sidebar.bounds)
        marker.preferred = 355
        // An anchor in the detail pane must not walk on to the outer split.
        try XCTUnwrap(inner.arrangedSubviews.last).addSubview(marker)
        await afterAttachment()
        XCTAssertEqual(sidebar.frame.width, 245, accuracy: 1)
        XCTAssertEqual(pane.frame.width, 750, accuracy: 1)
        marker.removeFromSuperview()
        sidebar.isHidden = true
        sidebar.addSubview(marker)
        await afterAttachment()
        XCTAssertTrue(sidebar.isHidden)
        XCTAssertEqual(pane.frame.width, 750, accuracy: 1)
    }

    @MainActor
    func testNativeSearchSurvivesAppearanceAndWidthChanges() async throws {
        let host = window()
        defer { host.close() }
        let content = NSHostingView(rootView:
            NativeSearchField(text: .constant("程序"), placeholder: "查找", identifier: "sidebar-search")
                .padding(.horizontal, 10)
        )
        host.contentView = content
        for (width, appearance) in [(245, NSAppearance.Name.aqua), (231, .darkAqua), (360, .aqua)] {
            host.setContentSize(NSSize(width: width, height: 70))
            content.layoutSubtreeIfNeeded()
            let field = try XCTUnwrap(search(in: content))
            field.appearance = NSAppearance(named: appearance)
            field.layoutSubtreeIfNeeded()
            if #available(macOS 27, *) {
                XCTAssertEqual(field.frame.height, 28, accuracy: 0.5)
                XCTAssertEqual(field.controlSize, .large)
            } else {
                let native = NSSearchField()
                native.appearance = field.appearance
                XCTAssertEqual(field.controlSize, native.controlSize)
                XCTAssertEqual(field.frame.height, native.intrinsicContentSize.height, accuracy: 0.5)
            }
            XCTAssertEqual(field.frame.width, CGFloat(width - 20), accuracy: 1)
            XCTAssertEqual(field.stringValue, "程序")
            XCTAssertEqual(field.placeholderString, "查找")
            XCTAssertEqual(field.accessibilityIdentifier(), "sidebar-search")
        }
    }

    @MainActor
    func testCompositionAndBlankTextDoNotSubmit() async throws {
        _ = NSApplication.shared
        var value = "资料"
        var received = [String]()
        let bridge = NativeSearchField(text: Binding(get: { value }, set: { value = $0 }), submit: { received.append(value) })
        let delegate = bridge.makeCoordinator()
        let field = NSSearchField()
        let editor = NSTextView()
        let newline = #selector(NSResponder.insertNewline(_:))
        editor.setMarkedText("zi", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertFalse(delegate.control(field, textView: editor, doCommandBy: newline))
        XCTAssertTrue(received.isEmpty)
        editor.unmarkText()
        value = "　 "
        XCTAssertFalse(delegate.control(field, textView: editor, doCommandBy: newline))
        field.stringValue = "资料"
        delegate.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(value, "资料")
        XCTAssertFalse(delegate.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(delegate.control(field, textView: editor, doCommandBy: newline))
        XCTAssertEqual(received, ["资料"])
    }

    @MainActor
    func testFindAndFileCommandsStayInTheKeyWindow() async {
        let main = window()
        let sheet = window()
        defer { main.sampleChild = nil; sheet.sampleParent = nil; sheet.close(); main.close() }
        func scope(_ window: NSWindow?, busy: Bool = false, modal: Bool = false, active: Bool = true) -> WindowCommandScope {
            WindowCommandScope.resolve(in: window, mainActive: active, modal: modal, busy: busy)
        }
        XCTAssertEqual(scope(main), .main)
        XCTAssertEqual(scope(nil), .unavailable)
        XCTAssertEqual(scope(main, active: false), .unavailable)
        XCTAssertEqual(scope(main, busy: true), .unavailable)
        XCTAssertEqual(scope(main, modal: true), .unavailable)
        main.settings = true
        if #available(macOS 27, *) { XCTAssertEqual(scope(main), .settings) }
        main.settings = false
        main.sampleChild = sheet
        sheet.sampleParent = main
        XCTAssertEqual(scope(main), .unavailable)
        XCTAssertEqual(scope(sheet), .unavailable)
        sheet.identifier = .packageReview
        XCTAssertEqual(scope(sheet), .packageReview)
        XCTAssertEqual(scope(sheet, busy: true), .unavailable)
    }
}
