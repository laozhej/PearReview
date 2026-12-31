// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-30.

import XCTest

final class NavigationTests: XCTestCase {
    private let rows = (0..<12).map { URL(fileURLWithPath: "/example/\($0).app") }

    func testPartialRowsAndCrossingUserSystemBoundary() {
        let grid = AppGridNavigation(user: Array(rows.prefix(5)), system: Array(rows.dropFirst(5)), columns: 3)
        XCTAssertEqual(grid.destination(from: rows[2], direction: .down), rows[4])
        XCTAssertEqual(grid.destination(from: rows[4], direction: .down), rows[6])
        XCTAssertEqual(grid.destination(from: rows[7], direction: .up), rows[4])
        XCTAssertEqual(grid.destination(from: rows[11], direction: .down), rows[11])
        XCTAssertEqual(grid.destination(from: rows[5], direction: .left), rows[4])
        XCTAssertEqual(grid.destination(from: rows[4], direction: .left, rightToLeft: true), rows[5])
    }

    func testCollapsedOrFilteredSelectionNeverOpensInvisibleApp() {
        let grid = AppGridNavigation(user: [], system: Array(rows.suffix(2)), columns: 4)
        XCTAssertEqual(grid.destination(from: rows[1], direction: .right), rows[10])
        XCTAssertEqual(grid.destination(from: nil, direction: .up), rows[11])
        XCTAssertNil(AppGridNavigation(user: [], system: [], columns: 1).destination(from: nil, direction: .down))
        XCTAssertEqual(AppGridNavigation.columnCount(width: 293), 2)
        XCTAssertEqual(AppGridNavigation.columnCount(width: 294), 3)
        XCTAssertEqual(AppGridNavigation.columnCount(width: .nan), 1)
    }

    func testPruningRemovesHiddenPagesWithoutAddingHistory() {
        var history = NavigationHistory<Int>()
        [0, 1, 2, 3, 3].forEach { history.visit($0) }
        history.prune { $0 != 2 }
        XCTAssertEqual(history.goBack(), 1)
        XCTAssertEqual(history.goBack(), 0)
        XCTAssertFalse(history.canGoBack)
        XCTAssertEqual(history.goForward(), 1)
        history.visit(4)
        XCTAssertFalse(history.canGoForward)
    }

    func testSearchTemporaryDisclosures() throws {
        var filter = SidebarListFilter()
        let saved = try XCTUnwrap(filter.updateCollapsedIDs(["updates"]))
        filter.text = "app"
        XCTAssertTrue(filter.collapsedIDs(from: saved, defaults: []).isEmpty)
        XCTAssertNil(filter.updateCollapsedIDs(["brew"]))
        filter.text = ""
        XCTAssertEqual(filter.collapsedIDs(from: saved, defaults: []), ["updates"])
    }

    func testSettingsSearchWithPackagedTranslations() {
        let index = SettingsItem.SearchIndex(bundle: Bundle(for: Self.self))
        for (term, expected): (String, SettingsItem) in [
            ("访达", .finder), ("Ｆｉｎｄｅｒ　访达", .finder), ("界面 顏色", .theme),
            ("完全磁盘访问权限", .permissions), ("ＣＬＩ", .commandLine)
        ] {
            XCTAssertEqual(index.matches(term, deepSearch: false), [expected], term)
        }
    }

    func testSearchRespectsVisibilityAndWhitespace() {
        let index = SettingsItem.SearchIndex(bundle: Bundle(for: Self.self))
        XCTAssertTrue(index.matches("　 ", deepSearch: true).isEmpty)
        XCTAssertTrue(index.matches("診斷", deepSearch: false).isEmpty)
        XCTAssertTrue(index.matches("日志", deepSearch: false).isEmpty)
        XCTAssertEqual(index.matches("日志", deepSearch: true), [.logContent])
    }

    func testFuzzySearchKeepsChineseCharactersDistinct() {
        XCTAssertGreaterThan(FuzzyQuery("Ｃａｆｅ").score(in: "Café Notes"), 0)
        XCTAssertGreaterThan(FuzzyQuery("照工").score(in: "照片整理工具"), 0)
        XCTAssertEqual(FuzzyQuery("桌").score(in: "照片整理工具"), 0)
    }

    func testFullWidthAndPastedSpacesHaveTheSameScore() {
        let normal = "Cedar Fixture"
        let expected = FuzzyQuery(normal).score(in: normal)
        XCTAssertEqual(expected, 91)
        for name in [normal, "Ｃｅｄａｒ　Ｆｉｘｔｕｒｅ", "Cedar\u{00A0}Fixture", "Cedar  Fixture"] {
            for query in ["Cedar　Fixture", "ＣＥＤＡＲ　Ｆｉｘｔｕｒｅ", " Cedar  \tFixture ",
                          "Cedar\u{202F}Fixture", "Cedar\r\nFixture", normal] {
                XCTAssertEqual(FuzzyQuery(query).score(in: name), expected, "\(query) in \(name)")
            }
        }
        XCTAssertEqual(FuzzyQuery("　 \t ").score(in: normal), 0)
        XCTAssertEqual(FuzzyQuery("Cedar Fixture").score(in: "CedarFixture"), 0)
        XCTAssertEqual(FuzzyQuery("照片　整理").score(in: "照片 整理"), 15)
        XCTAssertEqual(FuzzyQuery("照片　整理").score(in: "照片 助手"), 0)
    }

    func testUpdateCategorySearchPreservesDisplayNamesAndOrder() throws {
        struct Entry: Identifiable, FuzzySearchable {
            let id: Int
            let searchableString: String
        }
        let items = [Entry(id: 1, searchableString: "Café Desktop Notes"),
                     Entry(id: 2, searchableString: "Café\u{00A0}Notes"),
                     Entry(id: 3, searchableString: "Café Notes"),
                     Entry(id: 4, searchableString: "Notebook")]
        let group = try XCTUnwrap(SidebarListCategory(id: "updates", items: items,
                                                       isScanning: false, matching: "Ｃａｆｅ　Notes"))
        XCTAssertEqual(group.items.map(\.id), [2, 3, 1])
        XCTAssertEqual(group.items[0].searchableString, "Café\u{00A0}Notes")
        XCTAssertNil(SidebarListCategory(id: "updates", items: items, isScanning: false, matching: "无　匹配"))
    }
}
