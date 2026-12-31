// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// A search narrows bulk edits. It must never silently expand a removal.
struct FileReviewSelection {
    let visible: [URL]
    let selectable: Set<URL>
    let visibleSelection: Set<URL>
    let foldedSelection: Set<URL>
    let bulkSelectable: Set<URL>
    private let selection: Set<URL>

    init(files: [URL], query: String, selected: Set<URL>, names: [URL: String] = [:],
         individual: Set<URL> = [], locked: Set<URL> = [], folded: Set<URL> = []) {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        visible = search.isEmpty ? files : files.filter { path in
            path.path.localizedCaseInsensitiveContains(search)
                || names[path]?.localizedCaseInsensitiveContains(search) == true
        }
        selectable = Set(visible.filter { !locked.contains($0) && Self.canSelect($0) })
        visibleSelection = selected.intersection(selectable)
        foldedSelection = visibleSelection.intersection(folded)
        bulkSelectable = selectable.subtracting(individual)
        selection = selected
    }

    /// A general filesystem search can also show the storage roots
    /// themselves. Don't offer to rename or move an entire home or volume.
    private static let protected: Set<String> = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths = ["/", "/Applications", "/Library", "/System", "/usr", "/bin", "/sbin",
                     "/etc", "/var", "/private", "/tmp", "/opt", "/Users", "/Users/Shared",
                     "/Volumes", "/dev", "/cores", home]
        paths += ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public",
                  "Applications", "Library", ".ssh", ".gnupg", ".config", ".cache", ".local"].map { home + "/" + $0 }
        for library in ["/Library", home + "/Library"] {
            paths += ["Application Support", "Application Scripts", "Caches", "Containers", "Group Containers",
                      "LaunchAgents", "LaunchDaemons", "Preferences", "Preferences/ByHost", "Logs",
                      "PrivilegedHelperTools", "WebKit", "HTTPStorages", "Saved Application State",
                      "Mobile Documents", "CloudStorage", "Keychains"].map { library + "/" + $0 }
        }
        return Set(paths.map { ScanPath.key($0).lowercased() })
    }()

    static func canSelect(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = ScanPath.key(url.path)
        guard path.hasPrefix("/"), !path.contains("\0"), !ScanPath.isTrash(path) else { return false }
        let folded = path.lowercased()
        if protected.contains(folded) || folded.hasPrefix("/system/") { return false }
        if folded.hasPrefix("/volumes/") || folded.hasPrefix("/users/") {
            if folded.split(separator: "/").count == 2 { return false }
        }
        return true
    }

    var hiddenCount: Int { selection.count - visibleSelection.count }
    var allSelected: Bool { deselects(visible) }

    func deselects(_ group: [URL]) -> Bool {
        let bulk = bulkSelectable.intersection(group)
        return bulk.isSubset(of: selection) && !visibleSelection.isDisjoint(with: group)
    }

    var removalTargets: Set<URL>? {
        guard hiddenCount == 0, foldedSelection.isEmpty, !visibleSelection.isEmpty else { return nil }
        return visibleSelection
    }

    func toggling(_ group: [URL]? = nil) -> Set<URL> {
        let rows = group ?? visible
        if deselects(rows) { return selection.subtracting(selectable.intersection(rows)) }
        return selection.union(bulkSelectable.intersection(rows))
    }

    /// Recheck the current result after confirmation and after any suspension.
    /// This also rejects stale paths that are no longer part of the scan.
    static func permits(_ targets: Set<URL>, files: [URL], query: String, selected: Set<URL>,
                        names: [URL: String] = [:], folded: Set<URL> = []) -> Bool {
        guard targets == selected, !targets.isEmpty else { return false }
        return FileReviewSelection(files: files, query: query, selected: selected, names: names, folded: folded).removalTargets == targets
    }
}

/// If the name now points at another item, require a new review. Contents
/// can legitimately change while the app is shutting down.
struct FileReviewIdentity: Hashable {
    let device: dev_t
    let inode: ino_t
    let created: time_t
    let nanoseconds: Int
    let kind: mode_t
    let locked: Bool

    init?(_ url: URL) {
        var info = stat()
        guard let type = ScanPath.physicalType(url), lstat(ScanPath.key(url.path), &info) == 0,
              info.st_mode & S_IFMT == type else { return nil }
        device = info.st_dev
        inode = info.st_ino
        created = info.st_birthtimespec.tv_sec
        nanoseconds = info.st_birthtimespec.tv_nsec
        kind = info.st_mode & S_IFMT
        locked = info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE) != 0
    }

    static func capture(_ paths: Set<URL>) -> [URL: Self]? {
        guard !paths.isEmpty else { return nil }
        var result = [URL: Self]()
        for url in paths {
            guard FileReviewSelection.canSelect(url), let identity = Self(url), !identity.locked else { return nil }
            result[url] = identity
        }
        return result
    }

    static func matches(_ paths: Set<URL>, reviewed: [URL: Self]) -> Bool {
        !paths.isEmpty && paths.allSatisfy { path in
            guard let expected = reviewed[path] else { return false }
            return Self(path) == expected
        }
    }
}

/// Keep confirmed bytes visible even when a different item is unreadable.
struct FileReviewTotal {
    private(set) var bytes: Int64 = 0
    private(set) var partial = false

    init<S: Sequence>(_ files: S, sizes: [URL: Int64], unknown: Set<URL>) where S.Element == URL {
        for file in files {
            guard !unknown.contains(file), let value = sizes[file] else {
                partial = true
                continue
            }
            let (sum, overflow) = bytes.addingReportingOverflow(value)
            if overflow {
                partial = true
            } else {
                bytes = sum
            }
        }
    }

    var text: String {
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        guard partial else { return size }
        return bytes == 0 ? String(localized: "Size unavailable") : String(localized: "At least \(size)")
    }
}

/// The app menu can act on its own verified bundle only. Check the executable
/// and metadata again after confirmation, even if the parent inode is unchanged.
struct OwnBundleReview: Equatable {
    let url: URL
    let targets: [URL: FileReviewIdentity]
    private let executable: FileReviewIdentity
    private let metadata: FileReviewIdentity

    init?(_ url: URL) {
        let info = url.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        let binary = url.appendingPathComponent("Contents/MacOS/Pearcleaner", isDirectory: false)
        guard url.pathExtension == "app", let captured = FileReviewIdentity.capture([url]),
              captured[url]?.kind == S_IFDIR,
              let metadata = FileReviewIdentity(info), metadata.kind == S_IFREG,
              let values = try? ScanPath.propertyList(info),
              values["CFBundleIdentifier"] as? String == "local.tools.PearReview",
              values["CFBundleExecutable"] as? String == "Pearcleaner",
              let executable = FileReviewIdentity(binary), executable.kind == S_IFREG else { return nil }
        self.url = url
        self.targets = captured
        self.executable = executable
        self.metadata = metadata
    }

    var isCurrent: Bool { Self(url) == self }
}
