// Modified for the personal Pear Review build.
//
//  FileSearchLogic.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 09/29/25.
//

import Foundation
import Darwin

enum SearchType: String, CaseIterable {
    case filesAndFolders = "Files & Folders"
    case filesOnly = "Files Only"
    case foldersOnly = "Folders Only"

    var displayName: String { String(localized: String.LocalizationValue(rawValue)) }
}

/// Each invocation owns its configuration and cancellation flag. A completed
/// or cancelled request cannot write to the next request's table or timer.
@MainActor
final class FileSearchEngine {
    private var current: Progress?

    func stop() {
        current?.cancel()
        current = nil
    }

    func search(
        rootPaths: [String], filters: [FilterType], includeSubfolders: Bool, includeHiddenFiles: Bool,
        caseSensitive: Bool, searchType: SearchType, excludeSystemFolders: Bool,
        onBatchFound: @escaping @MainActor ([FileSearchResult]) -> Void,
        completion: @escaping @MainActor ([FileScanIssue]) -> Void
    ) {
        stop()
        let request = Progress(totalUnitCount: -1)
        current = request
        Task.detached(priority: .userInitiated) {
            let problems: [FileScanIssue]
            do {
                let query = try FileSearchQuery(filters, caseSensitive: caseSensitive, searchType: searchType)
                let search = FileSearchWalk(query: query, request: request, recursive: includeSubfolders,
                                            hidden: includeHiddenFiles, excludeSystem: excludeSystemFolders)
                problems = await search.run(rootPaths, onBatchFound: onBatchFound)
            } catch {
                problems = [FileScanIssue(path: String(localized: "Filters"), kind: .other,
                                          reason: error.localizedDescription)]
            }
            await MainActor.run {
                guard self.current === request, !request.isCancelled else { return }
                self.current = nil
                completion(problems)
            }
        }
    }
}

/// Single-worker directory walk. Expensive metadata is read only for names
/// passing all the cheap predicates. Limit retained diagnostics on large disks.
private final class FileSearchWalk {
    let query: FileSearchQuery
    let request: Progress
    let recursive: Bool
    let hidden: Bool
    let excludeSystem: Bool
    private let manager = FileManager.default
    private var batch: [FileSearchResult] = []
    private var lastDelivery: TimeInterval?
    private var failures: [String: FileScanIssue] = [:]
    private var omitted = 0
    private static let system: Set<String> = [
        "System", "private", "usr", "bin", "sbin", "cores", "dev", "etc"
    ]

    init(query: FileSearchQuery, request: Progress, recursive: Bool, hidden: Bool, excludeSystem: Bool) {
        self.query = query
        self.request = request
        self.recursive = recursive
        self.hidden = hidden
        self.excludeSystem = excludeSystem
    }

