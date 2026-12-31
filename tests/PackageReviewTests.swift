// Personal Pear Review additions. Updated 2026-12-29.
import Foundation

enum PackageReviewTests {
    static func run(in work: URL) throws {
        let base = work.appendingPathComponent("Shared Prefix", isDirectory: true)
        let app = base.appendingPathComponent("Studio.app", isDirectory: true)
        let binary = app.appendingPathComponent("Studio")
        let info = app.appendingPathComponent("Contents/Info.plist")
        let extra = base.appendingPathComponent("Plugin")
        let unrelated = base.appendingPathComponent("User file")
        try FileManager.default.createDirectory(at: info.deletingLastPathComponent(), withIntermediateDirectories: true)
        for file in [extra, binary, info, unrelated] { try Data([1]).write(to: file) }
        func review(_ files: [String]) -> Set<String> {
            Set(PackageReviewPaths.existing(in: files, prefix: base.path))
        }
        precondition(review([]).isEmpty)
        precondition(review(["/Library", "/Library/./Application Support", "/Applications", "relative",
                             base.path, base.path + "/.", base.path + "/Studio.app/../User file"]).isEmpty)
        let listed = review([app.path, info.path, binary.path, extra.path, extra.path, base.path + "/./Plugin",
                             base.path + "/Missing", base.path + "/."])
        precondition(listed == [ScanPath.key(app.path), ScanPath.key(extra.path)])
        precondition(review([app.path]).isEmpty)
        precondition(review([app.path, binary.path]) == [ScanPath.key(binary.path)])
        // A shared subdirectory may already contain personal files.
        let shared = base.appendingPathComponent("Shared")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let listedFile = shared.appendingPathComponent("ReceiptFile")
        try Data([2]).write(to: listedFile)
        try Data([3]).write(to: shared.appendingPathComponent("Unrelated"))
        precondition(review([shared.path, listedFile.path]) == [ScanPath.key(listedFile.path)])
        let link = base.appendingPathComponent("Redirect")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shared)
        precondition(review([link.path, link.appendingPathComponent("Unrelated").path]).isEmpty)
        precondition(review([binary.path]) == [ScanPath.key(binary.path)])
        precondition(!PackageReviewPaths.completesPackage(selected: [], verified: [], total: 0))
        precondition(!PackageReviewPaths.completesPackage(selected: [ScanPath.key(app.path)], verified: listed, total: 2))
        precondition(!PackageReviewPaths.completesPackage(selected: listed, verified: listed, total: 3))
        precondition(!PackageReviewPaths.completesPackage(selected: [unrelated.path, extra.path], verified: listed, total: 2))
        precondition(PackageReviewPaths.completesPackage(selected: listed, verified: listed, total: 2))
        print("PASS: package receipt scope, shared install prefix, duplicate paths, bundle roots and partial selection")
    }
}
