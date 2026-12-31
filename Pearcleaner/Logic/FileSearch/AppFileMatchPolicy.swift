// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// Only an exact application or storage identifier can become a default
/// selection. Other evidence is useful for discovery but requires a choice.
enum AppFileMatch: String, Equatable {
    case owned, name, shared, duplicate, linked, related, locked

    var explanation: String {
        switch self {
        case .owned: return ""
        case .locked: return String(localized: "Locked in Finder. Unlock and rescan to select this item.")
        case .name: return String(localized: "Name match only. Select individually.")
        case .shared: return String(localized: "Other apps may use this group. Select individually.")
        case .duplicate: return String(localized: "Another copy of this app may use these files. Select individually.")
        case .linked: return String(localized: "Manually linked file. Select individually.")
        case .related: return String(localized: "Ownership is uncertain. Select individually.")
        }
    }
}

/// One policy for directory listings and Spotlight. Search roots describe
/// where a match is meaningful. A name found inside a different app's data
/// neither identifies its parent nor authorizes a recursive move.
struct AppFileMatchPolicy {
    enum Depth { case strict, enhanced, deep }

    private enum Location {
        case storage(String), vendor(Set<String>), support, preferences, group
        case home, config, temporary, report, service, receipt, steam, manifest
    }

    let identifier: String
    let target: URL
    private static let reserved = Set([
        "application support", "application scripts", "containers", "group containers", "preferences",
        "byhost", "crashreporter", "diagnosticreports", "logs", "caches", "shared", "developer",
        "fileprovider", "jetbrains", "google", "adobe", "microsoft", "mozilla", "apple", "webkit",
        "helpers", "extensions", "frameworks", "sentrycrash", "mobile documents", "library", "macos"
    ])
    private let home: String
    private let names: Set<String>
    private let extraNames: [String: AppFileMatch]
    private let declared: Set<String>
    private let components: Set<String>
    private let depth: Depth
    private let team: String?
    private let gameID: String?
    private let index: InstalledAppIndex
    private let duplicate: Bool
    private let exclusions: ScanExclusions
    private var locations: [String: Location] = [:]
    private(set) var roots: [String] = []

