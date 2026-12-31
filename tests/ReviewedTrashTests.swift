// Personal Pear Review additions. All file movements stay in a new
// test directory. Never call an authorization service or the system Trash.
import Foundation

enum ReviewedTrashTests {
    private static func execute(_ script: String, in root: URL) throws -> String {
        let process = Process()
        process.currentDirectoryURL = root
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func run(in root: URL) throws {
        let manager = FileManager.default
        let sandbox = root.appendingPathComponent("Moves", isDirectory: true)
        let trash = sandbox.appendingPathComponent("Test Trash", isDirectory: true)
        try manager.createDirectory(at: trash, withIntermediateDirectories: true)
        let filenames = ["a/sample", "b/sample", "b/sample-1", "c/it's $5 \"now\".txt",
                         "d/新建 文件", "e/embedded\nnewline"]
        var items: [URL: Data] = [:]
        for (index, name) in filenames.enumerated() {
            let path = sandbox.appendingPathComponent(name, isDirectory: false)
            try manager.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = Data([UInt8(index)])
            try data.write(to: path)
            items[path] = data
        }
        let targets = Set(items.keys)
        let reviewed = Dictionary(uniqueKeysWithValues: items.keys.map { ($0, FileReviewIdentity($0)!) })
        func batch() -> ReviewedTrashBatch? {
            ReviewedTrashBatch(targets: targets, reviewed: reviewed, appName: "Fixture/Example's $1", trash: trash)
        }
        precondition(FileReviewIdentity.capture(targets) == reviewed)
        precondition(FileReviewIdentity.capture([]) == nil)
        precondition(FileReviewIdentity.capture(targets.union([sandbox.appendingPathComponent("missing")])) == nil)
        // Only the disposable fixture changes its lock bit. Some test
        // volumes do not support file flags.
        let lockFile = sandbox.appendingPathComponent("locked")
        try Data([1]).write(to: lockFile)
        if chflags(lockFile.path, UInt32(UF_IMMUTABLE)) == 0 {
            defer { let result = chflags(lockFile.path, 0); precondition(result == 0) }
            let locked = FileReviewIdentity(lockFile)!
            precondition(locked.locked && FileReviewIdentity.capture([lockFile]) == nil)
            precondition(ReviewedTrashBatch(targets: [lockFile], reviewed: [lockFile: locked],
                                           appName: "Locked", trash: trash) == nil)
            precondition(FileReviewIdentity(lockFile)?.locked == true)
        } else {
            print("SKIP: immutable file flags unavailable on this volume")
        }
        let plan = batch()!
        precondition(plan.folder.deletingLastPathComponent().path == trash.path)
        precondition(plan.confirmed(in: "No output").isEmpty)
        precondition(plan.pairs.count == Set(plan.pairs.map(\.trashURL)).count)
        let output = try execute(plan.command, in: sandbox)
        let moved = plan.confirmed(in: output)
        precondition(moved.count == targets.count, "Fixture move failed: \(output)")
        let oneReceipt = output.split(whereSeparator: \.isNewline).prefix(1).joined(separator: "\n")
        precondition(plan.confirmed(in: oneReceipt + "\n" + oneReceipt).count == 1)
        for pair in moved {
            precondition(!manager.fileExists(atPath: pair.originalURL.path))
            let data = try Data(contentsOf: pair.trashURL)
            precondition(data == items[pair.originalURL])
        }
        let restore = ReviewedTrashBatch.Restore(moved)!
        precondition(!restore.confirmed(in: "No output"))
        precondition(ReviewedTrashBatch.Restore([]) == nil)
        let conflict = moved.last!.originalURL
        let guardData = Data([77, 99])
        try guardData.write(to: conflict)
        let conflictResult = try execute(restore.command, in: sandbox)
        precondition(!restore.confirmed(in: conflictResult))
        precondition(restore.report(in: conflictResult).problem == .conflict)
        precondition(restore.report(in: conflictResult).paths == [conflict.path])
        let preserved = try Data(contentsOf: conflict)
        precondition(preserved == guardData && moved.allSatisfy { manager.fileExists(atPath: $0.trashURL.path) })
        try manager.removeItem(at: conflict)
        let restoredOutput = try execute(restore.command, in: sandbox)
        precondition(restore.confirmed(in: restoredOutput))
        precondition(!manager.fileExists(atPath: plan.folder.path))
        for pair in moved {
            let restored = try Data(contentsOf: pair.originalURL)
            precondition(restored == items[pair.originalURL])
        }
        precondition(FileReviewIdentity.matches(targets, reviewed: reviewed))

        // A real per-file failure must leave the failed source untouched and
        // the successful subset recoverable. No helper or user Trash involved.
        if getuid() != 0 {
            let deniedParent = sandbox.appendingPathComponent("a", isDirectory: true)
            let partial = batch()!
            try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: deniedParent.path)
            let partialOutput: String
            do {
                defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: deniedParent.path) }
                partialOutput = try execute(partial.command, in: sandbox)
            }
            let successful = partial.confirmed(in: partialOutput)
            precondition(successful.count == targets.count - 1)
            precondition(manager.fileExists(atPath: deniedParent.appendingPathComponent("sample").path))
            let retry = ReviewedTrashBatch.Restore(successful)!
            let result = try execute(retry.command, in: sandbox)
            precondition(retry.confirmed(in: result))
            precondition(FileReviewIdentity.matches(targets, reviewed: reviewed))
        }
        let replacement = sandbox.appendingPathComponent("a/sample")
        let stale = batch()!
        try manager.moveItem(at: replacement, to: sandbox.appendingPathComponent("saved"))
        try Data([77]).write(to: replacement)
        precondition(batch() == nil && !FileReviewIdentity.matches(targets, reviewed: reviewed))
        let staleOutput = try execute(stale.command, in: sandbox)
        precondition(stale.confirmed(in: staleOutput).isEmpty)
        precondition(targets.allSatisfy { manager.fileExists(atPath: $0.path) })
        let first = sandbox.appendingPathComponent("b/sample")
        _ = try execute(ReviewedTrashBatch.move(source: first, destination: replacement), in: sandbox)
        let unaffected = try Data(contentsOf: replacement)
        precondition(unaffected == Data([77]) && manager.fileExists(atPath: first.path))
        print("PASS: isolated move and restore, duplicate names, special characters, partial results, replacements and conflicts")
    }

    @MainActor
    static func history(in root: URL) async throws {
        let directory = root.appendingPathComponent("History", isDirectory: true)
        let trash = directory.appendingPathComponent("Test Trash", isDirectory: true)
        let store = directory.appendingPathComponent("history.json")
        let manager = FileManager.default
        try manager.createDirectory(at: trash, withIntermediateDirectories: true)
        func read() -> UndoHistoryManager { UndoHistoryManager(historyFileURL: store, trashRoot: trash) }
        let history = read()
        func add(_ name: String) throws -> [ReviewedTrashBatch.Pair] {
            let originals = ["one", "two", "three"].map {
                directory.appendingPathComponent(name).appendingPathComponent($0).appendingPathComponent("sample")
            }
            for original in originals {
                try manager.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(original.path.utf8).write(to: original)
            }
            let identities = Dictionary(uniqueKeysWithValues: originals.map { ($0, FileReviewIdentity($0)!) })
            let batch = ReviewedTrashBatch(targets: Set(originals), reviewed: identities, appName: name, trash: trash)!
            let received = try execute(batch.command, in: directory)
            let pairs = batch.confirmed(in: received)
            precondition(pairs.count == 3)
            history.addRecord(appName: name, bundleFolderPath: batch.folder.path,
                              filePairs: pairs.map { ($0.originalURL.path, $0.trashURL.path) })
            precondition(history.latestUndo != nil && history.history.first?.fileCount == 3)
            return pairs
        }
        let simulate: @Sendable (String) async -> String = { script in (try? execute(script, in: directory)) ?? "" }
        let first = try add("First")
        let firstID = history.latestUndo!
        let second = try add("Second")
        let secondID = history.latestUndo!
        let loaded = read()
        precondition(loaded.history.count == 2 && loaded.latestUndo == nil)
        let interrupted = await history.restoreRecords([secondID]) { _ in
            let overlap = await history.restoreRecords([firstID]) { _ in fatalError("Overlapping restore") }
            precondition(overlap == 0)
            return "Authorization cancelled"
        }
        precondition(interrupted == 0 && history.restoreIssue?.problem == .failed)
        precondition(!history.isRestoring && history.latestUndo == secondID && history.history.count == 2)

        let conflict = first[1].originalURL
        try Data([88]).write(to: conflict)
        let recovered = await history.restoreRecords([firstID, secondID], execute: simulate)
        precondition(recovered == 3 && history.restoreIssue?.problem == .conflict)
        precondition(history.restoreIssue?.paths == [conflict.path])
        precondition(history.latestUndo == firstID && history.history.count == 1 && read().history.count == 1)
        precondition(second.allSatisfy { manager.fileExists(atPath: $0.originalURL.path) })
        precondition(first.allSatisfy { manager.fileExists(atPath: $0.trashURL.path) })
        try manager.removeItem(at: conflict)

        if getuid() != 0 {
            let deny = first[1].originalURL.deletingLastPathComponent()
            try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: deny.path)
            let partial: Int
            do {
                defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: deny.path) }
                partial = await history.restoreRecords([firstID], execute: simulate)
            }
            precondition(partial == 1 && history.restoreIssue?.problem == .failed)
            precondition(history.history[0].fileCount == 2 && read().history[0].fileCount == 2)
            precondition(history.history[0].filePairs[0].original == first[1].originalURL.path)
        }

        let pending = history.history[0].fileCount
        let retried = await history.restoreRecords([firstID], execute: simulate)
        precondition(retried == pending && history.restoreIssue == nil)
        precondition(history.latestUndo == nil && history.history.isEmpty && read().history.isEmpty)
        for pair in first + second {
            let data = try Data(contentsOf: pair.originalURL)
            precondition(data == Data(pair.originalURL.path.utf8))
        }

        let missing = try add("Missing")
        try manager.removeItem(at: missing[0].trashURL)
        let noFiles = await history.restoreRecords([history.latestUndo!], execute: simulate)
        precondition(noFiles == 0 && history.restoreIssue?.problem == .missing)
        precondition(history.restoreIssue?.paths == [missing[0].trashURL.path])
        try manager.removeItem(at: missing[0].trashURL.deletingLastPathComponent())
        history.refreshAvailability()
        precondition(!history.isRecordValid(history.history[0]))
        history.cleanupStaleEntries()
        precondition(history.history.isEmpty && history.latestUndo == nil)
        history.addRecord(appName: "Unrelated", bundleFolderPath: directory.path,
                          filePairs: [(first[0].originalURL.path, directory.appendingPathComponent("wrong").path)])
        precondition(history.history.isEmpty)
        // Test aliases on paths owned by this test, with no actual Trash access.
        let alias = trash.appendingPathComponent("Check", isDirectory: true)
        try manager.createDirectory(at: alias, withIntermediateDirectories: false)
        let item = alias.appendingPathComponent("check")
        try Data([3]).write(to: item)
        let canonical = ScanPath.key(alias.path)
        let original = directory.appendingPathComponent("restored-alias")
        for invalid in ["../other", "extra/../check", "./check", "nested/check", "/check"] {
            history.addRecord(appName: "Invalid", bundleFolderPath: canonical,
                              filePairs: [(original.path, canonical + "/" + invalid)])
        }
        history.addRecord(appName: "Invalid", bundleFolderPath: canonical,
                          filePairs: [(directory.path + "/../elsewhere", item.path)])
        precondition(history.history.isEmpty)
        history.addRecord(appName: "Alias", bundleFolderPath: canonical,
                          filePairs: [(ScanPath.key(original.path), item.path)])
        precondition(read().history.count == 1 && history.latestUndo != nil)
        let restoredAlias = await history.restoreRecords([history.latestUndo!], execute: simulate)
        let bytes = try Data(contentsOf: original)
        precondition(restoredAlias == 1 && bytes == Data([3]) && read().history.isEmpty)
        print("PASS: async restore, cancelled authorization, path aliases, conflicts, persisted retry and missing files")
    }
}
