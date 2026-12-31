// Personal Pear Review additions. Run from scripts/check-macos27.sh.
import Foundation

enum ScanAccuracyTests {
    static func run(in work: URL) throws {
        let fm = FileManager.default
        let root = work.appendingPathComponent("Accuracy", isDirectory: true)
        @discardableResult
        func directory(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        @discardableResult
        func file(_ name: String, data: Data = Data()) throws -> URL {
            let url = root.appendingPathComponent(name, isDirectory: false)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            return url
        }
        @discardableResult
        func app(_ name: String, id: String) throws -> URL {
            let bundle = try directory("Applications/" + name + ".app")
            let info = ["CFBundleName": "Sprig", "CFBundleIdentifier": id, "CFBundleDisplayName": "青芽"]
            let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
            try file("Applications/" + name + ".app/Contents/Info.plist", data: plist)
            return bundle
        }
        // Exercise the real interrupted-read path in optimized and sanitizer runs.
        let ownerMetadata = try file("container/owner.plist", data: PropertyListSerialization.data(
            fromPropertyList: ["MCMMetadataIdentifier": "org.example.Known"], format: .binary, options: 0))
        var ownerReadCount = 0
        let verifiedContainerOwner = try ScanPath.containerOwner(at: ownerMetadata, isActive: { true }) { path in
            ownerReadCount += 1
            if ownerReadCount == 1 { throw POSIXError(.EINTR) }
            return try ScanPath.propertyList(path)
        }
        precondition(verifiedContainerOwner == "org.example.Known" && ownerReadCount == 2)
        let applications = try directory("Applications")
        let nested = try app("Tools/Seed", id: "org.acme.Seed")
        try app("Seed Beta", id: "org.acme.Seed.Beta")
        let appRoots = [applications.path, applications.path]
        let index = InstalledAppIndex.discover(in: appRoots, includeSigning: false)
        precondition(index.issues.isEmpty && index.identifiers == ["org.acme.seed", "org.acme.seed.beta"])
        precondition(index.protects("Seed") && index.protects("Sprig") && index.protects("青芽"))
        precondition(index.protects("org.ACME.Seed.helper") && index.ownedElsewhere("org.acme.seed.beta", by: "org.acme.seed"))
        precondition(!index.anotherCopy(of: "Org.acme.SEED", apartFrom: nested.path))
        let ownership = AppReviewOwner(app: nested, identifier: "org.acme.seed", index: index)
        precondition(ownership?.matches(index) == true)
        let duplicate = try app("Other", id: "org.acme.SEED")
        precondition(InstalledAppIndex.discover(in: appRoots).anotherCopy(of: "org.acme.seed", apartFrom: nested.path))
        precondition(ownership?.matches(InstalledAppIndex.discover(in: appRoots)) == false)
        try fm.removeItem(at: duplicate)
        precondition(ownership?.matches(InstalledAppIndex.discover(in: appRoots)) == true)
        let outside = try app("Tools/Mail", id: "org.acme.Mail")
        let uppercase = try directory("Applications/New.APP")
        try directory("Applications/New.APP/Contents/Helpers/Nested.app")
        let aliasFolder = root.appendingPathComponent("Applications/Shortcuts")
        try fm.createSymbolicLink(at: aliasFolder, withDestinationURL: applications)
        let paths = [applications.path, applications.path + "/", nested.deletingLastPathComponent().path, nested.path]
        let expectedApps = Set([nested, outside, uppercase, applications.appendingPathComponent("Seed Beta.app", isDirectory: true)]
            .map { ScanPath.key($0.path) })
        let listing = ApplicationFolders.list(in: paths, cancellation: nil)
        precondition(listing.issues.isEmpty && listing.apps.map { $0.path } == expectedApps.sorted())
        let filtered = ApplicationFolders.list(in: paths, cancellation: nil) { $0.lastPathComponent == "Mail.app" }
        precondition(filtered.apps.count == 3 && !filtered.apps.contains(where: { $0.lastPathComponent == "Mail.app" }))
        let unavailable = ApplicationFolders.list(in: paths + [root.path + "/disconnected"], cancellation: nil)
        precondition(unavailable.issues.count == 1 && unavailable.apps == listing.apps)
        let interrupted = Progress(totalUnitCount: -1)
        interrupted.cancel()
        precondition(ApplicationFolders.list(in: paths, cancellation: interrupted).apps.isEmpty)
        precondition(ApplicationFolders.list(in: [], cancellation: nil).apps.isEmpty)
        precondition(ApplicationFolders.list(in: ["/"], cancellation: nil).issues.count == 1)
        try fm.removeItem(at: uppercase)
        try fm.removeItem(at: aliasFolder)
        try fm.removeItem(at: outside)
        let package = try directory("Applications/Tablet.app")
        let inner = try directory("Applications/Tablet.app/Wrapper/Mobile.app")
        let iOSInfo = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "org.acme.mobile"], format: .binary, options: 0)
        try file("Applications/Tablet.app/Wrapper/Mobile.app/Info.plist", data: iOSInfo)
        let mobileShare = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "org.acme.mobile.Share"], format: .binary, options: 0)
        try file("Applications/Tablet.app/Wrapper/Mobile.app/PlugIns/Share.appex/Info.plist", data: mobileShare)
        let tablet = InstalledAppIndex.discover(in: appRoots, includeSigning: false)
        let target = AppBundleIdentity.target(for: inner, wrapped: true)
        precondition(tablet.issues.isEmpty && target == package)
        precondition(tablet.locations(of: "org.acme.mobile") == [ScanPath.key(package.path)])
        precondition(!tablet.anotherCopy(of: "org.acme.mobile", apartFrom: target.path))
        precondition(AppReviewOwner(app: inner, identifier: "org.acme.mobile", index: tablet)?.matches(tablet) == true)
        precondition(AppBundleIdentity.target(for: inner, wrapped: false) == inner)
        precondition(AppBundleIdentity.target(for: nested, wrapped: true) == nested)
        let wrappedComponents = InstalledComponentIndex.discover(apps: tablet.applicationPaths, directories: [],
                                                                   running: [], cancellation: nil, timeout: 5)
        precondition(wrappedComponents.issues.isEmpty && wrappedComponents.protects("org.acme.mobile.share"),
                     "Wrapped app extensions must protect their own data")
        let mobileIDs = InstalledComponentIndex.declared(in: inner, cancellation: nil)
        precondition(mobileIDs.issues.isEmpty && mobileIDs.identifiers == ["org.acme.mobile.share"])
        try fm.removeItem(at: package)
        print("PASS: overlapping app folders, sorted bundle boundaries, wrapped apps, links, missing roots and cancellation")
        let live = try directory("Library/Caches/org.acme.Seed")
        try directory("Library/Caches/org.acme.seed.Beta")
        try directory("Library/Caches/org.acme.seed.ShipIt")
        try directory("Library/Containers/" + UUID().uuidString)
        try directory("Library/Application Scripts/group.org.other.abandoned")
        try directory("Library/Caches/com.apple.system")
        try directory("Library/Application Support/Untitled")
        try directory("Library/Application Support/org.example.project/.git")
        let project = try directory("Library/Caches/org.example.project")
        precondition(ScanPath.isStorageDirectory(project))
        try directory("Library/Caches/org.example.project/.git")
        precondition(!ScanPath.isStorageDirectory(project))
        try directory("Library/Logs/org.example.arbitrary.app")
        try directory("Library/Caches/org.example.bundle.app/Contents")
        try directory("Library/Application Support/org.example.bundle/Contents")
        try file("Library/Application Support/org.example.bundle/Contents/Info.plist")
        try file("Library/LaunchAgents/org.example.unknown.plist")
        try file("Library/Preferences/org.acme.Seed.plist")
        try file("Library/Preferences/org.other.Old.plist.backup")
        try file("Library/Preferences/ByHost/org.other.Old.wrong.plist")
        try file("Library/Preferences/org.hidden.Linked.plist")
        try file("Library/Preferences/com.another.Broken.plist")
        try directory("Library/Caches/com.special.groupname")
        let preserve = try directory("Library/Caches/org.gone.Old-Tool")
        let excluded = try directory("Library/Caches/org.gone.OldTool")
        try fm.createSymbolicLink(at: root.appendingPathComponent("Library/Caches/org.other.Link"), withDestinationURL: live)
        let cache = try directory("Library/Caches/org.other.Legacy")
        let prefs = try file("Library/Preferences/org.other.Legacy.plist")
        let state = try directory("Library/Saved Application State/org.other.Legacy.savedState")
        let byHost = try file("Library/Preferences/ByHost/org.other.Legacy.\(UUID().uuidString).plist")
        let recent = try file("Library/\(AppDataName.recentDocuments)/org.other.Legacy.sfl4")
        let cookies = try file("Library/HTTPStorages/org.other.Legacy.binarycookies")
        let expected = Set([cache, prefs, state, byHost, recent, cookies, preserve])
        let roots = try ["Preferences", "Preferences/ByHost", "Application Support", "Application Scripts",
                         "LaunchAgents", "Saved Application State", "Caches", "Containers", "HTTPStorages",
                         AppDataName.recentDocuments, "Caches"].map { try directory("Library/" + $0).path }
        let linked = root.appendingPathComponent("Library/Preferences/org.hidden.Linked.plist")
        let scan = OrphanScan(appRoots: appRoots, directories: roots,
                              exclusions: [excluded.appendingPathComponent("important").path, linked.path, "broken"],
                              protections: [.init(id: "orgacmeseed", words: ["specialgroupname"], paths: [])])
        let suffixed = try file("Library/Preferences/org.retired.utility.app.plist")
        let suffixedOwner = InstalledAppIndex([.init(identifier: "org.retired.utility.app",
                                                       path: "/Example.app", names: ["Example"])])
        precondition(scan.candidates(index: index).paths.contains(suffixed))
        precondition(!scan.candidates(index: suffixedOwner).paths.contains(suffixed))
        try fm.removeItem(at: suffixed)
        // Isolate synthetic owners from any Mac running the test.
        let running = { Set(["com.apple.finder"]) }
        let registry: (String) -> Bool = { $0 == "com.apple.finder" }
        let owners = OrphanScan.Owners(running: running, registered: registry)
        let first = scan.run(owners: owners)
        precondition(first.complete && Set(first.paths) == expected && first.identities.count == expected.count,
                     "Unexpected orphan candidates: \(Set(first.paths).symmetricDifference(expected)), \(first.issues)")
        precondition(first.paths == scan.run(owners: owners).paths)
        precondition(first.confirms(expected, reviewed: first.identities))
        precondition(!first.confirms([live], reviewed: first.identities))
        let missingProcesses = scan.run(owners: .init(running: { [] }, registered: registry))
        let missingRegistry = scan.run(owners: .init(running: running, registered: { _ in false }))
        var reads = 0
        let lostSession = scan.run(owners: .init(running: {
            reads += 1
            return reads == 1 ? running() : []
        }, registered: registry))
        for result in [missingProcesses, missingRegistry, lostSession] {
            precondition(!result.complete && result.missingOwners && !result.cancelled)
            precondition(result.paths.isEmpty && result.identities.isEmpty)
            precondition(!result.confirms(expected, reviewed: first.identities))
        }
        let stale = OrphanScan.Result(paths: first.paths, identities: first.identities,
                                      issues: missingRegistry.issues, cancelled: false)
        precondition(!stale.confirms(expected, reviewed: first.identities))
        let registeredOwner = scan.run(owners: .init(running: running, registered: {
            registry($0) || $0 == "org.other.legacy"
        }))
        precondition(registeredOwner.complete && registeredOwner.paths == [preserve])
        print("PASS: missing running apps, unavailable registrations, lost session, incomplete confirmation and live registered owners")
        let external = scan.candidates(index: index) { $0 == "org.other.legacy" }
        precondition(external.complete && external.paths == [preserve])
        let externalHelper = try directory("Library/Containers/org.external.suite.Extension")
        let activeHelper = scan.candidates(index: index) { $0 == "org.external.suite" }
        precondition(activeHelper.complete && !activeHelper.paths.contains(externalHelper))
        try fm.removeItem(at: externalHelper)
        let unknown = scan.candidates(index: InstalledAppIndex())
        precondition(!unknown.complete && unknown.paths.isEmpty)
        let shared = InstalledAppIndex([.init(identifier: "org.independent.app", path: "/Other.app",
                                             names: ["Other"], groups: ["org.other.Legacy"], team: "FY12345678")])
        precondition(shared.protects("FY12345678.shared.app"))
        precondition(!scan.candidates(index: shared).paths.contains(prefs))
        let disconnected = OrphanScan(appRoots: appRoots + [root.path + "/offline"], directories: roots).run(owners: owners)
        precondition(!disconnected.complete && disconnected.paths.isEmpty && !disconnected.issues.isEmpty)
        let corrupt = try file("Applications/Partial.app/Contents/Info.plist", data: Data([1, 2, 3]))
        let incomplete = scan.run(owners: owners)
        precondition(!incomplete.complete && incomplete.paths.isEmpty)
        try fm.removeItem(at: corrupt.deletingLastPathComponent().deletingLastPathComponent())
        let cancelled = Progress(totalUnitCount: -1)
        cancelled.cancel()
        let stopped = scan.run(cancellation: cancelled, owners: owners)
        precondition(stopped.cancelled && !stopped.complete && stopped.paths.isEmpty)
        // Components with unrelated IDs don't necessarily register as apps.
        let hidden = try app("Tools/Seed.app/Contents/Helpers/Background", id: "org.other.Legacy")
        let pluginInfo = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "org.gone.Old-Tool.extension"], format: .binary, options: 0)
        let module = try file("Applications/Seed Beta.app/Contents/PlugIns/Extension.appex/Contents/Info.plist", data: pluginInfo)
        let localFolder = "Applications/Tools/Seed.app/Contents/"
        let sharePlist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "org.acme.Seed.widget"], format: .binary, options: 0)
        let serviceLabel = try PropertyListSerialization.data(
            fromPropertyList: ["Label": "org.acme.Seed.daemon"], format: .binary, options: 0)
        let share = try file(localFolder + "PlugIns/Share.appex/Contents/Info.plist", data: sharePlist)
        try file(localFolder + "Library/LaunchDaemons/org.acme.Seed.service.plist", data: serviceLabel)
        let link = root.appendingPathComponent(localFolder + "PlugIns/Link.appex")
        try fm.createSymbolicLink(at: link, withDestinationURL: module.deletingLastPathComponent().deletingLastPathComponent())
        let embedded = InstalledComponentIndex.declared(in: nested, cancellation: nil)
        precondition(embedded.issues.isEmpty && embedded.identifiers == ["org.other.legacy", "org.acme.seed.widget"])
        precondition(InstalledComponentIndex.declared(in: nested, cancellation: cancelled).identifiers.isEmpty)
        try Data([1]).write(to: share)
        let broken = InstalledComponentIndex.declared(in: nested, cancellation: nil)
        precondition(broken.identifiers.isEmpty && !broken.issues.isEmpty)
        try sharePlist.write(to: share)
        let registered = scan.run(owners: owners)
        precondition(registered.complete && registered.paths.isEmpty && !registered.confirms(expected, reviewed: first.identities))
        try fm.removeItem(at: hidden)
        try fm.removeItem(at: module)
        let serviceDirectory = try directory("Library/LaunchDaemons")
        let service = try PropertyListSerialization.data(
            fromPropertyList: ["Label": "org.other.legacy.3034b3"], format: .binary, options: 0)
        try file("Library/LaunchDaemons/unrelated.plist", data: service)
        let protected = OrphanScan(appRoots: appRoots, directories: roots, exclusions: scan.exclusions,
                                   protections: scan.protections, componentDirectories: [serviceDirectory.path]).run(owners: owners)
        precondition(protected.complete && protected.paths == [preserve])
        let components = InstalledComponentIndex(["org.sample.service.123", "org.other.widget"])
        precondition(components.protects("org.Sample.Service") && components.protects("org.other.widget.cache"))
        precondition(!components.protects("org.sample.service.beta") && !components.protects("org.other.widgetPro"))
        let uuid = UUID().uuidString
        for (path, identifier) in [
            ("SystemExtensions/\(uuid)/Network.systemextension/Contents", "org.other.legacy.network"),
            ("SystemExtensions/\(uuid)/USB.dext/Contents", "org.driver.usb"),
            ("Extensions/Disk.kext/Contents", "org.vendor.utilitySSD.driver"),
            ("Frameworks/Scan.framework/Versions/A/Resources", "org.example.framework"),
            ("Frameworks/Flat.framework/Resources", "org.example.flat"),
            ("SystemExtensions/ignored/Other.systemextension/Contents", "org.example.ignored")
        ] {
            let bytes = try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": identifier], format: .binary, options: 0)
            try file("Library/" + path + "/Info.plist", data: bytes)
        }
        let extraRoots = try ["SystemExtensions", "Extensions", "Frameworks"].map { try directory("Library/" + $0).path }
        let system = InstalledComponentIndex.discover(apps: [], directories: extraRoots, running: [],
                                                      cancellation: nil, timeout: 5)
        precondition(system.issues.isEmpty && system.protects("org.other.Legacy") && system.protects("org.driver.usb"))
        precondition(system.protects("org.example.framework") && system.protects("org.example.flat"))
        precondition(!system.protects("org.example.ignored") && !system.protects("org.vendor.utility"))
        precondition(system.protects("org.vendor.utility", sharedStorage: true))
        precondition(!system.protects("org.vendor.another", sharedStorage: true))
        let withDriver = OrphanScan(appRoots: appRoots, directories: roots, exclusions: scan.exclusions,
                                    protections: scan.protections, componentDirectories: extraRoots).run(owners: owners)
        precondition(withDriver.complete && withDriver.paths == [preserve])
        precondition(!withDriver.confirms([prefs], reviewed: first.identities))
        let restored = try app("Reinstalled", id: "org.other.Legacy")
        let rescan = scan.run(owners: owners)
        precondition(rescan.complete && rescan.paths == [preserve] && !rescan.confirms([prefs], reviewed: first.identities))
        try fm.removeItem(at: restored)
        try fm.moveItem(at: prefs, to: root.appendingPathComponent("old.plist"))
        try file("Library/Preferences/org.other.Legacy.plist")
        let replaced = scan.run(owners: owners)
        precondition(replaced.complete && !replaced.confirms([prefs], reviewed: first.identities))
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: cache.deletingLastPathComponent())
        precondition(FileReviewIdentity(alias) == nil && FileReviewIdentity(alias.appendingPathComponent("org.other.Legacy")) == nil)
        precondition(ScanPath.uniqueRoots([excluded, preserve, preserve.appendingPathComponent("file"), preserve]).count == 2)
        precondition(ScanPath.uniqueRoots([applications, nested], target: nested) == [nested])
        precondition(ScanPath.key("/var/folders/x/") == "/private/var/folders/x")
        precondition(!ScanExclusions(["a-b"]).excludes(URL(fileURLWithPath: "/tmp/a/x")))
        precondition(ScanExclusions(["/var/data"]).excludes(URL(fileURLWithPath: "/private/var/data/a")))
        precondition(!ScanExclusions(["/var/data"]).excludes(URL(fileURLWithPath: "/private/var/database")))
        precondition(!FileReviewSelection.canSelect(root.appendingPathComponent(".Trashes/501/old")))
        precondition(FileReviewSelection.canSelect(root.appendingPathComponent("org.other.TrashKeeper")))
        try app("Tools/Seed", id: "org.acme.replacement")
        precondition(ownership?.matches(index) == false, "A replaced Info.plist must invalidate the old review")
        try preferences(in: root)
        try forward(in: root)
        print("PASS: orphan positives, live owners, groups, links, exclusions, aliases, incomplete scans, cancellation, reinstall and replacement")
    }

    /// Exercise the existing UserDefaults keys without touching any preferences domain.
    private final class MemoryDefaults: UserDefaults {
        var values: [String: Any] = [:]
        var writes = 0
        override func object(forKey key: String) -> Any? { values[key] }
        override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
        override func data(forKey key: String) -> Data? { values[key] as? Data }
        override func set(_ value: Any?, forKey key: String) { values[key] = value; writes += 1 }
    }

    private static func preferences(in directory: URL) throws {
        let root = URL(fileURLWithPath: ScanPath.key(directory.path), isDirectory: true)
        let store = MemoryDefaults()
        let locked = "settings.folders.defaultPathsLocked"
        let key = "settings.folders.apps"
        let linksKey = "settings.general.zombie.associations"
        let custom = root.appendingPathComponent("Custom").path
        store.values[key] = [custom, custom + "/"]
        let original = FolderSettingsManager(settings: store)
        precondition(original.folderPaths == [custom] + original.defaultPaths && store.writes == 0)
        original.removePath("/Applications")
        precondition(original.folderPaths.contains("/Applications") && store.writes == 0)
        store.values[locked] = false
        let one = FolderSettingsManager(settings: store)
        precondition(one.folderPaths == [custom] && store.writes == 0)
        one.removePath(custom)
        let empty = FolderSettingsManager(settings: store)
        precondition(empty.folderPaths.isEmpty)
        empty.addPath(custom)
        let restored = FolderSettingsManager(settings: store)
        precondition(restored.folderPaths == [custom])
        store.values[locked] = true
        restored.restoreDefaultPaths()
        precondition(restored.folderPaths == [custom] + restored.defaultPaths)
        let start = store.writes
        restored.addPathsZ(["", "   ", " Beta-only ", "Beta-only", "~/Library/Caches/Seed", custom + "/"])
        let expanded = NSHomeDirectory() + "/Library/Caches/Seed"
        precondition(store.writes == start + 1 && restored.fileFolderPathsZ == ["Beta-only", expanded, custom])
        restored.addPathApps("Beta-only")
        restored.removePathZ("Beta-only")
        restored.addPathZ("Beta-only")
        restored.addPathApps("~/Library/Caches/Seed")
        restored.addPathZ("~/Library/Caches/Seed")
        restored.addPathsZ(["/var/folders/testing", "/private/var/folders/testing/"])
        precondition(restored.fileFolderPathsZ.filter { $0.hasSuffix("/folders/testing") }.count == 1)
        restored.removePathZ("/var/folders/testing")
        let next = FolderSettingsManager(settings: store)
        precondition(next.fileFolderPathsApps == ["Beta-only", expanded] && next.fileFolderPathsZ.last == "Beta-only")
        let excluded = ScanExclusions(next.fileFolderPathsZ)
        precondition(excluded.excludes(root.appendingPathComponent("beta_ONLY.plist")))
        precondition(excluded.excludes(URL(fileURLWithPath: expanded + "/db")))
        next.removePathApps("~/Library/Caches/Seed")
        precondition(next.fileFolderPathsApps == ["Beta-only"])

        // An absent folder has no directory hint. Match by path even if
        // Foundation inferred a different one before the volume went offline.
        let first = root.appendingPathComponent("Offline/Seed.app", isDirectory: true)
        let second = root.appendingPathComponent("Offline/Other.app", isDirectory: true)
        let file = root.appendingPathComponent("Offline/Support", isDirectory: true)
        let flat = URL(fileURLWithPath: file.path, isDirectory: false)
        let flatApp = URL(fileURLWithPath: first.path, isDirectory: false)
        store.values[linksKey] = try JSONEncoder().encode([first.path + "/": [file.path, file.path + "/"]])
        let storage = ZombieFileStorage(settings: store)
        precondition(storage.isAssociated(flat, with: flatApp) && storage.getAssociatedFiles(for: first).count == 1)
        let before = store.writes
        let paths = (0..<100).map { root.appendingPathComponent("Batch/\($0)", isDirectory: false) }
        storage.addAssociations(appPath: second, files: [file, flat] + paths)
        storage.addAssociations(appPath: second, files: paths)
        precondition(store.writes == before + 1 && storage.owners(of: file.path).count == 2)
        storage.removeAssociation(appPath: first, zombieFilePath: flat)
        let reloaded = ZombieFileStorage(settings: store)
        precondition(reloaded.owners(of: file.path) == [second.path] && reloaded.linkedPaths.count == 101)
        precondition(!reloaded.isAssociated(file, with: first) && reloaded.isAssociated(flat, with: second))
        reloaded.removeAssociation(appPath: second, zombieFilePath: file)
        precondition(reloaded.owners(of: file.path).isEmpty && reloaded.getAssociatedFiles(for: second) == paths)
        print("PASS: custom and empty scan folders, locked defaults, mixed exclusions, batch edits and offline associations")
    }

    private static func forward(in root: URL) throws {
        let id = "org.acme.seed"
        let bundle = root.appendingPathComponent("Applications/Seed.app", isDirectory: true)
        let cache = root.appendingPathComponent("Library/Caches", isDirectory: true)
        let app = InstalledAppIndex.App(identifier: id, path: bundle.path, names: ["Seed", "青芽"])
        let beta = InstalledAppIndex.App(identifier: id + ".beta", path: "/Seed Beta.app", names: ["Seed Beta"])
        let helper = InstalledAppIndex.App(identifier: id + ".helper", path: "/Helper.app", names: ["Helper"])
        let exclusion = cache.appendingPathComponent(id, isDirectory: true).appendingPathComponent("Never touch")
        func policy(_ depth: AppFileMatchPolicy.Depth = .strict, apps: [InstalledAppIndex.App]? = nil,
                    excluding: [String] = []) -> AppFileMatchPolicy {
            AppFileMatchPolicy(identifier: id, target: bundle, names: ["Seed", "青芽", "Pine 3"],
                               declared: ["group.org.acme.Seed", "TEAM123456.product"],
                               components: [id + ".Widget", id + "-Share", id + ".beta", id + ".beta.widget",
                                            id + "2.widget", "org.other.widget"], team: "TEAM123456",
                               depth: depth, home: root.path, temporary: [root.path + "/T", ""],
                               exclusions: excluding, index: .init(apps ?? [app, beta]))
        }
        let metadata = AppSigningMetadata(entitlements: [
            "com.apple.security.application-groups": ["group.org.acme.Seed", "", "org.*", "/Users/Shared"],
            "com.apple.developer.icloud-container-identifiers": ["iCloud.org.acme.Seed"],
            "com.apple.security.temporary-exception.files.home-relative-path.read-write": ["CrashReporter"]
        ], teamIdentifier: nil)
        precondition(metadata.declaredGroups == ["group.org.acme.Seed", "iCloud.org.acme.Seed"])
        let strict = policy()
        func check(_ path: String, _ expected: AppFileMatch?, directory: Bool = true,
                   using policy: AppFileMatchPolicy? = nil, metadata: Bool = false) {
            let url = root.appendingPathComponent(path, isDirectory: directory)
            let actual = (policy ?? strict).match(url, directory: directory, metadata: metadata)
            if !metadata {
                let matcher = (policy ?? strict).matcher(in: url.deletingLastPathComponent())
                precondition(matcher(.init(name: url.lastPathComponent, isDirectory: directory)) == actual,
                             "Directory and URL classification differ for \(path)")
            }
            precondition(actual == expected, "Unexpected match for \(path): \(String(describing: actual))")
        }
        let tricky = ["Pine", "Pine 3 helper", "seed updater", "Seed Logs", "Seed", "SEED", "青芽",
                      "a%2fSeed", "Seed#", "Seed?", ".Seed", "Seed.app", "Seed.ips", "Seed-2025-a.IPs",
                      "org.acme.seed.helper", "org.acme.seed.beta", "org.acme.seed.ShipIt", "org.acme.seed.plist",
                      "org.acme.seed.widget", "TEAM123456.product", "org.acme.seed.db", "org.acme.seed.helper.plugin"]
        for depth in [AppFileMatchPolicy.Depth.strict, .enhanced, .deep] {
            let p = policy(depth)
            for root in p.roots {
                let parent = URL(fileURLWithPath: root, isDirectory: true)
                let classify = p.matcher(in: parent)
                for name in tricky {
                    for directory in [true, false] {
                        let url = parent.appendingPathComponent(name, isDirectory: directory)
                        precondition(classify(.init(name: name, isDirectory: directory)) == p.match(url, directory: directory))
                    }
                }
            }
        }
        precondition(strict.matcher(in: root.appendingPathComponent("Documents"))(.init(name: id, isDirectory: true)) == nil)
        check("Library/Caches/org.acme.Seed", .owned)
        check("Library/Caches/org.acme.Seed.ShipIt", .owned)
        check("Library/Preferences/ORG.acme.SEED.plist", .owned, directory: false)
        check("Library/Preferences/ByHost/\(id).\(UUID().uuidString).plist", .owned, directory: false)
        check("Library/Saved Application State/org.acme.Seed.savedState", .owned)
        check("Library/HTTPStorages/org.acme.Seed.binarycookies", .owned, directory: false)
        check("Library/Application Support/com.apple.sharedfilelist/\(AppDataName.recentDocuments)/\(id).sfl4", .owned, directory: false)
        check("Library/Containers/org.acme.Seed", .owned)
        check("Library/Application Support/Seed", .name)
        check("Library/Application Support/青芽", .name)
        check("Library/Group Containers/group.org.acme.Seed", .shared)
        check("Library/Application Scripts/TEAM123456.product", .shared)
        check("Library/Caches/org.acme.seed.helper", .related)
        check("Library/Caches/org.acme.seed.helper", nil, using: policy(apps: [app, beta, helper]))
        check("Library/Caches/org.acme.seed.widget", nil)
        check("Library/Caches/org.acme.seed.widget", .related, using: policy(.enhanced))
        check("Library/Preferences/ORG.acme.SEED.widget.plist", .related, directory: false, using: policy(.deep))
        check("T/org.acme.Seed-Share", .related, using: policy(.enhanced))
        check("Library/Caches/org.acme.seed.WidgetPro", nil, using: policy(.enhanced))
        check("Library/Caches/org.acme.seed.beta", nil, using: policy(.enhanced))
        check("Library/Caches/org.acme.seed.beta.Widget", nil, using: policy(.enhanced))
        check("Library/Caches/org.acme.seed2.widget", nil, using: policy(.deep))
        check("Library/Caches/org.other.widget", nil, using: policy(.enhanced))
        check("Library/LaunchAgents/org.acme.seed.widget.plist", nil, directory: false, using: policy(.deep))
        precondition(strict.verifiedContainer("org.acme.seed.widget") == nil)
        precondition(policy(.enhanced).verifiedContainer("org.ACME.Seed.widget") == .related)
        precondition(policy(.deep).verifiedContainer("org.acme.seed.beta") == nil)
        check("Library/Logs/DiagnosticReports/Seed-2026-12-15.ips", .name, directory: false)
        check("T/com.apple.WebKit.Networking+org.acme.Seed", .owned)
        check("Library/LaunchAgents/org.acme.Seed.plist", .related, directory: false)
        check("Library/Application Support/Pine", nil)
        check("Library/Application Support/Pine", .name, using: policy(.enhanced))
        check("Library/Logs/recent.log", .related, directory: false, using: policy(.deep), metadata: true)
        check("Library/Logs/recent.log", nil, directory: false, using: policy(.deep))
        precondition(strict.verifiedContainer("org.acme.SEED") == .owned)
        precondition(strict.verifiedContainer("org.acme.Seed.Insiders") == nil)
        precondition(strict.verifiedContainer("group.org.acme.Seed") == .shared)
        precondition(strict.eligible(bundle) && !strict.eligible(cache) && !strict.eligible(bundle.deletingLastPathComponent()))
        precondition(!strict.eligible(root.appendingPathComponent("Applications/Seed Copy.app")))
        precondition(!policy(excluding: [exclusion.path]).eligible(cache.appendingPathComponent(id)))
        precondition(!strict.roots.contains("") && !strict.roots.contains("/") && Set(strict.roots).count == strict.roots.count)
        let duplicate = InstalledAppIndex.App(identifier: id, path: "/Copy.app", names: ["Copy"])
        check("Library/Preferences/org.acme.Seed.plist", .duplicate, directory: false, using: policy(apps: [app, duplicate]))
        for depth in [AppFileMatchPolicy.Depth.strict, .enhanced, .deep] {
            let mode = policy(depth)
            for path in ["Documents/Seed", "Desktop/Seed", "Downloads/Seed", "Applications/Seed.app",
                         "Library/Application Support/Seed.app", "Library/Application Support/Seed Beta",
                         "Library/Application Support/Another/Seed", "Library/Application Support/org.acme.Seed.beta",
                         "Library/Application Support/Chrome/Default/Seed", "Library/Caches/org.acme.SeedSomething",
                         "Library/Caches/org.acme.seed-beta", "Library/Caches/org.acme.Seed.beta",
                         "Library/Caches/org-acme-seed", "Library/Containers/Seed", "Library/Group Containers/org.acme.SeedMore",
                         "Library/Preferences/ByHost", "Library/Logs/DiagnosticReports", "Library/Application Support/CrashReporter",
                         "Library/Containers/org.acme.Seed.beta/Data/Seed", ".ssh", ".git", ".config", "Library/Developer/Xcode"] {
                check(path, nil, using: mode, metadata: true)
            }
            for path in ["bin/Seed.py", "Library/Caches/Seed.png", "Library/Preferences/org.acme.seed.beta.plist",
                         "Library/Preferences/org.acme.seed.plist.bak", "Library/Preferences/other.org.acme.seed.plist",
                         "Library/Application Support/other/icon_cache/org.acme.seed.png", "Library/Logs/org.else.Seed.log",
                         "Library/Preferences/ByHost/org.acme.seed.not-a-uuid.plist",
                         "Library/Caches/Seed.app/Contents/Info.plist", "Documents/Seed.log"] {
                check(path, nil, directory: false, using: mode, metadata: true)
            }
        }
        let suffix = AppFileMatchPolicy(identifier: "local.example.app", target: bundle, names: ["Example"], home: root.path)
        let data = cache.appendingPathComponent("local.example.app", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        check("Library/Caches/local.example.app", .owned, using: suffix)
        precondition(suffix.eligible(data))
        try FileManager.default.createDirectory(at: data.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        precondition(!suffix.eligible(data) && !suffix.eligible(data.appendingPathComponent("local.example.app")))
        precondition(!suffix.eligible(bundle.deletingLastPathComponent().appendingPathComponent("local.example.app")))
        let utility = AppFileMatchPolicy(identifier: id, target: bundle, names: ["CrashReporter", "Google", "JetBrains"],
                                         declared: ["CrashReporter"], home: root.path)
        check("Library/Logs/CrashReporter", nil, using: utility)
        check("Library/Application Support/Google", nil, using: utility)
        check("Library/Caches/JetBrains", nil, using: utility)
        let chrome = AppFileMatchPolicy(identifier: "com.google.Chrome", target: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
                                        names: ["Google Chrome"], home: root.path)
        check("Library/Application Support/Google/Chrome", .name, using: chrome)
        for path in ["Library/Application Support/Google", "Library/Application Support/Google/Chrome Canary",
                     "Library/Application Support/Google/Drive", "Library/Application Support/com.google.Chrome.beta",
                     "Library/Caches/com.google.Keystone", "Library/Preferences/ByHost"] {
            check(path, nil, using: chrome)
        }
        let code = AppFileMatchPolicy(identifier: "com.microsoft.VSCode", target: URL(fileURLWithPath: "/Applications/Visual Studio Code.app"),
                                      names: ["Visual Studio Code"], home: root.path)
        check("Library/Application Support/Code", .name, using: code)
        check(".vscode", .name, using: code)
        check("Library/Application Support/Code - Insiders", nil, using: code)
        check("Library/Application Support/Cursor/Code", nil, using: code)
        let steam = AppFileMatchPolicy(identifier: "steam.123", target: bundle, names: ["Seed"], gameID: "123", home: root.path)
        check("Library/Application Support/Steam/steamapps/appmanifest_123.acf", .related, directory: false, using: steam)
        check("Library/Application Support/Steam/steamapps/appmanifest_1234.acf", nil, directory: false, using: steam)
        print("PASS: strict, enhanced and deep ownership, manual-only matches, helpers, vendor products, containers, Steam and personal data")
    }
}
