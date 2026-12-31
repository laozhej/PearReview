// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// The UI and the owner inventory share bundle boundaries and deduplication.
/// Restricted apps can protect files even when excluded from the app list.
enum ApplicationFolders {
    struct Listing {
        let apps: [URL]
        let issues: [FileScanIssue]
    }

    static func list(in roots: [String], cancellation: Progress?, timeout: TimeInterval = 15,
                     excluding: @escaping (URL) -> Bool = { _ in false }) -> Listing {
        let lock = NSLock()
        var found: [URL] = []
        let issues = visit(roots, cancellation: cancellation, timeout: timeout, excluding: excluding) { url, session in
            lock.withLock { if session.isActive { found.append(url) } }
        }
        if cancellation?.isCancelled == true { return Listing(apps: [], issues: []) }
        return Listing(apps: lock.withLock { found }.sorted { $0.path < $1.path }, issues: issues)
    }

    fileprivate static func visit(
        _ roots: [String], cancellation: Progress?, timeout: TimeInterval,
        excluding: @escaping (URL) -> Bool = { _ in false },
        inspect: @escaping (URL, FileScanSession) -> Void
    ) -> [FileScanIssue] {
        let lock = NSLock()
        var visited = Set<String>()
        let optional = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        func walk(_ directory: URL, _ session: FileScanSession) {
            let path = directory.path
            guard session.isActive, !excluding(directory), !ScanPath.isTrash(path),
                  lock.withLock({ visited.insert(path).inserted }) else { return }
            if directory.pathExtension.lowercased() == "app" {
                autoreleasepool { inspect(directory, session) }
                return
            }
            ScanDirectory.read(directory, session: session, verifyInventory: true) { entry in
                guard entry.isDirectory, session.isActive else { return }
                let child = directory.appendingPathComponent(entry.name, isDirectory: true)
                if child.pathExtension.lowercased() == "app" {
                    walk(child, session)
                } else if !entry.name.hasPrefix(".") {
                    session.enqueue(path: child.path) { walk(child, $0) }
                }
            }
        }

        return FileScanSession.collect(paths: roots.map(ScanPath.key), timeout: timeout, cancellation: cancellation) { path, session in
            guard path.hasPrefix("/"), path != "/" else {
                session.recordFailure(path: path, error: CocoaError(.fileReadInvalidFileName))
                return
            }
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            do {
                guard try ScanPath.checkedType(directory) == S_IFDIR else { throw POSIXError(.ENOTDIR) }
            } catch let error as NSError {
                if error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
                    // ~/Applications is optional. A configured folder that
                    // disappeared (for example an offline disk) is significant.
                    if path != optional { session.recordFailure(path: path, error: CocoaError(.fileReadUnknown)) }
                } else {
                    session.recordFailure(path: path, error: error)
                }
                return
            }
            walk(directory, session)
        }
    }
}

/// A filesystem snapshot independent of the rows already loaded by SwiftUI.
/// The reverse scan needs identities and declared groups, not icons or sizes.
struct InstalledAppIndex {
    struct App {
        let identifier: String
        let aliases: Set<String>
        let groups: Set<String>
        let team: String?
        let path: String

        init(identifier: String, path: String, names: [String], groups: [String] = [], team: String? = nil) {
            self.identifier = identifier.lowercased()
            self.path = ScanPath.key(path)
            self.groups = Set(groups.filter { !$0.isEmpty }.map { $0.lowercased() })
            self.team = team?.lowercased()
            let filename = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            aliases = Set((names + [filename]).map { $0.lowercased() }.filter { !$0.isEmpty })
        }
    }

    private var names: [String: Set<String>] = [:]
    private var bundlePaths: [String: Set<String>] = [:]
    private var groups: [String: Set<String>] = [:]
    private var teams = Set<String>()
    private var folded = Set<String>()
    private(set) var issues: [FileScanIssue]
    var identifiers: Set<String> { Set(bundlePaths.keys) }
    var isEmpty: Bool { bundlePaths.isEmpty }
    var applicationPaths: Set<String> { Set(bundlePaths.values.joined()) }

    init(_ apps: [App] = [], issues: [FileScanIssue] = []) {
        self.issues = issues
        for app in apps {
            let id = app.identifier
            if !id.isEmpty { bundlePaths[id, default: []].insert(app.path) }
            for name in app.aliases {
                names[name, default: []].insert(id)
                let word = name.pearFormat()
                if word.count >= 5 { folded.insert(word) }
                if id.isEmpty {
                    let letters = word.filter(\.isLetter)
                    if letters.count >= 6 { folded.insert(letters) }
                }
            }
            if !id.pearFormat().isEmpty { folded.insert(id.pearFormat()) }
            for group in app.groups {
                groups[group, default: []].insert(id)
                if !group.pearFormat().isEmpty { folded.insert(group.pearFormat()) }
            }
            if let team = app.team, !team.isEmpty { teams.insert(team) }
        }
    }

    func locations(of identifier: String) -> Set<String> {
        bundlePaths[identifier.lowercased()] ?? []
    }

