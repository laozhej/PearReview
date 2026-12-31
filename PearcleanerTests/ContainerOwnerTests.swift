// Personal Pear Review additions. Distributed under LICENSE.md.
import XCTest

final class ContainerOwnerTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/test/.com.apple.containermanagerd.metadata.plist")

    func testOneInterruptedReadCanRecoverWithinTheSameRequest() throws {
        var attempts = 0
        let id = try ScanPath.containerOwner(at: url, isActive: { true }) { current in
            XCTAssertEqual(current, self.url)
            attempts += 1
            if attempts == 1 { throw POSIXError(.EINTR) }
            return ["MCMMetadataIdentifier": "org.example.Fixture"]
        }
        XCTAssertEqual(id, "org.example.Fixture")
        XCTAssertEqual(attempts, 2)
    }

    func testNoRetryForDenialsOtherErrorsOrEndedRequests() throws {
        for code in [EACCES, EPERM, EIO, EAGAIN, ELOOP, EINTR] {
            var attempts = 0
            XCTAssertThrowsError(try ScanPath.containerOwner(at: url, isActive: { code != EINTR }) { _ in
                attempts += 1
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
            }) { error in
                XCTAssertEqual((error as NSError).code, Int(code))
                let expected: FileScanIssue.Kind = (code == EACCES || code == EPERM) ? .permission : .other
                XCTAssertEqual(FileScanIssue(path: self.url.path, error: error)?.kind, expected)
            }
            XCTAssertEqual(attempts, 1)
        }
        var count = 0
        XCTAssertThrowsError(try ScanPath.containerOwner(at: url, isActive: { true }) { _ in
            count += 1
            throw NSError(domain: NSCocoaErrorDomain, code: Int(EINTR))
        })
        XCTAssertEqual(count, 1)
        XCTAssertNil(try ScanPath.containerOwner(at: url, isActive: { true }) { _ in nil })
    }

    func testSecondFailureOrUnverifiedRetryRemainsIncomplete() {
        for result in ["interrupt", "deny", "gone", "empty", "wrong type"] {
            var attempts = 0
            XCTAssertThrowsError(try ScanPath.containerOwner(at: url, isActive: { true }) { _ in
                attempts += 1
                if attempts == 1 { throw POSIXError(.EINTR) }
                switch result {
                case "interrupt": throw POSIXError(.EINTR)
                case "deny": throw POSIXError(.EACCES)
                case "gone": return nil
                case "empty": return ["MCMMetadataIdentifier": ""]
                default: return ["MCMMetadataIdentifier": 1]
                }
            }) { error in
                XCTAssertEqual((error as NSError).code, Int(result == "deny" ? EACCES : EINTR))
            }
            XCTAssertEqual(attempts, 2)
        }
    }

    func testRealRetryDoesNotFollowLinks() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let actual = root.appendingPathComponent("source")
        let link = root.appendingPathComponent("metadata")
        try PropertyListSerialization.data(fromPropertyList: ["MCMMetadataIdentifier": "org.example.Test"],
                                           format: .binary, options: 0).write(to: actual)
        try manager.createSymbolicLink(at: link, withDestinationURL: actual)
        XCTAssertEqual(try ScanPath.containerOwner(at: actual, isActive: { true }), "org.example.Test")
        var attempts = 0
        XCTAssertThrowsError(try ScanPath.containerOwner(at: link, isActive: { true }) { path in
            attempts += 1
            if attempts == 1 { throw POSIXError(.EINTR) }
            return try ScanPath.propertyList(path)
        })
        XCTAssertEqual(attempts, 2)
    }
}
