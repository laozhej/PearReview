// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// Audio plug-ins can have names as short as "EQ". Search both the name
/// and the actual bundle identifier in a single, cancellable directory pass.
struct PluginDataScan {
    let plugin: FileReviewIdentity?
    let files: [FileSearchResult]
    let problems: [FileScanIssue]

    static func find(_ url: URL, identifier: String?, appRoots: [String], exclusions: [String],
                     cancellation: Progress,
                     home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                     includeSystem: Bool = true) -> Self {
        let empty = Self(plugin: nil, files: [], problems: [])
        guard !cancellation.isCancelled else { return empty }
        guard let identity = FileReviewIdentity(url) else {
            return Self(plugin: nil, files: [], problems: [FileScanIssue(
                path: url.path, kind: .other,
                reason: String(localized: "The item changed or became unavailable during the scan."))])
        }
        let index = InstalledAppIndex.discover(in: appRoots, cancellation: cancellation, includeSigning: false)
        var problems = index.issues
        var info: [String: Any] = [:]
        if identity.kind == S_IFDIR {
            do {
                info = try ScanPath.propertyList(url.appendingPathComponent("Contents/Info.plist", isDirectory: false))
                    ?? ScanPath.propertyList(url.appendingPathComponent("Info.plist", isDirectory: false)) ?? [:]
            } catch {
                problems.append(FileScanIssue(path: url.path, kind: .other, reason: error.localizedDescription))
            }
        }
        let id = (info["CFBundleIdentifier"] as? String) ?? identifier ?? ""
        let aliases = ["CFBundleName", "CFBundleDisplayName"].compactMap { info[$0] as? String }
        let policy = AppFileMatchPolicy(identifier: id, target: url, names: aliases, home: home,
                                        exclusions: exclusions, index: index)
        var libraries = [home + "/Library"]
        if includeSystem { libraries.append("/Library") }
        let folders = ["Preferences", "Preferences/ByHost", "Caches", "Application Support", "Logs", "HTTPStorages"]
        let roots = libraries.flatMap { library in folders.map { library + "/" + $0 } }
        let lock = NSLock()
        var files = [FileSearchResult]()
        problems += FileScanSession.collect(paths: roots, cancellation: cancellation) { path, session in
            let root = URL(fileURLWithPath: path, isDirectory: true)
            ScanDirectory.read(root, session: session) { entry in
                guard session.isActive else { return }
                let item = root.appendingPathComponent(entry.name, isDirectory: entry.isDirectory)
                guard let match = policy.match(item, directory: entry.isDirectory),
                      match == .owned || match == .name, policy.eligible(item),
                      item != url, !ScanPath.isUnder(item.path, url.path),
                      !entry.isDirectory || ScanPath.isDataDirectory(item),
                      let identity = FileReviewIdentity(item) else { return }
                do {
                    let data = try item.resourceValues(forKeys: [.totalFileSizeKey, .contentModificationDateKey])
                    let row = FileSearchResult(url: item, name: entry.name, type: item.pathExtension,
                                               size: Int64(data.totalFileSize ?? 0),
                                               dateModified: data.contentModificationDate ?? .distantPast,
                                               isDirectory: entry.isDirectory, identity: identity)
                    lock.withLock { if session.isActive { files.append(row) } }
                } catch {
                    session.recordFailure(path: item.path, error: error)
                }
            }
        }
        guard !cancellation.isCancelled else { return empty }
        return Self(plugin: identity, files: lock.withLock { files }.sorted { $0.url.path < $1.url.path },
                    problems: problems)
    }
}
