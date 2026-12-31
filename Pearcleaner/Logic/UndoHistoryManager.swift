// Modified for the personal Pear Review build on 2026-12-15.
//
//  UndoHistoryManager.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/10/25.
//

import Foundation
import Combine

// MARK: - UndoHistoryRecord

struct UndoHistoryRecord: Codable, Identifiable {
    let id: UUID
    let timestamp: Date
    let appName: String
    let bundleFolderPath: String
    let filePairs: [(original: String, trashed: String)]
    let fileCount: Int

    enum CodingKeys: String, CodingKey {
        case id, timestamp, appName, bundleFolderPath, filePairs, fileCount
    }

    // Custom encoding/decoding for tuples
    init(id: UUID = UUID(), timestamp: Date, appName: String, bundleFolderPath: String, filePairs: [(String, String)], fileCount: Int) {
        self.id = id
        self.timestamp = timestamp
        self.appName = appName
        self.bundleFolderPath = bundleFolderPath
        self.filePairs = filePairs
        self.fileCount = fileCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        timestamp = try container.decode(Date.self, forKey: .timestamp)
        appName = try container.decode(String.self, forKey: .appName)
        bundleFolderPath = try container.decode(String.self, forKey: .bundleFolderPath)

        let pairs = try container.decode([[String]].self, forKey: .filePairs)
        guard !pairs.isEmpty, pairs.allSatisfy({ $0.count == 2 }) else {
            throw DecodingError.dataCorruptedError(forKey: .filePairs, in: container,
                                                   debugDescription: "Expected original and Trash paths")
        }
        filePairs = pairs.map { ($0[0], $0[1]) }
        fileCount = filePairs.count
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(appName, forKey: .appName)
        try container.encode(bundleFolderPath, forKey: .bundleFolderPath)
        try container.encode(fileCount, forKey: .fileCount)

        let pairs = filePairs.map { [$0.original, $0.trashed] }
        try container.encode(pairs, forKey: .filePairs)
    }
}

// MARK: - UndoHistoryManager

@MainActor
final class UndoHistoryManager: ObservableObject {
    static let shared = UndoHistoryManager()

    struct RestoreIssue {
        let recordID: UUID
        let appName: String
        let problem: ReviewedTrashBatch.Restore.Problem
        let paths: [String]
    }

    @Published private var records: [UndoHistoryRecord] = []
    @Published private(set) var isRestoring = false
    @Published private(set) var restoreIssue: RestoreIssue?
    @Published private var unavailable: Set<UUID> = []
    private var sessionIDs: Set<UUID> = []
    private let historyFileURL: URL
    private let trashRoot: URL
    private let maxHistoryCount = 10

    // Keep keyboard undo scoped to this session. History and Cmd-Z consume
    // the same entries, including the remaining items after a partial restore.
    var history: [UndoHistoryRecord] { Array(records.prefix(maxHistoryCount)) }
    var latestUndo: UUID? { records.first { sessionIDs.contains($0.id) }?.id }

