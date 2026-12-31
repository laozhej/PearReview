// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-30.

import Foundation

extension FileScanIssue.Kind {
    var displayName: String {
        switch self {
        case .permission: return String(localized: "Access denied")
        case .timedOut: return String(localized: "In progress at the time limit")
        case .notStarted: return String(localized: "Queued at the time limit")
        case .sizeUnavailable: return String(localized: "Size unavailable")
        case .other: return String(localized: "Other read errors")
        }
    }
}

/// Summarize the reported errors only. A denied path does not establish
/// whether the app has any particular system-wide privacy permission.
struct ScanIssueSummary {
    struct Section: Identifiable {
        let kind: FileScanIssue.Kind
        let issues: [FileScanIssue]
        var id: FileScanIssue.Kind { kind }
        let containerMetadata: [FileScanIssue]
        let remaining: [FileScanIssue]

        init(kind: FileScanIssue.Kind, issues: [FileScanIssue]) {
            self.kind = kind
            self.issues = issues
            guard kind == .permission else {
                containerMetadata = []
                remaining = issues
                return
            }
            // A denied container identity file is not an owned item. Keep the
            // full paths while making the other affected locations easy to see.
            var metadata: [FileScanIssue] = []
            var other: [FileScanIssue] = []
            for issue in issues {
                if Self.isContainerMetadata(issue.path) { metadata.append(issue) }
                else { other.append(issue) }
            }
            containerMetadata = metadata
            remaining = other
        }

        static func isContainerMetadata(_ path: String) -> Bool {
            guard path.hasPrefix("/"), path.hasSuffix("/.com.apple.containermanagerd.metadata.plist") else { return false }
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            let count = components.count
            return count >= 5 && components[count - 4] == "Library" && components[count - 3] == "Containers"
                && UUID(uuidString: String(components[count - 2])) != nil
        }

        // A repeated system explanation belongs above the affected paths.
        var commonReason: String? {
            guard kind == .permission || kind == .other,
                  let first = issues.first, !first.reason.isEmpty,
                  issues.dropFirst().allSatisfy({ $0.reason == first.reason }) else { return nil }
            return first.reason
        }
    }

    let sections: [Section]
    let headline: String
    var onlySizesUnavailable: Bool { sections.count == 1 && sections.first?.kind == .sizeUnavailable }
    var hasDeniedAccess: Bool { sections.contains { $0.kind == .permission } }

    init(_ problems: [FileScanIssue]) {
        let groups = Dictionary(grouping: problems, by: \.kind)
        let order: [FileScanIssue.Kind] = [.permission, .timedOut, .notStarted, .sizeUnavailable, .other]
        sections = order.compactMap { kind in
            groups[kind].map { Section(kind: kind, issues: $0) }
        }

        // One retry action covers both parts of the deadline. Keep them
        // separate in the expanded view so unstarted work is identifiable.
        let delayed = (groups[.timedOut]?.count ?? 0) + (groups[.notStarted]?.count ?? 0)
        var labels: [String] = []
        if let denied = groups[.permission] {
            labels.append(String(localized: "Access denied (\(denied.count))"))
        }
        if delayed > 0 {
            labels.append(String(localized: "Time limit reached (\(delayed))"))
        }
        if let missing = groups[.sizeUnavailable] {
            labels.append(String(localized: "Size unavailable (\(missing.count))"))
        }
        if let errors = groups[.other] {
            labels.append(String(localized: "Read errors (\(errors.count))"))
        }
        headline = labels.joined(separator: " · ")
    }

    var reviewMessage: String {
        guard !headline.isEmpty else { return String(localized: "Scan incomplete. Select files manually.") }
        return String(localized: "\(headline). Select files manually.")
    }
}
