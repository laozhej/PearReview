// Personal Pear Review additions. Distributed under LICENSE.md.
import AlinFoundation
import Foundation

extension ScanReport {
    static func application(_ app: AppInfo, sensitivity: SearchSensitivityLevel, paths: [URL],
                            reviewed: [URL: FileReviewIdentity], reasons: [URL: AppFileMatch],
                            issues: [FileScanIssue], source: Source, sizes: ReportSizes? = nil) -> Self {
        let level: String
        switch sensitivity {
        case .strict: level = "strict"
        case .enhanced: level = "enhanced"
        case .deep: level = "deep"
        }
        let target = Target(bundleIdentifier: app.bundleIdentifier, path: app.targetBundle.path, sensitivity: level)
        return Self(build: Bundle.main.buildVersion, source: source, target: target, paths: paths, issues: issues,
                    sizes: sizes, exportDate: .now) { url in
            guard let identity = reviewed[url] else { return "unavailable" }
            return identity.locked ? "locked" : reasons[url]?.rawValue
        }
    }

    static func orphans(_ result: OrphanScan.Result, source: Source, sizes: ReportSizes? = nil) -> Self {
        Self(build: Bundle.main.buildVersion, source: source, target: nil, paths: result.paths,
             issues: result.issues, cancelled: result.cancelled, sizes: sizes, exportDate: .now) { url in
            guard let identity = result.identities[url] else { return "unavailable" }
            return identity.locked ? "locked" : "orphan"
        }
    }
}
