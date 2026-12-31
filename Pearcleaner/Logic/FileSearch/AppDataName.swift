// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// Strip only macOS storage suffixes, and only in the matching location.
/// A final bundle component such as ".dev" or ".insiders" is significant.
enum AppDataName {
    static let recentDocuments = "com.apple.LSSharedFileList.ApplicationRecentDocuments"

    static func stem(_ name: String, parent: String, directory: Bool) -> String? {
        let lower = name.lowercased()
        guard !lower.isEmpty, !lower.hasPrefix(".") else { return nil }
        let suffixes: [String]
        switch (parent, directory) {
        case ("Saved Application State", true): suffixes = [".savedstate"]
        case ("Caches", true) where lower.hasSuffix(".shipit"): suffixes = [".shipit"]
        case ("ByHost", false):
            guard lower.hasSuffix(".plist") else { return nil }
            let value = lower.dropLast(6)
            guard let dot = value.lastIndex(of: "."),
                  UUID(uuidString: String(value[value.index(after: dot)...])) != nil else { return nil }
            return String(value[..<dot])
        case ("Preferences", false), ("LaunchAgents", false), ("LaunchDaemons", false):
            suffixes = [".plist"]
        case (recentDocuments, false): suffixes = [".sfl", ".sfl2", ".sfl3", ".sfl4"]
        case ("HTTPStorages", false), ("Cookies", false): suffixes = [".binarycookies"]
        case ("Logs", false): suffixes = [".log"]
        case ("Application Support", false), ("Caches", false):
            suffixes = [".plist", ".db", ".sqlite"]
        case (_, true): return lower
        default: return nil
        }
        guard let suffix = suffixes.first(where: lower.hasSuffix) else { return nil }
        return String(lower.dropLast(suffix.count))
    }

    /// Require an app-shaped identifier, not an arbitrary display name,
    /// team-prefixed group, UUID or a file with several extensions.
    static func plausibleIdentifier(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, let first = parts.first, (2...24).contains(first.count),
              first != "group", first != "icloud", first != "regid", first.allSatisfy({ $0.isASCII && $0.isLetter }),
              !value.hasPrefix("com.apple."), !value.hasPrefix("org.cups."), !value.contains(".group."),
              !value.contains(".shared."), !value.hasSuffix(".shared"),
              let last = parts.last, last.contains(where: \.isLetter),
              !["appex", "plugin", "bundle", "framework", "kext", "xpc", "prefpane",
                "plist", "dmg", "pkg", "zip", "localized"].contains(last)
        else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}