    private convenience init() {
        let fm = FileManager.default
        let directory = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pear Review", isDirectory: true)
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        self.init(historyFileURL: directory.appendingPathComponent("UndoHistory.json"),
                  trashRoot: fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true))
    }

    init(historyFileURL: URL, trashRoot: URL) {
        self.historyFileURL = historyFileURL
        self.trashRoot = trashRoot
        if FileManager.default.fileExists(atPath: historyFileURL.path) {
            do {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let data = try Data(contentsOf: historyFileURL)
                let decoded = try decoder.decode([UndoHistoryRecord].self, from: data)
                var seen: Set<UUID> = []
                records = decoded.filter { seen.insert($0.id).inserted && validPaths($0) }
            } catch {
                NSLog("Could not read removal history: %@", error.localizedDescription)
            }
        }
    }

    private func validPaths(_ record: UndoHistoryRecord) -> Bool {
        func absolute(_ path: String) -> URL? {
            guard path.hasPrefix("/"), !path.contains("\0"),
                  path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
                    .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
            let url = URL(fileURLWithPath: path, isDirectory: false)
            // Foundation can shorten /private/tmp and /private/var when
            // the item is present but leave the same path alone after a move.
            guard ScanPath.key(url.standardizedFileURL.path) == ScanPath.key(path) else { return nil }
            return url
        }
        guard let folder = absolute(record.bundleFolderPath),
              ScanPath.key(folder.deletingLastPathComponent().path) == ScanPath.key(trashRoot.path),
              !record.filePairs.isEmpty else { return false }
        return record.filePairs.allSatisfy { pair in
            guard let from = absolute(pair.trashed), let to = absolute(pair.original) else { return false }
            return ScanPath.key(from.deletingLastPathComponent().path) == ScanPath.key(folder.path)
                && FileReviewSelection.canSelect(to)
        }
    }

    func addRecord(appName: String, bundleFolderPath: String, filePairs: [(String, String)]) {
        let record = UndoHistoryRecord(timestamp: Date(), appName: appName, bundleFolderPath: bundleFolderPath,
                                       filePairs: filePairs, fileCount: filePairs.count)
        guard validPaths(record) else { return }
        sessionIDs.insert(record.id)
        records.insert(record, at: 0)
        saveHistory()
    }

    /// Never prune a record on an access error. File checks run once at
    /// startup and when opening the sheet, not on each SwiftUI redraw.
    private static func missing(_ record: UndoHistoryRecord) -> Bool {
        var info = stat()
        if lstat(record.bundleFolderPath, &info) == 0 { return info.st_mode & S_IFMT != S_IFDIR }
        return errno == ENOENT || errno == ENOTDIR
    }

    func cleanupStaleEntries() {
        let oldCount = records.count
        records.removeAll(where: Self.missing)
        if records.count != oldCount { saveHistory() }
    }

    func refreshAvailability() {
        unavailable = Set(history.filter(Self.missing).map(\.id))
    }

    func isRecordValid(_ record: UndoHistoryRecord) -> Bool { !unavailable.contains(record.id) }

    func dismissIssue() { restoreIssue = nil }

    /// The caller supplies the same authorization service used for removal.
    /// Tests supply an isolated executor using only newly created fixtures.
    func restoreRecords(_ ids: Set<UUID>, execute: @Sendable (String) async -> String) async -> Int {
        guard !isRestoring, !ids.isEmpty else { return 0 }
        let selected = records.filter { ids.contains($0.id) }
        guard selected.count == ids.count else { return 0 }
        isRestoring = true
        restoreIssue = nil
        defer { isRestoring = false }
        var restoredCount = 0
        for record in selected {
            let pairs = record.filePairs.map {
                (trashURL: URL(fileURLWithPath: $0.trashed, isDirectory: false),
                 originalURL: URL(fileURLWithPath: $0.original, isDirectory: false))
            }
            guard !Task.isCancelled, validPaths(record), let plan = ReviewedTrashBatch.Restore(pairs) else {
                restoreIssue = RestoreIssue(recordID: record.id, appName: record.appName, problem: .failed, paths: [])
                break
            }
            let output = await execute(plan.command)
            let report = plan.report(in: output)
            if !report.restored.isEmpty, let index = records.firstIndex(where: { $0.id == record.id }) {
                restoredCount += report.restored.count
                let remaining = record.filePairs.indices.compactMap {
                    report.restored.contains($0) ? nil : record.filePairs[$0]
                }
                if remaining.isEmpty {
                    sessionIDs.remove(record.id)
                    records.remove(at: index)
                } else {
                    records[index] = UndoHistoryRecord(id: record.id, timestamp: record.timestamp,
                        appName: record.appName, bundleFolderPath: record.bundleFolderPath,
                        filePairs: remaining, fileCount: remaining.count)
                }
                saveHistory()
            }
            if let problem = report.problem {
                restoreIssue = RestoreIssue(recordID: record.id, appName: record.appName, problem: problem,
                                            paths: report.paths)
                refreshAvailability()
                break
            }
        }
        return restoredCount
    }

    private func saveHistory() {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .prettyPrinted
            try encoder.encode(history).write(to: historyFileURL, options: .atomic)
        } catch {
            NSLog("Could not save removal history: %@", error.localizedDescription)
        }
    }
}
