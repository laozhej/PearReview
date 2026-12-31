// Personal Pear Review additions. Distributed under LICENSE.md.
// Volume calculations extracted from AppState.swift by Alin Lupascu, modified 2026-12-29.
import Foundation

struct VolumeCapacity: Equatable, Sendable {
    let total: Int64
    let used: Int64
    let available: Int64
    let purgeable: Int64

    var fractionUsed: Double { Double(used) / Double(total) }

    init?(total: Int?, available: Int?, important: Int64?) {
        guard let total, total > 0, let available, (0...total).contains(available) else {
            return nil
        }
        self.total = Int64(total)
        self.available = Int64(available)
        // The important-usage estimate includes space macOS could reclaim.
        // Some volumes omit it, report zero or return inconsistent values.
        if let important, (self.available...self.total).contains(important) {
            purgeable = important - self.available
        } else {
            purgeable = 0
        }
        used = self.total - self.available - purgeable
    }
}

enum VolumeMounts {
    /// Keep the startup disk and user-visible mounts, excluding system
    /// subvolumes. Only pass URLs from FileManager.mountedVolumeURLs here.
    static func visible(in mounted: [URL]) -> [URL] {
        let startup = URL(fileURLWithPath: "/", isDirectory: true)
        var seen = Set<String>()
        let other = mounted.filter { url in
            url.isFileURL && url.deletingLastPathComponent().path == "/Volumes"
                && !url.lastPathComponent.hasPrefix(".") && seen.insert(url.path).inserted
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return [startup] + other
    }
}
