// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// Separates bundle-ID-named sibling directories in macOS application data locations.
struct AppDataDirectoryMatcher {
    private static let storageDirectories: Set<String> = [
        "Application Support", "Application Scripts", "Caches", "Containers",
        "Group Containers", "HTTPStorages", "Logs", "Saved Application State", "WebKit"
    ]

    private let bundleID: String
    private let declaredNames: Set<String>

    init(bundleID: String, declaredNames: [String]) {
        self.bundleID = bundleID.lowercased()
        self.declaredNames = Set(declaredNames.map { $0.lowercased() })
    }

    /// A name match in a source checkout does not establish app ownership.
    /// Only probe candidates in the user's working folders, avoiding extra opens
    /// in Library containers. Worktrees have a .git file instead of a directory.
    static func isUserProject(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let prefix = ScanPath.key(home.path) + "/"
        var path = ScanPath.key(url.standardizedFileURL.path)
        guard path.hasPrefix(prefix), !path.hasPrefix(prefix + "Library/") else { return false }
        while path.hasPrefix(prefix) {
            if path.hasSuffix("/.git") { return true }
            var info = stat()
            if lstat(path + "/.git", &info) == 0 { return true }
            // Do not propose user data if its ownership cannot be inspected.
            if errno != ENOENT && errno != ENOTDIR { return true }
            path = (path as NSString).deletingLastPathComponent
        }
        return false
    }

    func isSiblingData(_ url: URL) -> Bool {
        guard bundleID.contains(".") else { return false }
        let parts = url.pathComponents
        for index in parts.indices where parts[index] == "Library" && index + 2 < parts.count {
            let storage = parts[index + 1]
            guard Self.storageDirectories.contains(storage) else { continue }
            let name = parts[index + 2].lowercased()
            guard name != bundleID, name.hasPrefix(bundleID), !declaredNames.contains(name) else { continue }

            // These suffixes name the app's own state or updater cache in these locations.
            if (storage == "Saved Application State" && name == bundleID + ".savedstate")
                || (storage == "Caches" && name == bundleID + ".shipit") { continue }

            // A file extension is not a sibling directory. Spotlight can supply a
            // directory URL without a trailing slash, so consult its resource type.
            if index + 3 < parts.count || url.hasDirectoryPath
                || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                return true
            }
        }
        return false
    }
}
