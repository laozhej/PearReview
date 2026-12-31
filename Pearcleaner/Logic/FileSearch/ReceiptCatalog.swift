// Pear Review additions, distributed under LICENSE.md.
import Foundation
import Darwin

/// This reader only accepts receipts in known local directories. Never take a
/// receipt filename, installation prefix or program name from a scan report.
struct ReceiptCatalog {
    static let local = URL(fileURLWithPath: "/private/var/db/receipts", isDirectory: true)
    static let system = URL(fileURLWithPath: "/Library/Apple/System/Library/Receipts", isDirectory: true)
    static let legacy = URL(fileURLWithPath: "/System/Library/Receipts", isDirectory: true)

    /// Receipt contents, unlike live app data, should not change during a review.
    /// Include changes made through the same open inode as well as replacements.
    struct Stamp: Hashable {
        let identity: FileReviewIdentity
        let size: off_t
        let changed: time_t
        let nanoseconds: Int

        init?(_ file: URL) {
            var info = stat()
            guard let checked = FileReviewIdentity(file), checked.kind == S_IFREG,
                  lstat(ScanPath.key(file.path), &info) == 0,
                  info.st_ino == checked.inode, info.st_dev == checked.device,
                  info.st_mode & S_IFMT == S_IFREG else { return nil }
            identity = checked
            size = info.st_size
            changed = info.st_ctimespec.tv_sec
            nanoseconds = info.st_ctimespec.tv_nsec
        }
    }

    struct Record {
        let identifier: String
        let location: String
        let version: String
        let metadata: [String: Any]
        let files: [URL]
        let stamps: [Stamp]
        var identities: [FileReviewIdentity] { stamps.map(\.identity) }
        let readOnly: Bool

        func stillCurrent() -> Bool {
            guard !files.isEmpty, files.count == stamps.count,
                  zip(files, stamps).allSatisfy({ Stamp($0) == $1 }) else { return false }
            if files.count == 1 {
                let bom = files[0].deletingPathExtension().appendingPathExtension("bom")
                var state = stat()
                return lstat(ScanPath.key(bom.path), &state) == -1 && errno == ENOENT
            }
            return true
        }
    }

    let records: [Record]
    let skipped: Int

    init(roots: [URL] = [local, system, legacy]) {
        var found = [String: Record]()
        var duplicates = Set<String>()
        var problems = 0
        for root in roots {
            do {
                guard try ScanPath.checkedType(root) == S_IFDIR else { problems += 1; continue }
                let entries = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                for entry in entries where entry.pathExtension == "plist" {
                    guard let record = Self.inspect(entry, readOnly: root != Self.local) else {
                        problems += 1
                        continue
                    }
                    if found.updateValue(record, forKey: record.identifier) != nil {
                        duplicates.insert(record.identifier)
                        problems += 1
                    }
                }
            } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) && root != Self.local {
                continue
            } catch { problems += 1 }
        }
        // Multiple owners for one ID are ambiguous. Never pick a winner by enumeration order.
        for identifier in duplicates { found[identifier] = nil; problems += 1 }
        self.records = found.values.sorted { $0.identifier < $1.identifier }
        self.skipped = problems
    }

    static func inspect(_ url: URL, readOnly: Bool) -> Record? {
        guard url.pathExtension == "plist", let stamp = Stamp(url),
              let plist = try? ScanPath.propertyList(url),
              let id = plist["PackageIdentifier"] as? String,
              !id.isEmpty, !id.hasPrefix("-"), id.utf8.count <= 255,
              id.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              id == url.deletingPathExtension().lastPathComponent,
              let prefix = plist["InstallPrefixPath"] as? String,
              let location = location(prefix), Stamp(url) == stamp else { return nil }
        let bom = url.deletingPathExtension().appendingPathExtension("bom")
        var files = [url], stamps = [stamp]
        do {
            guard try ScanPath.checkedType(bom) == S_IFREG, let record = Stamp(bom) else { return nil }
            files.append(bom)
            stamps.append(record)
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
            // An installer can legitimately have no payload.
        } catch { return nil }
        return Record(identifier: id, location: location, version: plist["PackageVersion"] as? String ?? "",
                      metadata: plist, files: files, stamps: stamps,
                      readOnly: readOnly || id.lowercased().hasPrefix("com.apple."))
    }

    static func location(_ raw: String) -> String? {
        guard !raw.contains("\0"), !raw.contains("//") else { return nil }
        let parts = raw.split(separator: "/")
        guard !parts.contains(".."), !parts.contains(".") else { return nil }
        return "/" + parts.joined(separator: "/")
    }

    /// Parse structured entries so a tab or newline inside a filename cannot add a second candidate.
    static func manifest(_ data: Data, for record: Record) -> [String]? {
        guard let payload = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              payload["pkgid"] as? String == record.identifier,
              payload["volume"] as? String == "/",
              payload["pkg-version"] as? String == record.version,
              let prefix = payload["install-location"] as? String, location(prefix) == record.location,
              let entries = payload["paths"] as? [String: [String: Any]] else { return nil }
        var names: [String] = []
        let base = record.location == "/" ? "" : record.location
        names.reserveCapacity(entries.count)
        for (path, entry) in entries {
            guard !path.isEmpty, !path.hasPrefix("/"), !path.hasSuffix("/"),
                  path.utf8.count < 4096, location(path) != nil,
                  entry["pkgid"] as? String == record.identifier,
                  let mode = entry["mode"] as? Int, mode > 0, mode <= 0xffff else { return nil }
            let kind = mode & Int(S_IFMT)
            guard kind == S_IFDIR || kind == S_IFREG || kind == S_IFLNK else { return nil }
            if path.split(separator: "/").contains(where: { $0.hasPrefix("._") }) { continue }
            names.append(base + "/" + path)
        }
        return names.sorted()
    }

    /// Fixed executables with separate arguments, bounded output, no shell.
    static func read(_ program: String, _ arguments: [String], limit: Int, timeout: TimeInterval = 12) -> Data? {
        guard limit > 0, timeout.isFinite, timeout > 0 else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: program)
        task.arguments = arguments
        task.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        let input = pipe.fileHandleForReading
        defer { try? input.close() }
        do { try task.run() } catch { return nil }
        let stop = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        defer {
            stop.cancel()
            if task.isRunning { task.terminate() }
            task.waitUntilExit()
        }
        var data = Data()
        do {
            while let bytes = try input.read(upToCount: 64 * 1024), !bytes.isEmpty {
                guard data.count <= limit - bytes.count else { return nil }
                data.append(bytes)
            }
        } catch { return nil }
        task.waitUntilExit()
        guard task.terminationReason == .exit, task.terminationStatus == 0 else { return nil }
        return data
    }
}
