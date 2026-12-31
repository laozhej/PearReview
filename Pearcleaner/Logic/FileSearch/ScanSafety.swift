// Personal Pear Review additions. Distributed under LICENSE.md.
import Darwin
import Foundation

/// File exclusions preserve separators, dots and dashes. An excluded child
/// also protects its parent from a recursive move. Keywords retain the
/// existing case- and punctuation-insensitive matching behavior.
struct ScanExclusions {
    private let paths: Set<String>
    private let keywords: [String]

    init(_ values: [String]) {
        var folders = Set<String>()
        var words: [String] = []
        for value in values where !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if value.hasPrefix("/") || value.hasPrefix("~/") || value == "~" {
                let path = (value as NSString).expandingTildeInPath
                folders.insert(ScanPath.key(path).lowercased())
            } else {
                let word = value.pearFormat()
                if !word.isEmpty { words.append(word) }
            }
        }
        paths = folders
        keywords = words
    }

    func excludes(_ url: URL) -> Bool {
        guard !paths.isEmpty || !keywords.isEmpty else { return false }
        let path = ScanPath.key(url.path)
        if !paths.isEmpty {
            let folded = path.lowercased()
            if paths.contains(where: { $0 == "/" || folded == $0 || folded.hasPrefix($0 + "/") || $0.hasPrefix(folded + "/") }) {
                return true
            }
        }
        if keywords.isEmpty { return false }
        let text = path.pearFormat()
        return keywords.contains(where: text.contains)
    }
}

enum ScanPath {
    /// Use the same spellings for macOS system aliases. Do not resolve
    /// arbitrary symlinks to their targets while creating comparison keys.
    static func key(_ path: String) -> String {
        var result = path
        while result.hasSuffix("/") && result != "/" { result.removeLast() }
        for alias in ["/var", "/tmp", "/etc"] where result == alias || result.hasPrefix(alias + "/") {
            return "/private" + result
        }
        return result
    }

    static func isUnder(_ path: String, _ parent: String) -> Bool {
        path == parent || path.hasPrefix(parent + "/")
    }

    static func isTrash(_ path: String) -> Bool {
        path.split(separator: "/").contains { part in
            part.caseInsensitiveCompare(".Trash") == .orderedSame ||
            part.caseInsensitiveCompare(".Trashes") == .orderedSame
        }
    }

    /// Refuse a link at any level, even if the final filename is ordinary.
    /// This checks only metadata. An open of protected app data could stall
    /// the UI or request additional access.
    static func physicalType(_ url: URL) -> mode_t? {
        try? checkedType(url)
    }

    static func checkedType(_ url: URL) throws -> mode_t {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else {
            throw POSIXError(.EINVAL)
        }
        let path = key(url.path)
        guard path.hasPrefix("/"), path != "/", !path.contains("\0") else { throw POSIXError(.EINVAL) }
        var current = ""
        var info = stat()
        for part in path.split(separator: "/") {
            guard part != ".", part != ".." else { throw POSIXError(.EINVAL) }
            current += "/" + part
            guard lstat(current, &info) == 0 else {
                let code = errno
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
            }
            if info.st_mode & S_IFMT == S_IFLNK { throw POSIXError(.ELOOP) }
        }
        let type = info.st_mode & S_IFMT
        guard type == S_IFDIR || type == S_IFREG else { throw POSIXError(.EINVAL) }
        return type
    }

    /// Check ordinary storage locations in both directions. Avoid opening
    /// protected container contents to decide whether a match is eligible.
    static func isStorageDirectory(_ url: URL) -> Bool {
        switch url.deletingLastPathComponent().lastPathComponent {
        case "Application Support", "Caches", "Logs", "WebKit", "HTTPStorages":
            return isDataDirectory(url)
        default:
            return true
        }
    }

    /// Some IDs end in ".app". A data folder with that exact name can
    /// still be a cache. Reject real bundles, checkouts and unreadable markers.
    static func isDataDirectory(_ url: URL) -> Bool {
        let appSuffix = url.pathExtension.lowercased() == "app"
        let markers = appSuffix ? [".git", "Contents", "Wrapper", "Info.plist", "_CodeSignature"]
                                : [".git", "Contents/Info.plist", "Info.plist"]
        for item in markers {
            var info = stat()
            if lstat(url.path + "/" + item, &info) == 0 || errno != ENOENT { return false }
        }
        return true
    }

    /// Compare by path components, including when Foundation guesses a
    /// different directory flag for the same URL. Avoid counting a subtree
    /// twice and never let a broad hit swallow the selected application.
    static func uniqueRoots(_ items: [URL], target: URL? = nil) -> [URL] {
        let protected = target.map { key($0.path) }
        var kept = Set<String>()
        let entries: [(url: URL, path: String)] = items.map { ($0, key($0.path)) }
        let ordered = entries.sorted { left, right in
            if left.path != right.path { return left.path < right.path }
            return left.url.absoluteString < right.url.absoluteString
        }
        return ordered.compactMap { entry -> URL? in
            if let protected, entry.path != protected && isUnder(protected, entry.path) { return nil }
            var parent = (entry.path as NSString).deletingLastPathComponent
            while !parent.isEmpty, parent != "/" {
                if kept.contains(parent) { return nil }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return kept.insert(entry.path).inserted ? entry.url : nil
        }
    }

    /// Interrupted reads of container metadata can recover on a fresh open.
    /// Retry only a direct POSIX EINTR and only once, inside the same scan
    /// job and deadline. Access failures and a second interruption propagate.
    static func containerOwner(at url: URL, isActive: () -> Bool,
                               read: (URL) throws -> [String: Any]? = propertyList) throws -> String? {
        func owner() throws -> String? {
            try read(url)?["MCMMetadataIdentifier"] as? String
        }
        do {
            return try owner()
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EINTR) {
            guard isActive(), let value = try owner(), !value.isEmpty else { throw error }
            return value
        }
    }

    /// Read the property list at the inspected path, without following
    /// symlinks or blocking on devices, pipes or a growing file.
    static func propertyList(_ url: URL) throws -> [String: Any]? {
        let fd = open(key(url.path), O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            let code = errno
            if code == ENOENT || code == ENOTDIR { return nil }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadCorruptFile) }
        guard info.st_size >= 0, info.st_size <= 8 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let bytes = try handle.read(upToCount: Int(info.st_size) + 1) ?? Data()
        guard bytes.count == info.st_size,
              let result = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any]
        else { throw CocoaError(.fileReadCorruptFile) }
        return result
    }
}