    init(identifier: String, target: URL, names: [String], declared: [String] = [],
         components: Set<String> = [], team: String? = nil, depth: Depth = .strict, gameID: String? = nil,
         home: String = FileManager.default.homeDirectoryForCurrentUser.path,
         temporary: [String] = [], exclusions: [String] = [], index: InstalledAppIndex = .init()) {
        let id = identifier.lowercased()
        self.identifier = id
        self.target = target
        self.home = ScanPath.key(home)
        self.depth = depth
        self.team = team?.lowercased()
        self.gameID = gameID
        self.index = index
        self.duplicate = index.anotherCopy(of: id, apartFrom: target.path)
        self.exclusions = ScanExclusions(exclusions)
        self.declared = Set(declared.map { $0.lowercased() }.filter { !$0.isEmpty && !$0.contains("/") })
        // A declared plug-in can also be packaged with another edition of
        // this app. Only accept children of the exact selected identifier.
        if depth == .strict || !id.contains(".") || id == "com.no.bundleid" || !index.issues.isEmpty {
            self.components = []
        } else {
            self.components = Set(components.map { $0.lowercased() }.filter { value in
                guard value.count > id.count + 1,
                      value.hasPrefix(id + ".") || value.hasPrefix(id + "-"),
                      value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
                else { return false }
                var key = value
                while key.count > id.count {
                    if index.ownedElsewhere(key, by: id) { return false }
                    guard let dot = key.lastIndex(of: ".") else { break }
                    key = String(key[..<dot])
                }
                return true
            })
        }
        let appName = target.deletingPathExtension().lastPathComponent
        let automaticAliases: [String: [String]] = [
            "com.microsoft.vscode": ["Code", "VSCode"],
            "com.microsoft.vscodeinsiders": ["Code - Insiders", "VSCode-Insiders"],
            "com.microsoft.edgemac": ["Microsoft Edge"],
            "company.thebrowser.browser": ["Arc"],
            "us.zoom.xos": ["zoom.us", "zoom"],
            "com.electron.sdm": ["strongDM"]
        ]
        let aliases = names + [appName] + (automaticAliases[id] ?? [])
        self.names = Set(aliases.map { $0.lowercased() }.filter {
            !$0.isEmpty && !$0.contains("/") && $0 != "." && $0 != ".." && $0 != "electron"
        })

        // These aliases depend only on the chosen app. In particular, never run
        // a regular expression for every unrelated entry in a cache directory.
        var extras: [String: AppFileMatch] = [:]
        if depth != .strict {
            for alias in self.names where alias.count >= 4 {
                let unversioned = alias.replacingOccurrences(of: #"\s+\d+(\.\d+)*$"#, with: "", options: .regularExpression)
                if unversioned != alias, unversioned.count >= 4 { extras[unversioned] = .name }
                for suffix in [" helper", " updater", " logs"] where extras[alias + suffix] == nil {
                    extras[alias + suffix] = .related
                }
            }
        }
        self.extraNames = extras

        func add(_ path: String, _ location: Location) {
            let key = ScanPath.key(path)
            guard key.hasPrefix("/"), key != "/", locations[key] == nil else { return }
            roots.append(key)
            locations[key] = location
        }

        let library = self.home + "/Library"
        for base in [library, "/Library"] {
            add(base + "/Preferences", .preferences)
            add(base + "/Caches", .storage("Caches"))
            add(base + "/Application Support", .support)
            add(base + "/Logs", .storage("Logs"))
            add(base + "/Logs/DiagnosticReports", .report)
            add(base + "/Logs/DiagnosticReports/Retired", .report)
            add(base + "/Application Support/CrashReporter", .report)
            add(base + "/LaunchAgents", .service)
            add(base + "/Preferences/ByHost", .storage("ByHost"))
            // Only visit a product's own subdirectory of a shared vendor folder.
            let products: [String: (String, Set<String>)] = [
                "com.google.chrome": ("Google", ["chrome"]),
                "com.google.chrome.canary": ("Google", ["chrome canary"]),
                "com.google.chrome.beta": ("Google", ["chrome beta"]),
                "com.google.chrome.dev": ("Google", ["chrome dev"]),
                "com.brave.browser": ("BraveSoftware", ["brave-browser"]),
                "com.brave.browser.beta": ("BraveSoftware", ["brave-browser-beta"]),
                "com.brave.browser.nightly": ("BraveSoftware", ["brave-browser-nightly"])
            ]
            if let (vendor, products) = products[id] {
                for folder in ["Application Support", "Caches", "Logs"] {
                    add(base + "/" + folder + "/" + vendor, .vendor(products))
                }
            }
            if id.hasPrefix("com.jetbrains.") {
                for folder in ["Application Support", "Caches", "Logs"] {
                    add(base + "/" + folder + "/JetBrains", .vendor(self.names))
                }
            }
        }
        for folder in ["Application Scripts", "Containers", "HTTPStorages", "Saved Application State", "WebKit",
                       "Cookies", "Application Support/com.apple.sharedfilelist/" + AppDataName.recentDocuments,
                       "Caches/org.sparkle-project.Sparkle", "Caches/com.crashlytics", "Caches/com.segment.analytics",
                       "Caches/SentryCrash", "Caches/Rollbar", "Caches/Amplitude", "Caches/Realm", "Caches/Parse"] {
            add(library + "/" + folder, .storage((folder as NSString).lastPathComponent))
        }
        add(library + "/Group Containers", .group)
        add(self.home, .home)
        add(self.home + "/.config", .config)
        add(self.home + "/.cache", .config)
        add("/Users/Shared/Library/Application Support", .support)
        add("/Library/LaunchDaemons", .service)
        add("/Library/PrivilegedHelperTools", .service)
        add("/private/var/db/receipts", .receipt)
        for folder in temporary + ["/private/tmp"] { add(folder, .temporary) }
        if gameID != nil {
            add(library + "/Application Support/Steam/steamapps", .manifest)
            add(library + "/Application Support/Steam/steamapps/common", .steam)
        }
    }

    func eligible(_ path: URL) -> Bool {
        let key = ScanPath.key(path.path)
        guard path.isFileURL, !ScanPath.isTrash(key), !exclusions.excludes(path),
              key != "/", key != home, locations[key] == nil else { return false }
        if key == ScanPath.key(target.path) { return true }
        guard !path.pathComponents.dropLast().contains(where: { $0.lowercased().hasSuffix(".app") }),
              !ScanPath.isUnder(ScanPath.key(target.path), key) else { return false }
        if path.pathExtension.lowercased() == "app" {
            return path.lastPathComponent.lowercased() == identifier
                && locations[ScanPath.key(path.deletingLastPathComponent().path)] != nil
                && ScanPath.physicalType(path) == S_IFDIR && ScanPath.isDataDirectory(path)
        }
        return true
    }

    // A directory read already supplies its parent and entry type. Resolve
    // the rule once per root. Only build URLs for actual matches. Eligibility,
    // file identity and exclusions are still checked on the complete URL.
    func matcher(in root: URL) -> (ScanDirectory.Entry) -> AppFileMatch? {
        guard root.isFileURL, let location = locations[ScanPath.key(root.path)] else { return { _ in nil } }
        let folder = root.lastPathComponent
        return { entry in
            self.match(entry.name, directory: entry.isDirectory, folder: folder, location: location, metadata: false)
        }
    }

    // Spotlight passes individual URLs from potentially different locations.
    func match(_ url: URL, directory: Bool, metadata: Bool = false) -> AppFileMatch? {
        let root = url.deletingLastPathComponent()
        guard url.isFileURL, let location = locations[ScanPath.key(root.path)] else { return nil }
        return match(url.lastPathComponent, directory: directory, folder: root.lastPathComponent,
                     location: location, metadata: metadata)
    }

    private func match(_ filename: String, directory: Bool, folder: String, location: Location,
                       metadata: Bool) -> AppFileMatch? {
        let name = filename.lowercased()
        guard !name.isEmpty, name != ".ds_store", !name.hasSuffix(".app") || name == identifier else { return nil }
        let stem: String
        var evidence: AppFileMatch = .owned
        var allowNames = false
        switch location {
        case .group:
            guard directory, declared.contains(name) || name == identifier else { return nil }
            return .shared
        case .vendor(let products):
            guard directory else { return nil }
            if products.contains(name) { return .name }
            if identifier.hasPrefix("com.jetbrains."), products.contains(where: {
                $0.count > 3 && name.hasPrefix($0) && name.dropFirst($0.count).first?.isNumber == true
            }) { return .name }
            return nil
        case .home:
            guard directory, name.hasPrefix("."), !name.hasPrefix("..") else { return nil }
            stem = String(name.dropFirst())
            guard stem.count >= 3, !["git", "ssh", "config", "local", "cache", "trash", "aws", "gnupg", "npm"].contains(stem)
            else { return nil }
            allowNames = true
            evidence = .name
        case .config:
            guard directory else { return nil }
            stem = name
            allowNames = true
            evidence = .name
        case .temporary:
            for prefix in ["com.apple.webkit.gpu+", "com.apple.webkit.networking+", "com.apple.webkit.webcontent+"] {
                if directory && name == prefix + identifier && !identifier.isEmpty { return certainty(.owned) }
            }
            guard directory else { return nil }
            stem = name
        case .report:
            guard !directory, ["ips", "crash", "hang", "spin", "plist"].contains((name as NSString).pathExtension)
            else { return nil }
            let label = name.hasPrefix("excuserfault_") ? String(name.dropFirst("excuserfault_".count)) : name
            for prefix in names.union([identifier]) where prefix.count >= 3 {
                if label.hasPrefix(prefix + "-") || label.hasPrefix(prefix + "_") {
                    let suffix = label.dropFirst(prefix.count + 1)
                    if suffix.prefix(4).allSatisfy(\.isNumber) && suffix.count > 4 { return .name }
                }
            }
            return nil
        case .service:
            guard !directory else { return nil }
            if folder == "PrivilegedHelperTools" { stem = name }
            else if name.hasSuffix(".plist") { stem = String(name.dropLast(6)) }
            else { return nil }
            evidence = .related
        case .receipt:
            guard !directory, name.hasSuffix(".bom") || name.hasSuffix(".plist") else { return nil }
            stem = (name as NSString).deletingPathExtension
            evidence = .related
        case .steam:
            guard directory, names.contains(name) else { return nil }
            return .name
        case .manifest:
            guard let gameID, !directory, name == "appmanifest_\(gameID).acf" else { return nil }
            return .related
        case .support, .preferences, .storage:
            switch location {
            case .preferences where directory: return nil
            case .storage(let kind) where kind == AppDataName.recentDocuments && directory: return nil
            case .storage("ByHost") where directory: return nil
            default: break
            }
            guard let storageName = AppDataName.stem(name, parent: folder, directory: directory) else { return nil }
            stem = storageName
            allowNames = !["Containers", "Application Scripts", "ByHost", AppDataName.recentDocuments].contains(folder)
        }

        guard !stem.isEmpty, !Self.reserved.contains(stem), !index.ownedElsewhere(name, by: identifier),
              (name == stem || !index.ownedElsewhere(stem, by: identifier)) else { return nil }
        if stem == identifier, identifier.contains("."), identifier != "com.no.bundleid" {
            return certainty(evidence)
        }
        if declared.contains(stem) { return .shared }
        if components.contains(stem) {
            switch location {
            case .storage, .support, .preferences, .temporary: return .related
            default: break
            }
        }
        if allowNames && names.contains(stem) { return .name }

        // Admit a small set of app helper roles, not arbitrary variants
        // like "com.vendor.app.beta", "com.vendor.app2" or "AppHelperPro".
        if identifier.contains("."), stem.hasPrefix(identifier) {
            let suffix = String(stem.dropFirst(identifier.count))
            return [".helper", ".helper.renderer", ".helper.gpu", ".helper.plugin", "-gpu-helper",
                    ".loginhelper", ".updater", ".crashpad"].contains(suffix) ? .related : nil
        }

        guard allowNames, depth != .strict else { return nil }
        if let match = extraNames[stem] { return match }
        if depth == .deep {
            if let team, team.count >= 6, stem == team + "." + identifier { return .shared }
            if metadata && !directory && folder == "Logs" && !stem.contains(".") { return .related }
        }
        return nil
    }

    func verifiedContainer(_ owner: String) -> AppFileMatch? {
        guard !owner.isEmpty else { return nil }
        if owner.lowercased() == identifier { return certainty(.owned) }
        if declared.contains(owner.lowercased()) { return .shared }
        if components.contains(owner.lowercased()) { return .related }
        return nil
    }

    private func certainty(_ match: AppFileMatch) -> AppFileMatch {
        duplicate && match == .owned ? .duplicate : match
    }
}
