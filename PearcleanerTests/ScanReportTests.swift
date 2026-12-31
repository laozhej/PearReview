// Personal Pear Review additions. Distributed under LICENSE.md.
import XCTest

final class ScanReportTests: XCTestCase {
    private let app = ScanReport.Target(bundleIdentifier: "org.example.测试", path: "/Apps/Test.app", sensitivity: "deep")

    func testOneDocumentPreservesExactPathsAndReasons() throws {
        let first = URL(fileURLWithPath: "/a/\n原样\t\"x\".txt", isDirectory: false)
        let second = URL(fileURLWithPath: "/z/Other", isDirectory: true)
        let report = ScanReport(build: "128", source: .cli, target: app, paths: [second, first], issues: []) {
            $0 == second ? "shared" : nil
        }
        let data = try report.data()
        XCTAssertEqual(data.filter { $0 == 10 }.count, 1)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["kind"] as? String, "application")
        XCTAssertEqual(json["source"] as? String, "cli")
        XCTAssertEqual(json["build"] as? String, "128")
        XCTAssertEqual(json["schemaVersion"] as? Int, 1)
        XCTAssertEqual(json["complete"] as? Bool, true)
        XCTAssertEqual((json["target"] as? [String: String])?["sensitivity"], "deep")
        let items = try XCTUnwrap(json["items"] as? [[String: String]])
        XCTAssertEqual(items, [["path": first.path], ["path": second.path, "reviewReason": "shared"]])
    }

    func testPartialScanRetainsIssuesAndStableOrdering() throws {
        let issues = [FileScanIssue(path: "/b", kind: .timedOut, reason: "Timeout"),
                      FileScanIssue(path: "/a", kind: .permission, reason: "Denied\nprivate")]
        let first = ScanReport(build: "128", source: .cli, target: app, paths: [], issues: issues) { _ in nil }
        let other = ScanReport(build: "128", source: .cli, target: app, paths: [], issues: issues.reversed()) { _ in nil }
        XCTAssertFalse(first.complete)
        XCTAssertEqual(try first.data(), try other.data())
        XCTAssertEqual(first.issues.map(\.kind), ["permission", "timedOut"])
        XCTAssertEqual(first.issues.first?.reason, "Denied\nprivate")
    }

    func testWindowReportMatchesSavedDocument() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("报告.pear-scan.json")
        let report = ScanReport(build: "128", source: .window, target: app, paths: [root], issues: []) { _ in "name" }
        try await report.save(to: url)
        XCTAssertEqual(try Data(contentsOf: url), try report.data())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(json["source"] as? String, "window")
        do {
            try await report.save(to: root)
            XCTFail("A directory is not a report file")
        } catch {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testSavingReplacesSymlinkWithoutWritingThroughIt() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let original = root.appendingPathComponent("original")
        let output = root.appendingPathComponent("test.pear-scan.json")
        let contents = Data("preserve".utf8)
        try contents.write(to: original)
        try files.createSymbolicLink(at: output, withDestinationURL: original)
        let report = ScanReport(build: "128", source: .window, target: app, paths: [root], issues: []) { _ in nil }
        try await report.save(to: output)
        XCTAssertEqual(try Data(contentsOf: original), contents)
        XCTAssertEqual(try Data(contentsOf: output), try report.data())
        let attributes = try files.attributesOfItem(atPath: output.path)
        XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeRegular)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path).count, 2)
    }

    func testOrphanReportAndCancellation() throws {
        let url = URL(fileURLWithPath: "/test", isDirectory: false)
        let report = ScanReport(build: "128", source: .cli, target: nil, paths: [url], issues: [], cancelled: true) { _ in "orphan" }
        XCTAssertFalse(report.complete)
        XCTAssertEqual(report.kind, "orphans")
        XCTAssertNil(report.target)
        XCTAssertEqual(report.items.first?.reviewReason, "orphan")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: report.data()) as? [String: Any])
        XCTAssertNil(json["target"])
    }

    func testLogicalSizesPreserveEmptyAndUnknownIndependently() throws {
        let empty = URL(fileURLWithPath: "/a", isDirectory: false)
        let missing = URL(fileURLWithPath: "/b", isDirectory: false)
        let negative = URL(fileURLWithPath: "/c", isDirectory: false)
        let bytes = ReportSizes([empty: 0, missing: 0, negative: -1], unknown: [missing])
        let report = ScanReport(build: "129", source: .window, target: app, paths: [empty, missing, negative],
                                issues: [], sizes: bytes, exportDate: Date(timeIntervalSince1970: 0)) { _ in nil }
        XCTAssertEqual(report.sizeMode, "logical")
        XCTAssertEqual(report.items.map(\.logicalBytes), [0, nil, nil])
        XCTAssertFalse(report.complete)
        XCTAssertEqual(report.issues.map(\.kind), ["sizeUnavailable", "sizeUnavailable"])
        XCTAssertEqual(report.suggestedFilename, "PearReview-application-1970-01-01T00-00-00Z.pear-scan.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: report.data()) as? [String: Any])
        let items = try XCTUnwrap(json["items"] as? [[String: Any]])
        XCTAssertEqual(json["exportedAt"] as? String, "1970-01-01T00:00:00Z")
        XCTAssertEqual(items[0]["logicalBytes"] as? Int, 0)
        XCTAssertNil(items[1]["logicalBytes"])
        XCTAssertNil(items[2]["logicalBytes"])
        let fast = ScanReport(build: "129", source: .cli, target: nil, paths: [empty], issues: []) { _ in "orphan" }
        XCTAssertTrue(fast.complete)
        XCTAssertNil(fast.sizeMode)
        XCTAssertNil(fast.items[0].logicalBytes)
    }

    func testSizesReuseReviewAndDoNotFollowSymlinks() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let data = root.appendingPathComponent("data", isDirectory: true)
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let outside = root.appendingPathComponent("outside")
        let link = data.appendingPathComponent("reference")
        try Data(repeating: 8, count: 12345).write(to: outside)
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        try Data(repeating: 7, count: 11).write(to: data.appendingPathComponent("bytes"))
        let identity = try XCTUnwrap(FileReviewIdentity(data))
        let sizes = ReportSizes.measure([data], reviewed: [data: identity])
        XCTAssertTrue(sizes.issues.isEmpty)
        let linkSize = try XCTUnwrap(fm.attributesOfItem(atPath: link.path)[.size] as? NSNumber)
        XCTAssertEqual(sizes[data], 11 + linkSize.int64Value)
        let before = ReportSizes.measure([data], reviewed: [:]) { _,_ in
            XCTFail("Unverified identities must not start a walk")
            return nil
        }
        XCTAssertNil(before[data])
        XCTAssertEqual(before.issues.map(\.kind), [.other])
        let during = ReportSizes.measure([data], reviewed: [data: identity]) { url,_ in
            do {
                try fm.moveItem(at: url, to: root.appendingPathComponent("old"))
                try fm.createDirectory(at: url, withIntermediateDirectories: false)
            } catch { XCTFail(error.localizedDescription) }
            return 44
        }
        XCTAssertNil(during[data])
        XCTAssertEqual(during.issues.map(\.kind), [.other])
    }

    func testTimeoutRemainsPartialWithoutDuplicateSizeIssue() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let identity = try XCTUnwrap(FileReviewIdentity(root))
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let sizes = ReportSizes.measure([root], reviewed: [root: identity], timeout: 0.04) { _,_ in
            _ = gate.wait(timeout: .now() + 2)
            return 50
        }
        XCTAssertNil(sizes[root])
        let issue = try XCTUnwrap(sizes.issues.first)
        XCTAssertTrue([.timedOut, .notStarted].contains(issue.kind))
        let report = ScanReport(build: "129", source: .cli, target: nil, paths: [root],
                                issues: [issue], sizes: sizes) { _ in "orphan" }
        XCTAssertEqual(report.issues.count, 1)
        XCTAssertFalse(report.complete)
        XCTAssertNil(report.items[0].logicalBytes)
    }

    func testLogicalBytesRoundTripWithoutNarrowingOrAdding() throws {
        let a = URL(fileURLWithPath: "/a", isDirectory: false)
        let b = URL(fileURLWithPath: "/b", isDirectory: false)
        let report = ScanReport(build: "129", source: .cli, target: nil, paths: [b, a],
                                issues: [], sizes: ReportSizes([a: .max, b: 13])) { _ in "orphan" }
        XCTAssertTrue(report.complete)
        XCTAssertEqual(report.items.map(\.logicalBytes), [Int64.max, 13])
        XCTAssertEqual(report.items.map(\.reviewReason), ["orphan", "orphan"])
        XCTAssertTrue(try String(decoding: report.data(), as: UTF8.self).contains(String(Int64.max)))
    }
}
