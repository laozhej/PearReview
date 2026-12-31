// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// Spotlight may not have indexed a newly installed app. Empty display names and
/// missing version numbers are valid; a bundle identifier is needed for matching.
struct AppBundleIdentity {
    let name: String
    let bundleIdentifier: String
    let version: String

    /// Wrapped iOS apps expose the inner bundle's ID but own the outer
    /// bundle as a unit. A folder just named Wrapper is insufficient.
    static func target(for path: URL, wrapped: Bool) -> URL {
        let parent = path.deletingLastPathComponent()
        let outer = parent.deletingLastPathComponent()
        guard wrapped, parent.lastPathComponent == "Wrapper", outer.pathExtension.lowercased() == "app" else {
            return path
        }
        return outer
    }

    init?(info: [String: Any], metadata: [String: Any], path: URL) {
        func firstText(_ values: Any?...) -> String? {
            values.compactMap { $0 as? String }.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        guard let identifier = firstText(info["CFBundleIdentifier"], metadata["kMDItemCFBundleIdentifier"]) else { return nil }
        name = firstText(info["CFBundleDisplayName"], info["CFBundleName"], metadata["kMDItemDisplayName"], path.deletingPathExtension().lastPathComponent) ?? identifier
        bundleIdentifier = identifier
        version = firstText(info["CFBundleShortVersionString"], info["CFBundleVersion"]) ?? ""
    }
}
