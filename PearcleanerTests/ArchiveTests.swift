// Pear Review additions. These tests never touch the user's application files.
import Foundation
import XCTest

final class ArchiveTests: XCTestCase {
    private var folder: URL!
    private var source: URL!
    private var destination: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("archive-" + UUID().uuidString, isDirectory: true)
        source = folder.appendingPathComponent("应用 A", isDirectory: true)
        destination = folder.appendingPathComponent("copy.tar")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    func testArchiveRoundTripAndOwnerOnlyPermissions() async throws {
        let name = "名字 & #1\nsecond line"
        let item = source.appendingPathComponent(name)
        let bytes = Data("private example".utf8)
        try bytes.write(to: item)
        try Data("unselected".utf8).write(to: folder.appendingPathComponent("other"))
        let selected: Set<URL> = [source, item]
        let reviewed = try XCTUnwrap(FileReviewIdentity.capture(selected))
        try await ReviewArchive.save(selected, reviewed: reviewed, to: destination, roots: [folder])
        let info = try FileManager.default.attributesOfItem(atPath: destination.path)
        XCTAssertEqual(info[.posixPermissions] as? Int, 0o600)
        let tar = try Data(contentsOf: destination)
        XCTAssertEqual(String(decoding: tar[257..<262], as: UTF8.self), "ustar")
        let extraction = folder.appendingPathComponent("extracted")
        try FileManager.default.createDirectory(at: extraction, withIntermediateDirectories: false)
        let reader = Process()
        reader.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        reader.arguments = ["-xf", destination.path, "-C", extraction.path]
        try reader.run()
        reader.waitUntilExit()
        XCTAssertEqual(reader.terminationStatus, 0)
        let relative = String(ScanPath.key(item.path).dropFirst())
        XCTAssertEqual(try Data(contentsOf: extraction.appendingPathComponent(relative)), bytes)
        let parent = extraction.appendingPathComponent(String(ScanPath.key(folder.path).dropFirst()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: parent.appendingPathComponent("other").path))
        XCTAssertEqual(try Data(contentsOf: item), bytes)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .contains(where: { $0.hasPrefix(".pear-archive.") }))
    }

    func testChangedOrUnsupportedSelectionPreservesOutput() async throws {
        let original = Data("original".utf8)
        try original.write(to: destination)
        let file = source.appendingPathComponent("item")
        try original.write(to: file)
        let reviewed = try XCTUnwrap(FileReviewIdentity.capture([file]))
        try Data([0, 1]).write(to: file, options: .atomic)
        for roots in [[folder!], []] {
            do {
                try await ReviewArchive.save([file], reviewed: reviewed, to: destination, roots: roots)
                XCTFail("Changed or unsupported selection should not be archived.")
            } catch ReviewArchive.Failure.changed {} catch ReviewArchive.Failure.unsafeSelection {}
        }
        XCTAssertEqual(try Data(contentsOf: destination), original)
    }

    func testRefusesOverlappingDestinationAndSymbolicLinks() async throws {
        let review = try XCTUnwrap(FileReviewIdentity.capture([source]))
        let output = source.appendingPathComponent("loop.tar")
        do {
            try await ReviewArchive.save([source], reviewed: review, to: output, roots: [folder])
            XCTFail("Archive must stay outside its input.")
        } catch ReviewArchive.Failure.destinationInsideSelection {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let linkedFile = folder.appendingPathComponent("existing")
        try Data([3]).write(to: linkedFile)
        try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: linkedFile)
        do {
            try await ReviewArchive.save([source], reviewed: review, to: destination, roots: [folder])
            XCTFail("A symbolic link is not an approved destination.")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: linkedFile), Data([3]))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: destination.path), linkedFile.path)
    }

    func testProposedArchiveNameIsASingleComponent() {
        let name = ReviewArchive.name(for: "../Unusual:\n" + String(repeating: "名字", count: 200))
        XCTAssertFalse(name.contains("/"))
        XCTAssertFalse(name.contains("\n"))
        XCTAssertTrue(name.hasSuffix(".tar"))
        XCTAssertLessThanOrEqual(name.utf8.count, 180)
    }
}
