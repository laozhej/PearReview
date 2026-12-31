// Personal Pear Review additions. Distributed under LICENSE.md.
import Darwin
import Foundation

/// A read-only interchange format. No command in Pearcleaner accepts this
/// document as permission to move files. Paths may contain tabs or line breaks.
struct ScanReport: Encodable {
    enum Source: String, Encodable { case cli, window }

    struct Target: Encodable {
        let bundleIdentifier: String
        let path: String
        let sensitivity: String
    }

    struct Item: Encodable {
        let path: String
        let reviewReason: String?
        let logicalBytes: Int64?
    }

    struct Issue: Encodable {
        let path: String
        let kind: String
        let reason: String
    }

    let schemaVersion = 1
    let sizeMode: String?
    let exportedAt: String?
    let build: String
    let source: Source
    let kind: String
    let target: Target?
    let complete: Bool
    let items: [Item]
    let issues: [Issue]

    init(build: String, source: Source, target: Target?, paths: [URL], issues: [FileScanIssue],
         cancelled: Bool = false, sizes: ReportSizes? = nil, exportDate: Date? = nil,
         reviewReason: (URL) -> String?) {
        self.build = build
        self.source = source
        self.kind = target == nil ? "orphans" : "application"
        self.target = target
        self.exportedAt = exportDate?.ISO8601Format()
        self.sizeMode = sizes == nil ? nil : "logical"
        var allIssues = issues
        var ids = Set(issues.map(\.id))
        for issue in sizes?.issues ?? [] where ids.insert(issue.id).inserted { allIssues.append(issue) }
        var reported = Set(allIssues.map(\.path))
        self.items = paths.map { url in
            let bytes = sizes?[url]
            if sizes != nil, bytes == nil, reported.insert(url.path).inserted {
                allIssues.append(.detail(path: url.path, changed: false))
            }
            return Item(path: url.path, reviewReason: reviewReason(url), logicalBytes: bytes)
        }.sorted { $0.path < $1.path }
        self.complete = !cancelled && allIssues.isEmpty
        self.issues = allIssues.map { Issue(path: $0.path, kind: $0.kind.rawValue, reason: $0.reason) }
            .sorted { ($0.path, $0.kind, $0.reason) < ($1.path, $1.kind, $1.reason) }
    }

    // Avoid exposing an application name in the suggested filename.
    var suggestedFilename: String {
        let time = exportedAt.map { "-" + $0.replacingOccurrences(of: ":", with: "-") } ?? ""
        return "PearReview-\(kind)\(time).pear-scan.json"
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var bytes = try encoder.encode(self)
        bytes.append(0x0A)
        return bytes
    }

    @concurrent
    func save(to url: URL) async throws {
        guard url.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let contents = try data()
        let directory = url.deletingLastPathComponent()
        // Create the private file in the destination directory. It is owner-only
        // from the first write and rename replaces a symlink, never its target.
        var template = directory.appendingPathComponent(".pear-report.XXXXXX", isDirectory: false).path.utf8CString
        let fd = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let temporary = String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: contents)
            try handle.close()
            guard rename(temporary, url.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            unlink(temporary)
            throw error
        }
    }

    /// A separate, closed list of scalar fields. Adding a property to the
    /// full report cannot accidentally add it to a public issue summary.
    private struct Counts: Encodable {
        let items: Int
        let issues: Int
        let complete: Bool
        let marked: Int
        let measured: Int
        let requestedSizes: Bool
        let accessDenied: Int
        let unverifiedContainers: Int
    }

    func summaryData() throws -> Data {
        let denials = issues.lazy.filter { $0.kind == "permission" }
        let counts = Counts(items: items.count, issues: issues.count, complete: complete,
                            marked: items.lazy.filter { $0.reviewReason != nil }.count,
                            measured: items.lazy.filter { $0.logicalBytes != nil }.count,
                            requestedSizes: sizeMode != nil, accessDenied: denials.count,
                            unverifiedContainers: denials.filter { ScanIssueSummary.Section.isContainerMetadata($0.path) }.count)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(["summary": counts])
        data.append(0x0a)
        return data
    }

    func writeAndExit(summary: Bool = false) throws -> Never {
        let output = try summary ? summaryData() : data()
        try FileHandle.standardOutput.write(contentsOf: output)
        exit(complete ? 0 : 2)
    }
}
