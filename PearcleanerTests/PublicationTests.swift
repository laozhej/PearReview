// Pear Review regression tests. Distributed under LICENSE.md.
import XCTest

final class PublicationTests: XCTestCase {
    func testLinksPreserveLiteralPaths() throws {
        for name in ["A&B #1", "名字 +%20? #", "É = 空格", "100% +:/子目录"] {
            let file = URL(fileURLWithPath: "/Applications/\(name).app", isDirectory: true)
            let link = try XCTUnwrap(ReviewLink.make(file))
            XCTAssertEqual(try XCTUnwrap(ReviewLink.parse(link)).path, file.path)
            XCTAssertEqual(ReviewLink.parse(file)?.path, file.path)
        }
    }

    func testOnlyLocalAppReviewIsAccepted() throws {
        for raw in ["https://example.org/Other.app", "file://server/User/Test.app", "file:///Applications/x.pkg",
                    "pear-review://resetSettings", "pear-review://appsPaths?add&path=/Other.app",
                    "pear-review://inspect?path=../Test.app", "pear-review://inspect?path=/A/../B.app",
                    "pear-review://inspect?path=/A%00B.app", "pear-review://inspect?path=/A.app#frag",
                    "pear-review://inspect?path=/A.app&path=/B.app", "pear-review://inspect?path=/A.app&reset=1",
                    "pear-review://inspect:9?path=/A.app", "pear-review://inspect?path=//host/A.app",
                    "pear-review://inspect?path=/A.app/child"] {
            XCTAssertNil(ReviewLink.parse(try XCTUnwrap(URL(string: raw))), raw)
        }
    }

    func testPublicCountsContainNoReportStrings() throws {
        let path = URL(fileURLWithPath: "/confidential/Letter.app", isDirectory: true)
        let target = ScanReport.Target(bundleIdentifier: "org.secret.ID", path: path.path, sensitivity: "deep")
        let metadata = "/Users/Demo/Library/Containers/\(UUID())/.com.apple.containermanagerd.metadata.plist"
        let issue = FileScanIssue(path: metadata, kind: .permission, reason: "Do not share this")
        let report = ScanReport(build: "Sensitive", source: .window, target: target, paths: [path], issues: [issue],
                                sizes: ReportSizes([path: 123456], unknown: []), exportDate: Date()) { _ in "private" }
        let bytes = try report.summaryData()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: [String: Any]])
        XCTAssertEqual(Set(object.keys), ["summary"])
        let stats = try XCTUnwrap(object["summary"])
        XCTAssertEqual(Set(stats.keys), ["items","issues","complete","marked","measured","requestedSizes",
                                        "accessDenied","unverifiedContainers"])
        for value in stats.values { XCTAssertTrue(value is NSNumber) }
        for key in ["items","issues","marked","measured","accessDenied","unverifiedContainers"] {
            XCTAssertEqual(stats[key] as? Int, 1)
        }
        XCTAssertEqual(stats["complete"] as? Bool, false)
        XCTAssertEqual(stats["requestedSizes"] as? Bool, true)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("123456"))
    }

    func testCancelledSummaryNeverLooksComplete() throws {
        let report = ScanReport(build: "130", source: .cli, target: nil, paths: [], issues: [],
                                cancelled: true) { _ in nil }
        let bytes = try report.summaryData()
        XCTAssertTrue(String(decoding: bytes, as: UTF8.self).contains("\"complete\":false"))
        XCTAssertEqual(bytes.last, 10)
    }
}