    func run(_ paths: [String], onBatchFound: @escaping @MainActor ([FileSearchResult]) -> Void) async -> [FileScanIssue] {
        var requested = Set<String>()
        var roots: [String] = []
        for raw in paths {
            guard !request.isCancelled else { return [] }
            guard raw.hasPrefix("/"), !raw.contains("\0") else {
                let issue = FileScanIssue(path: raw, kind: .other, reason: CocoaError(.fileReadInvalidFileName).localizedDescription)
                failures[issue.id] = issue
                continue
            }
            let absolute = raw.contains("//") ? "/" + raw.split(separator: "/").joined(separator: "/") : raw
            let path = ScanPath.key(absolute)
            if requested.insert(path).inserted { roots.append(path) }
        }
        for path in roots {
            guard !request.isCancelled else { return [] }
            let root = URL(fileURLWithPath: path, isDirectory: true)
            // lstat of just the leaf would still follow links in parent folders.
            if path != "/" {
                do {
                    guard try ScanPath.checkedType(root) == S_IFDIR else { throw POSIXError(.ENOTDIR) }
                } catch {
                    record(root, error, required: true)
                    continue
                }
            }
            let volume = path == "/" || ["Users", "System", "Library"].allSatisfy {
                manager.fileExists(atPath: root.appendingPathComponent($0, isDirectory: true).path)
            }
            var options: FileManager.DirectoryEnumerationOptions = hidden ? [] : [.skipsHiddenFiles]
            if !recursive { options.insert(.skipsSubdirectoryDescendants) }
            var keys: [URLResourceKey] = [.isDirectoryKey]
            if query.keys.contains(.tagNamesKey) { keys.append(.isSymbolicLinkKey) }
            guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: keys,
                                                      options: options, errorHandler: { [weak self] url, error in
                self?.record(url, error)
                return self?.request.isCancelled == false
            }) else {
                record(root, CocoaError(.fileReadUnknown))
                continue
            }
            while !request.isCancelled, let url = enumerator.nextObject() as? URL {
                if volume && enumerator.level == 1 && excludeSystem && Self.system.contains(url.lastPathComponent) {
                    if url.hasDirectoryPath { enumerator.skipDescendants() }
                    continue
                }
                // Keep the folder as a possible match. Only its own walk should
                // enumerate its contents, regardless of the requested root order.
                if recursive, roots.count > 1, url.hasDirectoryPath, requested.contains(ScanPath.key(url.path)) {
                    enumerator.skipDescendants()
                }
                if let row = autoreleasepool(invoking: { result(for: url) }) { batch.append(row) }
                if !batch.isEmpty && (batch.count >= 64 || lastDelivery == nil ||
                    ProcessInfo.processInfo.systemUptime - (lastDelivery ?? 0) >= 0.1) {
                    await deliver(onBatchFound)
                }
            }
        }
        if !batch.isEmpty { await deliver(onBatchFound) }
        var problems = failures.values.sorted { ($0.path, $0.kind.rawValue) < ($1.path, $1.kind.rawValue) }
        if omitted > 0 {
            problems.append(FileScanIssue(path: String(localized: "File Search"), kind: .other,
                                          reason: String(localized: "\(omitted) more read errors")))
        }
        return problems
    }

    private func deliver(_ receive: @escaping @MainActor ([FileSearchResult]) -> Void) async {
        guard !request.isCancelled else { return }
        let rows = batch
        batch.removeAll(keepingCapacity: true)
        await MainActor.run {
            if !self.request.isCancelled { receive(rows) }
        }
        lastDelivery = ProcessInfo.processInfo.systemUptime
    }

    private func record(_ url: URL, _ error: Error, required: Bool = false) {
        var issue = FileScanIssue(path: url.path, error: error)
        if issue == nil && required { issue = FileScanIssue(path: url.path, kind: .other, reason: error.localizedDescription) }
        guard let problem = issue, failures[problem.id] == nil else { return }
        if failures.count < 100 { failures[problem.id] = problem } else { omitted += 1 }
    }

    private func result(for url: URL) -> FileSearchResult? {
        let directory = url.hasDirectoryPath
        let name = url.lastPathComponent
        guard query.accepts(name, directory: directory) else { return nil }
        do {
            // NSURL's tagNames follows a symbolic link. The tags belong
            // to the destination, which may be outside the requested folder.
            if query.keys.contains(.tagNamesKey),
               try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != false { return nil }
            let values = try url.resourceValues(forKeys: query.keys)
            guard try query.matches(values, directory: directory, readComment: { try comment(url) }) else { return nil }
            let type = directory ? "Folder" : (url.pathExtension.isEmpty ? "File" : url.pathExtension.uppercased())
            return FileSearchResult(url: url, name: name, type: type,
                                    size: directory ? 0 : Int64(values.totalFileSize ?? 0),
                                    dateModified: values.contentModificationDate ?? .distantPast,
                                    isDirectory: directory, identity: FileReviewIdentity(url))
        } catch {
            record(url, error)
            return nil
        }
    }

    private func comment(_ url: URL) throws -> String {
        let key = "com.apple.metadata:kMDItemFinderComment"
        let length = getxattr(url.path, key, nil, 0, 0, XATTR_NOFOLLOW)
        if length == 0 || (length < 0 && (errno == ENOATTR || errno == ENOTSUP)) { return "" }
        guard length > 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard length <= 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        var data = Data(count: length)
        let actual = data.withUnsafeMutableBytes {
            getxattr(url.path, key, $0.baseAddress, length, 0, XATTR_NOFOLLOW)
        }
        guard actual >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard let value = try PropertyListSerialization.propertyList(from: data.prefix(actual), format: nil) as? String
        else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }
}
