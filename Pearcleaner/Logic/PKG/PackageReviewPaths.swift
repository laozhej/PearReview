// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-29.

import Darwin
import Foundation

/// A package can install individual files into an existing shared directory.
/// The prefix locates those files. Its presence alone never authorizes a move.
enum PackageReviewPaths {
    private static let systemDirectoriesToFilter: Set<String> = [
        "/Applications", "/Library", "/Library/Application Support", "/Library/Frameworks",
        "/Library/LaunchAgents", "/Library/LaunchDaemons", "/Library/PreferencePanes",
        "/Library/PrivilegedHelperTools", "/Library/QuickLook", "/Library/Receipts",
        "/Library/StartupItems", "/System", "/System/Library", "/root", "/",
        "/usr", "/usr/bin", "/usr/lib", "/usr/libexec", "/usr/local", "/usr/local/bin",
        "/usr/local/lib", "/usr/local/share", "/usr/sbin", "/usr/share", "/var",
        "/var/db", "/var/log", "/private", "/private/etc", "/private/tmp",
        "/private/var", "/etc", "/tmp", "/opt", "/opt/local", "/opt/local/bin", "/opt/local/lib",
        // Additional high-risk directories that should NEVER be deleted as parent directories
        "/Library/Extensions",  // Kernel extensions
        "/Library/Audio", "/Library/Audio/Plug-Ins", "/Library/Audio/Plug-Ins/HAL",  // Audio plugins
        "/Library/Audio/Plug-Ins/Components", "/Library/Audio/Plug-Ins/VST", "/Library/Audio/Plug-Ins/VST3",
        "/Library/Preferences",  // System preferences
        "/Library/LaunchAgents", "/Library/LaunchDaemons",  // Launch items
        "/Library/Components"  // System components
    ]

    private static let protected = Set(systemDirectoriesToFilter.map { ScanPath.key($0).lowercased() })

    static func existing(in manifest: [String], prefix: String) -> [String] {
        let root = ScanPath.key(prefix.hasPrefix("/") ? prefix : "/" + prefix).lowercased()
        var paths = Set<String>()
        var directories = Set<String>()
        for entry in manifest {
            guard entry.hasPrefix("/"), !entry.contains("\0") else { continue }
            let parts = entry.split(separator: "/")
            guard !parts.contains("..") else { continue }
            let path = ScanPath.key("/" + parts.filter { $0 != "." }.joined(separator: "/"))
            let normalized = path.lowercased()
            guard normalized != root, !protected.contains(normalized),
                  let kind = ScanPath.physicalType(URL(filePath: path, directoryHint: .inferFromPath)) else { continue }
            if kind == S_IFREG {
                paths.insert(path)
            } else if kind == S_IFDIR && bundleExtensions.contains((path as NSString).pathExtension.lowercased()) {
                directories.insert(path)
            }
        }
        // A receipt can mention a shared folder or a directory whose suffix merely
        // resembles a bundle. Only group a bundle explicitly listing its metadata.
        let bundles = Set(directories.filter { root in
            paths.contains(root + "/Contents/Info.plist") || paths.contains(root + "/Info.plist")
                || paths.contains(root + "/Resources/Info.plist")
        })
        paths.formUnion(bundles)
        return removeRedundantChildPaths(paths, inside: bundles)
    }

    static func completesPackage(selected: Set<String>, verified: Set<String>, total: Int) -> Bool {
        total > 0 && verified.count == total && selected == verified
    }

    private static let bundleExtensions: Set<String> = [
        "app", "appex", "xpc", "kext", "driver", "plugin", "bundle", "component",
        "vst", "vst3", "au", "framework", "service", "prefpane", "menu", "qlgenerator",
        "saver", "mdimporter", "action", "workflow", "xcframework", "slidesaver"
    ]

    private static func removeRedundantChildPaths(_ paths: Set<String>, inside bundles: Set<String>) -> [String] {
        guard !bundles.isEmpty else { return paths.sorted() }
        // Compare only ancestors, not every pair of entries in a large receipt.
        return paths.sorted().filter { path in
            var parent = (path as NSString).deletingLastPathComponent
            while !parent.isEmpty, parent != "/" {
                if bundles.contains(parent) { return false }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return true
        }
    }
}