final class ReceiptCatalogTests: XCTestCase {
    private var folder: URL!
    private let id = "org.example.Review"
    private var plist: URL { folder.appendingPathComponent(id + ".plist") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeReceipt()
    }

    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    private func writeReceipt(prefix: String = "/", identifier: String? = nil) throws {
        let values = ["PackageIdentifier": identifier ?? id, "InstallPrefixPath": prefix, "PackageVersion": "1"]
        try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0).write(to: plist, options: .atomic)
    }

    func testNoPayloadIsDistinctFromBadBOM() throws {
        let before = ReceiptCatalog(roots: [folder])
        XCTAssertEqual(before.records.count, 1)
        XCTAssertTrue(try XCTUnwrap(before.records.first).readOnly)
        XCTAssertEqual(before.skipped, 0)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(id + ".bom"), withDestinationURL: plist)
        let after = ReceiptCatalog(roots: [folder])
        XCTAssertEqual(after.skipped, 1)
        XCTAssertTrue(after.records.isEmpty)
    }

    func testDuplicateReceiptIDsWithheld() {
        let catalog = ReceiptCatalog(roots: [folder, folder])
        XCTAssertEqual(catalog.skipped, 2)
        XCTAssertTrue(catalog.records.isEmpty)
    }

    func testLatePayloadAndInPlaceChangesCancelReceiptReview() throws {
        let initial = try XCTUnwrap(ReceiptCatalog(roots: [folder]).records.first)
        XCTAssertTrue(initial.stillCurrent())
        let bom = folder.appendingPathComponent(id + ".bom")
        try Data([0]).write(to: bom)
        XCTAssertFalse(initial.stillCurrent())
        let beforeEdit = try XCTUnwrap(ReceiptCatalog(roots: [folder]).records.first)
        XCTAssertTrue(beforeEdit.stillCurrent())
        let writer = try FileHandle(forWritingTo: bom)
        try writer.write(contentsOf: Data([0, 1, 2]))
        try writer.close()
        XCTAssertEqual(beforeEdit.identities.last, FileReviewIdentity(bom))
        XCTAssertFalse(beforeEdit.stillCurrent())
    }

    func testReceiptOutputIsBoundedAndNeverTruncatedToAValidPrefix() {
        let arguments = ["%s", "abcde"]
        XCTAssertEqual(ReceiptCatalog.read("/usr/bin/printf", arguments, limit: 5), Data("abcde".utf8))
        XCTAssertNil(ReceiptCatalog.read("/usr/bin/printf", arguments, limit: 4))
        XCTAssertNil(ReceiptCatalog.read("/usr/bin/printf", arguments, limit: 0))
        XCTAssertNil(ReceiptCatalog.read("/usr/bin/printf", arguments, limit: 5, timeout: -1))
        XCTAssertNil(ReceiptCatalog.read("/usr/bin/false", [], limit: 10))
    }

    func testRecordReplacementAndUnsafePrefixes() throws {
        let receipt = try XCTUnwrap(ReceiptCatalog(roots: [folder]).records.first)
        XCTAssertTrue(receipt.stillCurrent())
        try writeReceipt(prefix: "/Library/../Applications")
        XCTAssertFalse(receipt.stillCurrent())
        XCTAssertTrue(ReceiptCatalog(roots: [folder]).records.isEmpty)
        try writeReceipt(identifier: "org.example.Other")
        XCTAssertEqual(ReceiptCatalog(roots: [folder]).skipped, 1)
        try writeReceipt(prefix: "")
        XCTAssertEqual(ReceiptCatalog(roots: [folder]).records.first?.location, "/")
    }

    func testRejectsSymlinkedReceiptsAndDirectories() throws {
        let other = folder.appendingPathComponent("file.txt")
        try FileManager.default.moveItem(at: plist, to: other)
        try FileManager.default.createSymbolicLink(at: plist, withDestinationURL: other)
        XCTAssertTrue(ReceiptCatalog(roots: [folder]).records.isEmpty)
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        XCTAssertEqual(ReceiptCatalog(roots: [link]).skipped, 1)
    }

    func testManifestRejectsWrongIdentityAndKeepsNewlines() throws {
        let record = try XCTUnwrap(ReceiptCatalog(roots: [folder]).records.first)
        func payload(_ path: String, owner: String? = nil, version: String = "1", volume: String = "/") throws -> Data {
            let item: [String: Any] = ["pkgid": owner ?? id, "mode": 0o100644]
            let fields: [String: Any] = ["pkgid": id, "pkg-version": version, "volume": volume,
                                          "install-location": "/", "paths": [path: item]]
            return try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        }
        let exact = "Applications/First\nSecond\tName"
        XCTAssertEqual(ReceiptCatalog.manifest(try payload(exact), for: record), ["/" + exact])
        for path in ["", "a/../b", "/absolute", "a//b", "a/./b", "./", "a/"] {
            XCTAssertNil(ReceiptCatalog.manifest(try payload(path), for: record))
        }
        XCTAssertNil(ReceiptCatalog.manifest(try payload("a", owner: "other"), for: record))
        XCTAssertNil(ReceiptCatalog.manifest(try payload("a", version: "2"), for: record))
        XCTAssertNil(ReceiptCatalog.manifest(try payload("a", volume: "/Volumes/Other"), for: record))
    }
}

extension PublicationTests {
    func testOwnBundleReviewNeverIncludesUnrelatedSelectionsOrSideFiles() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let app = folder.appendingPathComponent("Test.app", isDirectory: true)
        let executable = app.appendingPathComponent("Contents/MacOS/Pearcleaner")
        let info = app.appendingPathComponent("Contents/Info.plist")
        try fm.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        try Data("other data".utf8).write(to: folder.appendingPathComponent("Side file"))
        func plist(_ identifier: String) throws {
            try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleIdentifier": identifier, "CFBundleExecutable": "Pearcleaner"
            ], format: .binary, options: 0).write(to: info, options: .atomic)
        }
        XCTAssertNil(OwnBundleReview(app))
        try plist("org.example.SomeOtherApp")
        try Data([0]).write(to: executable)
        XCTAssertNil(OwnBundleReview(app))
        try plist("local.tools.PearReview")
        let valid = try XCTUnwrap(OwnBundleReview(app))
        XCTAssertTrue(valid.isCurrent)
        XCTAssertEqual(Set(valid.targets.keys), [app])
        try Data([1]).write(to: executable, options: .atomic)
        XCTAssertFalse(valid.isCurrent)
        let link = folder.appendingPathComponent("Other.app")
        try fm.createSymbolicLink(at: link, withDestinationURL: app)
        XCTAssertNil(OwnBundleReview(link))
        let next = try XCTUnwrap(OwnBundleReview(app))
        try plist("org.example.Replacement")
        XCTAssertFalse(next.isCurrent)
    }
}
