// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-30.

import XCTest

final class ScanIssueSummaryTests: XCTestCase {
    func testAccessDenialsAreVisibleBeforeOpeningDetails() throws {
        let issues = (0..<22).map { FileScanIssue(path: "/Example/\($0)", kind: .permission, reason: "Denied") }
        let summary = ScanIssueSummary(issues)
        XCTAssertTrue(summary.hasDeniedAccess)
        XCTAssertEqual(summary.sections.count, 1)
        let section = try XCTUnwrap(summary.sections.first)
        XCTAssertEqual(section.issues, issues)
        XCTAssertEqual(section.commonReason, "Denied")
        XCTAssertEqual(summary.headline, String(localized: "Access denied (\(issues.count))"))
        XCTAssertTrue(summary.reviewMessage.contains(summary.headline))
        XCTAssertNotEqual(summary.reviewMessage, summary.headline)
        XCTAssertFalse(summary.reviewMessage.contains("/Example"))
    }

    func testContainerDenialsStaySeparateFromOtherLocations() throws {
        let root = "/Users/Demo/Library/Containers/"
        let suffix = "/.com.apple.containermanagerd.metadata.plist"
        let metadata = (0..<20).map { _ in
            FileScanIssue(path: root + UUID().uuidString + suffix, kind: .permission, reason: "Denied")
        }
        let ordinary = [root + "org.example.editor" + suffix, "/Other/Containers/" + UUID().uuidString + suffix,
                        root + UUID().uuidString + "/Data" + suffix, "/Library/Caches", "Launch Services"]
            .map { FileScanIssue(path: $0, kind: .permission, reason: "Denied") }
        let timeout = FileScanIssue(path: metadata[0].path, kind: .timedOut, reason: "Timeout")
        let summary = ScanIssueSummary(metadata + ordinary + [timeout])
        let denied = try XCTUnwrap(summary.sections.first)
        XCTAssertEqual(denied.containerMetadata, metadata)
        XCTAssertEqual(denied.remaining, ordinary)
        XCTAssertEqual(denied.issues.count, 25)
        XCTAssertEqual(denied.commonReason, "Denied")
        XCTAssertTrue(summary.sections[1].containerMetadata.isEmpty)
        XCTAssertTrue(summary.reviewMessage.contains("25"))
        XCTAssertTrue(summary.hasDeniedAccess)
    }

    func testTimeoutTotalsKeepQueuedAndStartedPathsDistinct() throws {
        let issues = [FileScanIssue(path: "/a", kind: .notStarted, reason: ""),
                      FileScanIssue(path: "/b", kind: .permission, reason: "No access"),
                      FileScanIssue(path: "/c", kind: .timedOut, reason: ""),
                      FileScanIssue(path: "/d", kind: .notStarted, reason: "")]
        let summary = ScanIssueSummary(issues)
        XCTAssertTrue(summary.hasDeniedAccess)
        XCTAssertEqual(summary.sections.map(\.kind), [.permission, .timedOut, .notStarted])
        XCTAssertEqual(try XCTUnwrap(summary.sections.last).issues.map(\.path), ["/a", "/d"])
        XCTAssertTrue(summary.headline.contains("1"))
        XCTAssertTrue(summary.headline.contains("3"))
        XCTAssertEqual(summary.headline.components(separatedBy: " · ").count, 2)
    }

    func testDifferentErrorsKeepTheirOwnExplanations() throws {
        let issues = [FileScanIssue(path: "/a", kind: .other, reason: "Offline"),
                      FileScanIssue(path: "/b", kind: .other, reason: "Changed"),
                      FileScanIssue(path: "/c", kind: .sizeUnavailable, reason: "Unknown")]
        let summary = ScanIssueSummary(issues)
        XCTAssertFalse(summary.hasDeniedAccess)
        XCTAssertNil(try XCTUnwrap(summary.sections.last).commonReason)
        XCTAssertEqual(summary.sections.map(\.kind), [.sizeUnavailable, .other])
        XCTAssertFalse(summary.reviewMessage.contains("Offline"))
        XCTAssertFalse(summary.reviewMessage.contains("Changed"))
        XCTAssertEqual(summary.sections.last?.issues.map(\.reason), ["Offline", "Changed"])
        XCTAssertTrue(ScanIssueSummary([]).sections.isEmpty)
        XCTAssertTrue(ScanIssueSummary([]).headline.isEmpty)
    }

    func testSizeOnlyWarningAndPackagedChineseSummaries() throws {
        let summary = ScanIssueSummary([.detail(path: "/a", changed: false)])
        XCTAssertTrue(summary.onlySizesUnavailable)
        XCTAssertFalse(summary.hasDeniedAccess)
        XCTAssertFalse(ScanIssueSummary([.detail(path: "/a", changed: true)]).onlySizesUnavailable)
        let resources = Bundle(for: Self.self)
        for locale in ["zh-Hans", "zh-Hant", "zh-HK"] {
            let path = try XCTUnwrap(resources.url(forResource: locale, withExtension: "lproj"))
            let bundle = try XCTUnwrap(Bundle(url: path))
            for key in ["Access denied (%lld)", "Unverified container owners (%lld)", "Time limit reached (%lld)", "Size unavailable (%lld)", "Read errors (%lld)"] {
                let format = bundle.localizedString(forKey: key, value: nil, table: nil)
                XCTAssertNotEqual(format, key)
                XCTAssertEqual(format.components(separatedBy: "%lld").count, 2)
            }
            let denied = String(localized: "Access denied (\(22))", bundle: bundle)
            let title = String(localized: "\(denied). Select files manually.", bundle: bundle)
            XCTAssertTrue(title.contains("22"))
            XCTAssertTrue(title.contains(locale == "zh-Hans" ? "手动" : "手動"))
            XCTAssertFalse(title.contains("%"))
        }
    }
}
