// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-30.

import XCTest

final class WindowLayoutTests: XCTestCase {
    func testConsoleConstrainedByNoticeWithoutShrinkingUserPreference() {
        let short = WindowLayout(contentHeight: 650, noticeHeight: 40)
        let tall = WindowLayout(contentHeight: 900, noticeHeight: 40)
        let limit = short.consoleLimit(reserving: 410)
        XCTAssertEqual(limit, 200)
        XCTAssertEqual(WindowLayout.visibleConsole(400, limit: limit), 200)
        XCTAssertEqual(WindowLayout.resizeConsole(400, to: 220, limit: limit), 400)
        XCTAssertEqual(WindowLayout.resizeConsole(400, to: 180, limit: limit), 180)
        XCTAssertEqual(WindowLayout.visibleConsole(400, limit: tall.consoleLimit(reserving: 410)), 400)
    }

    func testShortWindowLeavesRoomForPackageRowsAndDraggableDivider() {
        for height: CGFloat in [540, 565, 600, 650, 768, 950] {
            for notice: CGFloat in [0, 39, 62, 86] {
                let layout = WindowLayout(contentHeight: height, noticeHeight: notice)
                let console = WindowLayout.visibleConsole(400, limit: layout.consoleLimit(reserving: 410))
                let header: CGFloat = 28 + 2 * 12 // Native search field and vertical insets
                let available = height - notice - console - header
                let (list, details) = WindowLayout.packagePaneMinima(height: available)
                XCTAssertGreaterThanOrEqual(list, 90)
                XCTAssertGreaterThanOrEqual(details, 108)
                XCTAssertGreaterThanOrEqual(available - list - details, 30)
                XCTAssertGreaterThanOrEqual(console, 96)
            }
        }
    }

    func testTransientGeometryAndResetDoNotPersistInvalidValues() {
        let layout = WindowLayout(contentHeight: .nan, noticeHeight: -.infinity)
        XCTAssertEqual(layout.contentHeight, 540)
        XCTAssertEqual(layout.noticeHeight, 0)
        XCTAssertEqual(WindowLayout.resizeConsole(300, to: .nan, limit: 320), 300)
        XCTAssertEqual(WindowLayout.resizeConsole(300, to: 120, limit: 96), 300)
    }

    func testConsoleHandleOnlyAppearsForUsableResizeRange() {
        for limit: Double in [96, 130, 150, .nan, .infinity] {
            XCTAssertFalse(WindowLayout.canResizeConsole(limit: limit))
            XCTAssertEqual(WindowLayout.resizeConsole(270, to: 100, limit: limit), 270)
        }
        XCTAssertTrue(WindowLayout.canResizeConsole(limit: 151))
        XCTAssertEqual(WindowLayout.resizeConsole(270, to: 130, limit: 151), 150)
        XCTAssertEqual(WindowLayout.resizeConsole(270, to: 180, limit: 200), 180)
    }

    func testSidebarBoundsAndAutoLayout() {
        XCTAssertEqual(SidebarPreferences.limits(240...640, available: 572, minimumDetail: 320), 240...252)
        XCTAssertEqual(SidebarPreferences.width(.infinity, in: 240...640), 265)
        XCTAssertFalse(AppListLayout.automatic.usesGrid(width: 316))
        XCTAssertTrue(AppListLayout.automatic.usesGrid(width: 317))
        XCTAssertFalse(AppListLayout.list.usesGrid(width: 630))
    }
}
