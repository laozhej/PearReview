// Adapted for the personal Pear Review build on 2026-12-15.
// Folder and association settings originally by Alin Lupascu in Folders.swift and AppState.swift.
import Combine
import Foundation

/// Keep the same keys and on-disk formats. Reading a configuration, including
/// from the CLI, must never write defaults back over a user's chosen scope.
final class FolderSettingsManager: ObservableObject {
    static let shared = FolderSettingsManager()

    @Published private(set) var folderPaths: [String]
    @Published private(set) var fileFolderPathsZ: [String]
    @Published private(set) var fileFolderPathsApps: [String]

    let defaultPaths = ["/Applications", "\(NSHomeDirectory())/Applications"]
    private let settings: UserDefaults
    private let appsKey = "settings.folders.apps"
    private let zombieKey = "settings.folders.zombie"
    private let appsExclusionKey = "settings.folders.appsExclusion"
    private let lockKey = "settings.folders.defaultPathsLocked"

    init(settings: UserDefaults = .standard) {
        self.settings = settings
        let configured = settings.stringArray(forKey: appsKey) ?? defaultPaths
        let locked = settings.object(forKey: lockKey) as? Bool ?? true
        folderPaths = Self.unique(configured + (locked ? defaultPaths : [])).filter { $0.hasPrefix("/") }
        fileFolderPathsZ = Self.unique(settings.stringArray(forKey: zombieKey) ?? [])
        fileFolderPathsApps = Self.unique(settings.stringArray(forKey: appsExclusionKey) ?? [])
    }

    // Both toggles accept keywords and paths. Treating a keyword as a relative
    // URL changes its meaning and can expose the item on the following scan.
    private static func normalized(_ value: String) -> String {
        guard value.hasPrefix("/") || value.hasPrefix("~/") || value == "~" else {
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let path = (value as NSString).expandingTildeInPath
        return ScanPath.key(URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL.path)
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.map(normalized).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func saveFolders(_ values: [String]) {
        let paths = Self.unique(values).filter { $0.hasPrefix("/") }
        guard folderPaths != paths else { return }
        folderPaths = paths
        settings.set(paths, forKey: appsKey)
    }

    func addPath(_ path: String) { saveFolders(folderPaths + [path]) }

    func removePath(_ path: String) {
        let value = Self.normalized(path)
        if defaultPaths.contains(value), settings.object(forKey: lockKey) as? Bool ?? true { return }
        saveFolders(folderPaths.filter { $0 != value })
    }

    func restoreDefaultPaths() { saveFolders(folderPaths + defaultPaths) }

    func addPathZ(_ value: String) { addPathsZ([value]) }

    func addPathsZ(_ values: [String]) {
        let paths = Self.unique(fileFolderPathsZ + values)
        guard fileFolderPathsZ != paths else { return }
        fileFolderPathsZ = paths
        settings.set(paths, forKey: zombieKey)
    }

    func removePathZ(_ value: String) {
        let path = Self.normalized(value)
        guard fileFolderPathsZ.contains(path) else { return }
        fileFolderPathsZ.removeAll { $0 == path }
        settings.set(fileFolderPathsZ, forKey: zombieKey)
    }

    func removeAllPathsZ() {
        fileFolderPathsZ = []
        settings.set(fileFolderPathsZ, forKey: zombieKey)
    }

    func addPathApps(_ value: String) {
        let path = Self.normalized(value)
        guard !path.isEmpty, !fileFolderPathsApps.contains(path) else { return }
        fileFolderPathsApps.append(path)
        settings.set(fileFolderPathsApps, forKey: appsExclusionKey)
    }

    func removePathApps(_ value: String) {
        let path = Self.normalized(value)
        guard fileFolderPathsApps.contains(path) else { return }
        fileFolderPathsApps.removeAll { $0 == path }
        settings.set(fileFolderPathsApps, forKey: appsExclusionKey)
    }

    func removeAllPathsApps() {
        fileFolderPathsApps = []
        settings.set(fileFolderPathsApps, forKey: appsExclusionKey)
    }
}

/// A file URL's directory flag can change while an app or volume is absent.
/// Use paths for association lookups and avoid probing files at startup.
final class ZombieFileStorage: ObservableObject {
    static let shared = ZombieFileStorage()
    private let key = "settings.general.zombie.associations"
    private let settings: UserDefaults
    @Published private var links: [String: [String]] = [:]

    init(settings: UserDefaults = .standard) {
        self.settings = settings
        guard let data = settings.data(forKey: key),
              let saved = try? JSONDecoder().decode([String: [String]].self, from: data) else { return }
        for (app, paths) in saved where app.hasPrefix("/") {
            let owner = ScanPath.key(app)
            var seen = Set(links[owner] ?? [])
            let selected = paths.filter { $0.hasPrefix("/") }.map(ScanPath.key).filter { seen.insert($0).inserted }
            if !selected.isEmpty { links[owner, default: []].append(contentsOf: selected) }
        }
    }

    var linkedPaths: [String] { links.values.flatMap { $0 } }

    func owners(of path: String) -> [String] {
        let item = ScanPath.key(path)
        return links.compactMap { $0.value.contains(item) ? $0.key : nil }.sorted()
    }

    func isAssociated(_ path: URL, with app: URL) -> Bool {
        links[ScanPath.key(app.path)]?.contains(ScanPath.key(path.path)) == true
    }

    func getAssociatedFiles(for appPath: URL) -> [URL] {
        (links[ScanPath.key(appPath.path)] ?? []).map { URL(fileURLWithPath: $0, isDirectory: false) }
    }

    func addAssociations(appPath: URL, files: [URL]) {
        let owner = ScanPath.key(appPath.path)
        var seen = Set(links[owner] ?? [])
        let paths = files.map { ScanPath.key($0.path) }.filter { seen.insert($0).inserted }
        guard !paths.isEmpty else { return }
        links[owner, default: []].append(contentsOf: paths)
        save()
    }

    func removeAssociation(appPath: URL, zombieFilePath: URL) {
        let owner = ScanPath.key(appPath.path)
        let path = ScanPath.key(zombieFilePath.path)
        guard let paths = links[owner], paths.contains(path) else { return }
        let remaining = paths.filter { $0 != path }
        links[owner] = remaining.isEmpty ? nil : remaining
        save()
    }

    private func save() {
        if let encoded = try? JSONEncoder().encode(links) {
            settings.set(encoded, forKey: key)
        }
    }
}
