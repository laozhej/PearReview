// Personal Pear Review additions. Distributed under LICENSE.md.
import XCTest

final class FileReviewVisibilityTests: XCTestCase {
    let app = URL(fileURLWithPath: "/Applications/Example.app", isDirectory: true)
    let cache = URL(fileURLWithPath: "/tmp/Cache/Example", isDirectory: true)
    let other = URL(fileURLWithPath: "/tmp/Cache/Other", isDirectory: true)

    func testCollapseBetweenReviewAndConfirmationInvalidatesSelection() {
        let files = [app, cache]
        let selected = Set(files)
        let open = FileReviewSelection(files: files, query: "", selected: selected)
        XCTAssertEqual(open.removalTargets, selected)
        let collapsed = FileReviewSelection(files: files, query: "", selected: selected, folded: [cache])
        XCTAssertEqual(collapsed.hiddenCount, 0)
        XCTAssertEqual(collapsed.foldedSelection, [cache])
        XCTAssertNil(collapsed.removalTargets)
        XCTAssertFalse(FileReviewSelection.permits(selected, files: files, query: "", selected: selected, folded: [cache]))
        XCTAssertTrue(FileReviewSelection.permits(selected, files: files, query: "", selected: selected, folded: [other]))
    }

    func testSearchAndCollapsedCountsDoNotOverlap() {
        let review = FileReviewSelection(files: [app, cache, other], query: "Cache", selected: [app, cache],
                                         folded: [app, cache, other])
        XCTAssertEqual(review.hiddenCount, 1)
        XCTAssertEqual(review.foldedSelection, [cache])
        XCTAssertNil(review.removalTargets)
        XCTAssertEqual(review.toggling(), [app, cache, other])
        XCTAssertEqual(review.toggling([cache]), [app])
    }

    func testLockedAndManualRowsRemainDistinct() {
        let review = FileReviewSelection(files: [app, cache, other], query: "", selected: [],
                                         individual: [cache, other], locked: [other])
        XCTAssertEqual(review.selectable, [app, cache])
        XCTAssertEqual(review.bulkSelectable, [app])
        XCTAssertEqual(review.toggling(), [app])
        XCTAssertTrue(review.toggling([cache, other]).isEmpty)
        let locked = FileReviewSelection(files: [other], query: "", selected: [other], locked: [other])
        XCTAssertNil(locked.removalTargets)
    }
}
