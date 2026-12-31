// Modified for the personal Pear Review build.
//
//  ReversePathsFetch.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 3/20/24.
//

import AppKit
import Foundation
import AlinFoundation

extension OrphanScan {
    /// Take snapshots on the caller's thread. Workers never read SwiftUI rows
    /// or dictionaries while they are being populated or edited.
    init(locations: Locations, fsm: FolderSettingsManager) {
        let linked = ZombieFileStorage.shared.linkedPaths
        let components = ["Audio", "Input Methods", "QuickLook", "Services", "Spotlight", "PreferencePanes",
                          "Internet Plug-Ins", "Screen Savers"].flatMap { locations.plugins.subcategories[$0] ?? [] }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let systemComponents = ["/Library/SystemExtensions", "/Library/Extensions", "/Library/DriverExtensions",
                                "/Library/Filesystems", "/Library/Security/SecurityAgentPlugins",
                                "/Library/CoreMediaIO/Plug-Ins/DAL", "/Library/Frameworks", home + "/Library/Frameworks"]
        let services = locations.reverse.paths.filter {
            ["LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools"].contains(($0 as NSString).lastPathComponent)
        }
        self.init(appRoots: fsm.folderPaths, directories: locations.reverse.paths,
                  exclusions: fsm.fileFolderPathsZ + linked, ignoredWords: skipReverse,
                  protections: conditions.map {
                      Protection(id: $0.bundle_id.pearFormat(), words: $0.include,
                                 paths: $0.includeForce?.map(\.path) ?? [])
                  }, componentDirectories: components + services + systemComponents)
    }
}

/// Details are optional. A slow size read cannot hold the result list or
/// selection indefinitely. Never retain sizes or actions between scans.
struct OrphanFileDetails {
    var sizes: [URL: Int64] = [:]
    var icons: [URL: NSImage] = [:]
    var issues: [FileScanIssue] = []
    var locked: Set<URL> = []

    static func read(_ result: OrphanScan.Result, cancellation: Progress) -> Self {
        struct Item {
            let size: Int64?
            let icon: NSImage?
        }
        let measured = FileDetailScan.read(result.paths, cancellation: cancellation,
                                           privacyIdleTimeout: 2) { url, stop -> Item? in
            guard let expected = result.identities[url], FileReviewIdentity(url) == expected else { return nil }
            let size = FileTreeSize.measure(url, cancellation: stop)
            guard !stop.isCancelled, FileReviewIdentity(url) == expected else { return nil }
            return Item(size: size, icon: getIconForFileOrFolderNS(atPath: url))
        }
        guard !cancellation.isCancelled else { return Self() }
        let sizes = measured.values.compactMapValues(\.size)
        var issues = measured.issues
        let reported = Set((result.issues + issues).map(\.path))
        for path in result.paths where sizes[path] == nil && !reported.contains(path.path) {
            issues.append(.detail(path: path.path, changed: measured.values[path] == nil))
        }
        return Self(sizes: sizes, icons: measured.values.compactMapValues(\.icon), issues: issues,
                    locked: Set(result.paths.filter { result.identities[$0]?.locked == true }))
    }

    func total<S: Sequence>(_ paths: S) -> String where S.Element == URL {
        FileReviewTotal(paths, sizes: sizes, unknown: []).text
    }
}
