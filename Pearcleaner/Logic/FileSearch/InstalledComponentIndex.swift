// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// Helpers and app extensions are often absent from Launch Services. They
/// protect their data, but are never treated as standalone uninstall targets.
struct InstalledComponentIndex {
    private let identifiers: Set<String>
    private let parents: Set<String>
    let issues: [FileScanIssue]

    init(_ values: Set<String>, issues: [FileScanIssue] = []) {
        let ids = Set(values.map { $0.lowercased() }.filter { $0.contains(".") })
        var parents = Set<String>()
        for identifier in ids {
            var parts = identifier.split(separator: ".")
            while parts.count > 3 {
                parts.removeLast()
                parents.insert(parts.joined(separator: "."))
            }
        }
        self.identifiers = ids
        self.parents = parents
        self.issues = issues
    }

    func protects(_ name: String, sharedStorage: Bool = false) -> Bool {
        let key = name.lowercased()
        if parents.contains(key) { return true }
        // A machine-wide support folder may serve an installed driver with
        // a product suffix, such as org.vendor.utilitySSD.driver. This extra
        // precaution is deliberately limited to shared data.
        if sharedStorage, key.split(separator: ".").count >= 3,
           identifiers.contains(where: { $0.hasPrefix(key) }) { return true }
        var parts = key.split(separator: ".")
        while parts.count >= 2 {
            if identifiers.contains(parts.joined(separator: ".")) { return true }
            parts.removeLast()
        }
        return false
    }

    private static let embedded = [
        "Helpers", "PlugIns", "XPCServices", "Library/LoginItems", "Library/SystemExtensions",
        "Library/QuickLook", "Library/Spotlight", "Library/Services", "Library/LaunchServices",
        "Library/LaunchAgents", "Library/LaunchDaemons", "Extensions", "Frameworks"
    ]
    private static let bundleTypes: Set<String> = [
        "app", "appex", "xpc", "plugin", "systemextension", "qlgenerator", "mdimporter",
        "prefpane", "saver", "service", "component", "driver", "vst", "vst3", "clap", "bundle",
        "kext", "dext", "fs"
    ]

    /// Only a component bundle's own identifier is evidence for forward
    /// matching. A service filename or a running process can protect data
    /// from an orphan scan, but neither is enough to offer it for removal.
    static func declared(in app: URL, cancellation: Progress?, timeout: TimeInterval = 3)
        -> (identifiers: Set<String>, issues: [FileScanIssue]) {
        let result = discover(apps: [ScanPath.key(app.path)], directories: [], running: [],
                              cancellation: cancellation, timeout: timeout, bundlesOnly: true)
        let complete = result.issues.isEmpty && cancellation?.isCancelled != true
        return (complete ? result.identifiers : [], result.issues)
    }

