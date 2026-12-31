// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation
import AppKit

/// Immutable input for both the GUI and CLI. An orphan is always a review
/// candidate. Missing owners cannot be proved from a partial app inventory.
struct OrphanScan: Equatable {
    /// Empty NSWorkspace results can also mean that the caller cannot reach
    /// Launch Services. In that case we have no evidence that data is orphaned.
    struct Owners {
        let running: () -> Set<String>
        let registered: (String) -> Bool

        static let system = Owners(
            running: {
                let apps = NSWorkspace.shared.runningApplications
                guard apps.contains(where: { $0.processIdentifier != getpid() && $0.bundleIdentifier != nil })
                else { return [] }
                return Set(apps.compactMap(\.bundleIdentifier))
            },
            registered: { identifier in
                NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier).contains { url in
                    !ScanPath.isTrash(url.path) && FileManager.default.fileExists(atPath: url.path)
                }
            }
        )

        func verifiedRunning() -> Set<String>? {
            let ids = running()
            // Check both sources independently. The running list can remain
            // available while bundle registration queries return no results.
            guard !ids.isEmpty, ["com.apple.finder", "com.apple.TextEdit", "com.apple.Terminal"]
                .contains(where: registered) else { return nil }
            return ids
        }
    }

    struct Protection: Equatable {
        let id: String
        let words: [String]
        let paths: [String]
    }

    struct Result {
        let paths: [URL]
        let identities: [URL: FileReviewIdentity]
        let issues: [FileScanIssue]
        let cancelled: Bool

        var complete: Bool { !cancelled && issues.isEmpty }

        static var ownersUnavailable: Self {
            let issue = FileScanIssue(path: "Launch Services", kind: .other, reason: String(localized:
                "macOS could not verify running or registered apps. Retry in a logged-in desktop session."))
            return Self(paths: [], identities: [:], issues: [issue], cancelled: false)
        }

        var missingOwners: Bool { issues.contains { $0.path == "Launch Services" } }

        func confirms(_ targets: Set<URL>, reviewed: [URL: FileReviewIdentity]) -> Bool {
            complete && !targets.isEmpty && targets.allSatisfy { url in
                guard let expected = reviewed[url] else { return false }
                return identities[url] == expected
            }
        }
    }

    let appRoots: [String]
    let directories: [String]
    let componentDirectories: [String]
    let exclusions: [String]
    let ignoredWords: [String]
    let protections: [Protection]

    init(appRoots: [String], directories: [String], exclusions: [String] = [],
         ignoredWords: [String] = [], protections: [Protection] = [], componentDirectories: [String] = []) {
        self.appRoots = appRoots
        self.directories = directories
        self.componentDirectories = componentDirectories.sorted()
        self.exclusions = exclusions.sorted()
        self.ignoredWords = ignoredWords.filter { !$0.isEmpty }
        self.protections = protections
    }

    private static let storage: Set<String> = [
        "Application Scripts", "Application Support", "Containers", "Caches",
        "HTTPStorages", "Logs", "Preferences", "ByHost", "Saved Application State",
        "WebKit", AppDataName.recentDocuments
    ]

    func run(cancellation: Progress? = nil, timeout: TimeInterval = 15, owners: Owners = .system) -> Result {
        let start = ProcessInfo.processInfo.systemUptime
        let index = InstalledAppIndex.discover(in: appRoots, cancellation: cancellation, timeout: timeout)
        guard !index.isEmpty, index.issues.isEmpty, cancellation?.isCancelled != true else {
            return candidates(index: index, cancellation: cancellation)
        }
        func remaining() -> TimeInterval { max(0, timeout - (ProcessInfo.processInfo.systemUptime - start)) }
        guard let running = owners.verifiedRunning() else { return .ownersUnavailable }
        let components = InstalledComponentIndex.discover(
            apps: index.applicationPaths, directories: componentDirectories, running: running,
            cancellation: cancellation, timeout: remaining())
        if cancellation?.isCancelled == true { return Result(paths: [], identities: [:], issues: [], cancelled: true) }
        guard components.issues.isEmpty else {
            return Result(paths: [], identities: [:], issues: components.issues, cancelled: false)
        }
        let result = candidates(index: index, components: components, cancellation: cancellation,
                                timeout: remaining(), registered: owners.registered)
        guard !result.cancelled else { return result }
        // Discard candidates if the session disappeared during the walk.
        guard owners.verifiedRunning() != nil else { return .ownersUnavailable }
        return result
    }

    func candidates(index: InstalledAppIndex, components: InstalledComponentIndex = .init([]),
                    cancellation: Progress? = nil, timeout: TimeInterval = 15, registered: @escaping (String) -> Bool = { _ in false }) -> Result {
        let cancelled = Result(paths: [], identities: [:], issues: [], cancelled: true)
        guard cancellation?.isCancelled != true else { return cancelled }
        guard index.issues.isEmpty, !index.isEmpty else {
            let issues = index.issues.isEmpty
                ? [FileScanIssue(path: "Applications", kind: .other,
                                 reason: String(localized: "No installed app identifiers could be verified."))]
                : index.issues
            return Result(paths: [], identities: [:], issues: issues, cancelled: false)
        }
        let installed = Set(index.identifiers.map { $0.pearFormat() })
        let active = protections.filter { installed.contains($0.id) }
        let protected = ScanExclusions(exclusions + active.flatMap(\.paths) + appRoots)
        let ignore = ignoredWords + active.flatMap(\.words)
        // A launch service, system helper or plug-in may operate without any
        // corresponding .app. Don't infer that it is abandoned from its name.
        let roots = directories.filter { path in
            path.hasPrefix("/") && Self.storage.contains((path as NSString).lastPathComponent)
        }
        var identities: [URL: FileReviewIdentity] = [:]
        let lock = NSLock()
        var lookup: [String: Bool] = [:]
        func hasRegisteredOwner(_ name: String) -> Bool {
            var parts = name.split(separator: ".")
            while parts.count >= 2 {
                let key = parts.joined(separator: ".")
                let found = lock.withLock { lookup[key] } ?? registered(key)
                lock.withLock { lookup[key] = found }
                if found { return true }
                parts.removeLast()
            }
            return false
        }
        let issues = FileScanSession.collect(paths: roots, timeout: timeout, cancellation: cancellation) { path, session in
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            let parent = folder.lastPathComponent
            let shared = path.hasPrefix("/Library/") || path.hasPrefix("/Users/Shared/")
            ScanDirectory.read(folder, session: session) { entry in
                // A storage suffix can follow a legitimate ID ending in
                // .app. A directory ending in .app still requires a known
                // owner to distinguish it from a bundle.
                if entry.isDirectory && (entry.name.lowercased().hasSuffix(".app")
                    || ["Preferences", "ByHost", AppDataName.recentDocuments].contains(parent)) { return }
                guard let name = AppDataName.stem(entry.name, parent: parent, directory: entry.isDirectory),
                      AppDataName.plausibleIdentifier(name) else { return }
                let folded = name.pearFormat()
                guard !ignore.contains(where: folded.contains), !index.protects(name),
                      !index.protects(entry.name), !components.protects(name, sharedStorage: shared), session.isActive else { return }
                let url = folder.appendingPathComponent(entry.name, isDirectory: entry.isDirectory)
                guard !protected.excludes(url), !ScanPath.isTrash(url.path), !hasRegisteredOwner(name),
                      let identity = FileReviewIdentity(url),
                      identity.kind == (entry.isDirectory ? S_IFDIR : S_IFREG) else { return }
                if entry.isDirectory, !ScanPath.isStorageDirectory(url) { return }
                lock.withLock { if session.isActive { identities[url] = identity } }
            }
        }
        guard cancellation?.isCancelled != true else { return cancelled }
        let found = lock.withLock { identities }
        let paths = ScanPath.uniqueRoots(Array(found.keys))
        let selected = Set(paths)
        return Result(paths: paths, identities: found.filter { selected.contains($0.key) },
                      issues: issues, cancelled: false)
    }
}
