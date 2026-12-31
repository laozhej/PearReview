// Personal Pear Review additions. Distributed under LICENSE.md.
import XCTest

final class FileSearchOrderingTests: XCTestCase {
    typealias Row = FileSearchResult
    typealias Key = KeyPathComparator<Row>

    private func makeRows(_ count: Int = 264) -> [Row] {
        let names = ["a1", "a10", "a2", "A2", "Résumé", "Re\u{301}sume\u{301}", "报告 2", "報告 1",
                     "Ｆｉｌｅ", "📁", "a1", "1 000", "file", ".hidden", "x\ny"]
        let types = ["TXT", "MD", "文件", "TXT", "Folder", "ZIP"]
        return (0..<count).map { i in
            let name = names[(i * 101) % names.count]
            return Row(url: URL(fileURLWithPath: "/example/\(i)/\(name)", isDirectory: false), name: name,
                       type: types[(i * 7) % types.count], size: Int64(i % 13),
                       dateModified: Date(timeIntervalSince1970: Double(i % 7)),
                       isDirectory: false, identity: nil)
        }
    }

    func testNativeOrderingAndStableTies() async throws {
        let rows = makeRows()
        let orders: [[Key]] = [
            [.init(\.name)], [.init(\.name, order: .reverse)], [.init(\.size)], [.init(\.size, order: .reverse)],
            [.init(\.type)], [.init(\.type, order: .reverse)], [.init(\.dateModified)],
            [.init(\.dateModified, order: .reverse)],
            [.init(\.type), .init(\.size, order: .reverse), .init(\.name)],
            [.init(\.name, comparator: String.StandardComparator.lexical, order: .reverse), .init(\.type)],
            [.init(\.name, comparator: String.StandardComparator.localized), .init(\.dateModified, order: .reverse)]
        ]
        for keys in orders {
            let result = try await FileSearchOrdering.sorted(rows, using: keys)
            XCTAssertEqual(result.map(\.id), rows.sorted(using: keys).map(\.id))
        }
    }

    @MainActor
    func testOnlyLastRequestCanPublish() async {
        let rows = makeRows(4_096)
        let ordering = FileSearchOrdering()
        let latest = Array(rows.suffix(30))
        var received: [[UUID]] = []
        for _ in 0..<25 {
            ordering.sort(rows, using: [.init(\.name)]) { received.append($0.map(\.id)) }
            XCTAssertTrue(ordering.pending)
        }
        let order: [Key] = [.init(\.size, order: .reverse)]
        ordering.sort(latest, using: order) { received.append($0.map(\.id)) }
        await ordering.waitForResults()
        XCTAssertFalse(ordering.pending)
        XCTAssertEqual(received, [latest.sorted(using: order).map(\.id)])
    }

    @MainActor
    func testClearingAndReplacingByEmptySnapshot() async {
        let rows = makeRows(1_000)
        let ordering = FileSearchOrdering()
        var calls = 0
        ordering.sort(rows, using: [.init(\.name)]) { _ in XCTFail("Cancelled result published") }
        ordering.cancel()
        XCTAssertFalse(ordering.pending)
        ordering.sort(rows, using: [.init(\.type)]) { _ in XCTFail("Outdated result published") }
        ordering.sort([], using: [.init(\.type)]) { XCTAssertTrue($0.isEmpty); calls += 1 }
        ordering.sort([rows[0]], using: [.init(\.size)]) { XCTAssertEqual($0, [rows[0]]); calls += 1 }
        ordering.sort(rows, using: []) { XCTAssertEqual($0, rows); calls += 1 }
        await Task.yield()
        XCTAssertFalse(ordering.pending)
        XCTAssertEqual(calls, 3)
    }

    @MainActor
    func testFilterEditedDuringSortUsesLatestTextAndIdentities() async {
        let rows = makeRows()
        let order: [Key] = [.init(\.size)]
        let ordering = FileSearchOrdering()
        let filter = FileSearchFilter()
        var text = "a2"
        filter.update(text, in: rows)
        ordering.sort(rows, using: order) { filter.update(text, in: $0) }
        text = "报告"
        filter.update(text, in: rows)
        await ordering.waitForResults()
        await filter.waitForResults()
        let expected = rows.sorted(using: order).filter { $0.name.contains(text) }
        XCTAssertEqual(filter.rows.map(\.id), expected.map(\.id))
        let hidden = FileSearchSelection(results: filter.rows, selected: [rows[0].id])
        XCTAssertEqual(hidden.hiddenCount, 1)
        XCTAssertFalse(hidden.mayEdit)
    }
}