    static func discover(apps: Set<String>, directories: [String], running: Set<String>,
                         cancellation: Progress?, timeout: TimeInterval, bundlesOnly: Bool = false) -> Self {
        let lock = NSLock()
        var identifiers = running
        let externalRoots = Set(directories.map(ScanPath.key))
        func add(_ name: String?) {
            guard let name, name.contains(".") else { return }
            _ = lock.withLock { identifiers.insert(name) }
        }
        func inspect(_ folder: URL, session: FileScanSession, depth: Int) {
            let service = ["LaunchAgents", "LaunchDaemons"].contains(folder.lastPathComponent)
            if service && bundlesOnly { return }
            let external = depth == 0 && externalRoots.contains(ScanPath.key(folder.path))
            ScanDirectory.read(folder, session: session, verifyInventory: true) { entry in
                guard session.isActive else { return }
                let item = folder.appendingPathComponent(entry.name, isDirectory: entry.isDirectory)
                do {
                    if service && !entry.isDirectory && item.pathExtension.lowercased() == "plist" {
                        add(item.deletingPathExtension().lastPathComponent)
                        add(try ScanPath.propertyList(item)?["Label"] as? String)
                        return
                    }
                    if folder.lastPathComponent == "PrivilegedHelperTools" {
                        add(entry.name)
                        return
                    }
                    guard entry.isDirectory else { return }
                    // macOS keeps an installed system extension below a UUID
                    // even when its containing app has been removed.
                    if external, folder.lastPathComponent == "SystemExtensions", UUID(uuidString: entry.name) != nil {
                        inspect(item, session: session, depth: depth + 1)
                        return
                    }
                    if item.pathExtension.lowercased() == "framework" && depth < 2 {
                        // Do not follow the usual Helpers -> Versions/Current link.
                        if external {
                            let metadata = item.appendingPathComponent("Resources/Info.plist", isDirectory: false)
                            if ScanPath.physicalType(metadata) == S_IFREG {
                                add(try ScanPath.propertyList(metadata)?["CFBundleIdentifier"] as? String)
                            }
                        }
                        let versions = item.appendingPathComponent("Versions", isDirectory: true)
                        ScanDirectory.read(versions, session: session, verifyInventory: true) { version in
                            guard version.isDirectory, version.name != "Current", session.isActive else { return }
                            let root = versions.appendingPathComponent(version.name, isDirectory: true)
                            if external {
                                let metadata = root.appendingPathComponent("Resources/Info.plist", isDirectory: false)
                                do { add(try ScanPath.propertyList(metadata)?["CFBundleIdentifier"] as? String) }
                                catch { session.recordFailure(path: metadata.path, error: error) }
                            }
                            inspect(root.appendingPathComponent("Helpers", isDirectory: true), session: session, depth: depth + 1)
                        }
                        return
                    }
                    guard bundleTypes.contains(item.pathExtension.lowercased()) else { return }
                    let plist = try ScanPath.propertyList(item.appendingPathComponent("Contents/Info.plist", isDirectory: false))
                        ?? ScanPath.propertyList(item.appendingPathComponent("Info.plist", isDirectory: false))
                    add(plist?["CFBundleIdentifier"] as? String)
                    if item.pathExtension.lowercased() == "app", depth < 2 {
                        inspectBundle(item, session: session, depth: depth + 1)
                    }
                } catch {
                    session.recordFailure(path: item.path, error: error)
                }
            }
        }
        func inspectBundle(_ app: URL, session: FileScanSession, depth: Int) {
            // The installed path can be the outer iOS wrapper. The inner
            // bundle and its extensions use flat Info.plist and PlugIns paths.
            if depth == 0 {
                let wrapper = app.appendingPathComponent("Wrapper", isDirectory: true)
                ScanDirectory.read(wrapper, session: session, verifyInventory: true) { entry in
                    guard entry.isDirectory, entry.name.lowercased().hasSuffix(".app"), session.isActive else { return }
                    let child = wrapper.appendingPathComponent(entry.name, isDirectory: true)
                    inspectBundle(child, session: session, depth: depth + 1)
                }
            }
            let contents = app.appendingPathComponent("Contents", isDirectory: true)
            let flat = ScanPath.physicalType(app.appendingPathComponent("Info.plist", isDirectory: false)) == S_IFREG
                && ScanPath.physicalType(contents) != S_IFDIR
            let base = flat ? app : contents
            for name in embedded {
                guard session.isActive else { return }
                inspect(base.appendingPathComponent(name, isDirectory: true), session: session, depth: depth)
            }
        }
        let issues = FileScanSession.collect(paths: directories + apps.sorted(), timeout: timeout,
                                             cancellation: cancellation) { path, session in
            let root = URL(fileURLWithPath: path, isDirectory: true)
            if apps.contains(path) { inspectBundle(root, session: session, depth: 0) }
            else { inspect(root, session: session, depth: 0) }
        }
        return Self(lock.withLock { identifiers }, issues: issues)
    }
}