    func anotherCopy(of identifier: String, apartFrom path: String) -> Bool {
        bundlePaths[identifier.lowercased()]?.contains { $0 != ScanPath.key(path) } == true
    }

    /// For example, a name may be the exact identifier of a beta version.
    /// Prefer the more specific installed owner over a prefix match.
    func ownedElsewhere(_ name: String, by current: String) -> Bool {
        let value = name.lowercased()
        let id = current.lowercased()
        if value != id && bundlePaths[value] != nil { return true }
        if let claimants = names[value], !claimants.contains(id) { return true }
        if let claimants = groups[value], !claimants.contains(id) { return true }
        return false
    }

    /// Reverse matching is deliberately asymmetric. Evidence of an owner
    /// protects a candidate even if that evidence would not justify removal.
    func protects(_ name: String) -> Bool {
        let key = name.lowercased()
        if names[key] != nil || groups[key] != nil || bundlePaths[key] != nil { return true }
        if let prefix = key.split(separator: ".").first, teams.contains(String(prefix)) { return true }
        let normalized = key.pearFormat()
        return folded.contains(where: { normalized.contains($0) })
    }

    static func discover(in roots: [String], cancellation: Progress? = nil,
                         includeSigning: Bool = true, timeout: TimeInterval = 15) -> Self {
        let lock = NSLock()
        var apps = [App]()

        func inspect(_ app: URL, session: FileScanSession) {
            guard session.isActive else { return }
            session.reading(path: app.path)
            var bundle = app
            do {
                let wrapper = app.appendingPathComponent("Wrapper", isDirectory: true)
                if ScanPath.physicalType(wrapper) == S_IFDIR,
                   let wrapped = try FileManager.default.contentsOfDirectory(at: wrapper, includingPropertiesForKeys: nil)
                    .first(where: { $0.pathExtension.lowercased() == "app" && ScanPath.physicalType($0) == S_IFDIR }) {
                    bundle = wrapped
                }
                let info = try ScanPath.propertyList(bundle.appendingPathComponent("Contents/Info.plist", isDirectory: false))
                    ?? ScanPath.propertyList(bundle.appendingPathComponent("Info.plist", isDirectory: false))
                    ?? [:]
                let identifier = info["CFBundleIdentifier"] as? String ?? ""
                // Steam's shortcut bundles have no bundle identifier. Keep
                // their file names as protection, but never invent an ID.
                let shortcut = info["CFBundleExecutable"] as? String == "run.sh"
                    && info["CFBundleIconFile"] as? String == "shortcut.icns"
                guard shortcut || !identifier.pearFormat().isEmpty else {
                    session.recordFailure(path: app.path, error: CocoaError(.fileReadCorruptFile))
                    return
                }
                let keys = shortcut ? ["CFBundleName", "CFBundleDisplayName"] : ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"]
                let aliases = keys.compactMap { info[$0] as? String }
                let signature = includeSigning && !identifier.isEmpty ? AppSigningMetadata.read(bundle) : nil
                let groups = signature?.declaredGroups ?? []
                let item = App(identifier: identifier, path: app.path, names: aliases,
                               groups: groups, team: signature?.teamIdentifier)
                lock.withLock { if session.isActive { apps.append(item) } }
            } catch {
                session.recordFailure(path: app.path, error: error)
            }
        }

        var issues = ApplicationFolders.visit(roots, cancellation: cancellation, timeout: timeout, inspect: inspect)
        let snapshot = lock.withLock { apps }
        if !snapshot.contains(where: { !$0.identifier.isEmpty }), cancellation?.isCancelled != true {
            issues.append(FileScanIssue(path: "Applications", kind: .other,
                                        reason: String(localized: "No installed app identifiers could be verified.")))
        }
        return Self(snapshot, issues: issues)
    }
}

/// A second copy may arrive after the user reviews a list. Detect changes
/// even when all the selected data files have retained their original inodes.
struct AppReviewOwner: Hashable {
    let app: URL
    let identifier: String
    let identity: FileReviewIdentity
    let installed: Set<String>
    let shortcut: Bool
    let initialIssues: Set<String>

    init?(app: URL, identifier: String, index: InstalledAppIndex, shortcut: Bool = false) {
        guard let identity = FileReviewIdentity(app), identity.kind == S_IFDIR else { return nil }
        self.app = app
        self.identifier = identifier.lowercased()
        self.identity = identity
        self.shortcut = shortcut
        installed = index.locations(of: identifier)
        initialIssues = Set(index.issues.map(\.id))
    }

    func matches(_ index: InstalledAppIndex) -> Bool {
        guard FileReviewIdentity(app) == identity,
              index.locations(of: identifier) == installed,
              Set(index.issues.map(\.id)).isSubset(of: initialIssues) else { return false }
        do {
            let info = try ScanPath.propertyList(app.appendingPathComponent("Contents/Info.plist", isDirectory: false))
                ?? ScanPath.propertyList(app.appendingPathComponent("Info.plist", isDirectory: false))
            if shortcut { return info?["CFBundleExecutable"] as? String == "run.sh" }
            return (info?["CFBundleIdentifier"] as? String)?.lowercased() == identifier
        } catch {
            return false
        }
    }
}
