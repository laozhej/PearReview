// Personal Pear Review additions. Run from scripts/check-macos27.sh.
import Darwin
import Foundation

enum ScanPerformanceTests {
    static func run(in root: URL) throws {
        let ranked = AppListSizePlan(hints: [0, 20, 10, 20, 30])
        let rankedIndices = (0..<5).compactMap { _ in ranked.next() }
        precondition(rankedIndices == [4, 1, 3, 2, 0] && ranked.next() == nil)
        let gib: Int64 = 1_073_741_824
        let sizes: [Int64] = [0, gib, gib * 3, gib * 3, 1]
        for (cores, workers) in [(1, 1), (4, 2), (8, 2), (12, 3), (18, 4), (64, 4)] {
            let ranked = AppListSizePlan(hints: sizes, processors: cores)
            precondition(ranked.workers == workers)
            let split = sizes.indices.filter { ranked.work(for: $0) == .largeAppList }
            precondition(split == (cores >= 12 ? [2] : []))
            let small = AppListSizePlan(hints: [gib - 1], processors: cores)
            precondition(small.workers == 1 && small.work(for: 0) == .appList)
            for count in [0, 1, 2, 6, 7, 13, 85, 501] {
                for hints in [Array(repeating: Int64(0), count: count), (0..<count).map { Int64($0 % 5) }] {
                    let plan = AppListSizePlan(hints: hints, processors: cores)
                    precondition(plan.workers == min(workers, count))
                    var seen: [Int] = []
                    let guardLock = NSLock()
                    DispatchQueue.concurrentPerform(iterations: plan.workers) { _ in
                        while let index = plan.next() { guardLock.withLock { seen.append(index) } }
                    }
                    precondition(seen.sorted() == Array(0..<count))
                }
            }
        }
        let fm = FileManager.default
        let folder = root.appendingPathComponent("list-cache", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let cache = ScanDirectory.Cache()
        typealias Output = (names: [String: Bool], issues: [FileScanIssue])
        func list(_ directory: URL, afterFirst: (() -> Void)? = nil) -> Output {
            var names: [String: Bool] = [:]
            let issues = FileScanSession.collect(paths: [directory.path], timeout: 3) { _, session in
                ScanDirectory.read(directory, session: session, cache: cache) { entry in
                    names[entry.name] = entry.isDirectory
                    if names.count == 1 { afterFirst?() }
                }
            }
            return (names, issues)
        }

        let first = folder.appendingPathComponent("Company.Sample.plist")
        try Data([1]).write(to: first)
        let initial = list(folder)
        precondition(initial.names == ["Company.Sample.plist": false] && initial.issues.isEmpty)
        precondition(list(folder).names == initial.names)
        let storesListings = cache.hitCount == 1
        let second = folder.appendingPathComponent("New Name")
        try fm.moveItem(at: first, to: second)
        precondition(list(folder).names == ["New Name": false])
        try fm.createDirectory(at: first, withIntermediateDirectories: false)
        precondition(list(folder).names == ["New Name": false, "Company.Sample.plist": true])
        try fm.removeItem(at: second)
        precondition(list(folder).names == ["Company.Sample.plist": true])
        try fm.createSymbolicLink(at: second, withDestinationURL: root)
        precondition(list(folder).names == ["Company.Sample.plist": true])
        if storesListings {
            let extra = folder.appendingPathComponent("inserted")
            let changed = list(folder) { try! Data([1]).write(to: extra) }
            precondition(changed.issues.first?.kind == .other, "Mutation during cache replay was missed")
            precondition(list(folder).names["inserted"] == false)
        }

        // Installing an app or swapping the Applications directory during
        // an inventory walk must invalidate that snapshot, even without a cache.
        let inventory = root.appendingPathComponent("live-apps", isDirectory: true)
        try fm.createDirectory(at: inventory, withIntermediateDirectories: false)
        try Data().write(to: inventory.appendingPathComponent("existing"))
        for swap in [false, true] {
            var changed = false
            let issues = FileScanSession.collect(paths: [inventory.path], timeout: 3) { _, session in
                ScanDirectory.read(inventory, session: session, verifyInventory: true) { _ in
                    guard !changed else { return }
                    changed = true
                    if swap {
                        try! fm.moveItem(at: inventory, to: root.appendingPathComponent("old-apps"))
                        try! fm.createDirectory(at: inventory, withIntermediateDirectories: false)
                    } else {
                        try! fm.createDirectory(at: inventory.appendingPathComponent("Added.app"), withIntermediateDirectories: false)
                    }
                }
            }
            precondition(changed && issues.count == 1 && issues.first?.path == inventory.path,
                         "Owner directory mutation was missed")
        }

        // A different object at the same path must never inherit the old listing.
        let previous = root.appendingPathComponent("renamed-cache")
        try fm.moveItem(at: folder, to: previous)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        precondition(list(folder).names.isEmpty)
        try Data([7, 8]).write(to: first)
        precondition(list(folder).names == initial.names)
        if getuid() != 0 {
            try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
            let denied = list(folder)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            precondition(denied.names.isEmpty && denied.issues.first?.kind == .permission)
        }
        precondition(list(folder).names == initial.names)
        try fm.removeItem(at: folder)
        precondition(list(folder).names.isEmpty)
        try fm.createSymbolicLink(at: folder, withDestinationURL: previous)
        precondition(list(folder).names.isEmpty)

        let cancelledRoot = root.appendingPathComponent("aborted", isDirectory: true)
        try fm.createDirectory(at: cancelledRoot, withIntermediateDirectories: true)
        for i in 0..<6 {
            try Data().write(to: cancelledRoot.appendingPathComponent("child-\(i)"))
        }
        let before = cache.hitCount
        let incomplete = FileScanSession.collect(paths: [cancelledRoot.path], timeout: 0.08) { _, session in
            ScanDirectory.read(cancelledRoot, session: session, cache: cache) { _ in
                while session.isActive { Thread.sleep(forTimeInterval: 0.001) }
            }
        }
        precondition(incomplete.count == 1)
        precondition(list(cancelledRoot).names.count == 6 && cache.hitCount == before)

        let app = root.appendingPathComponent("Size Fixture.app", isDirectory: true)
        let nested = app.appendingPathComponent("Contents/Resources/目录", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let item = nested.appendingPathComponent("item")
        try Data(repeating: 3, count: 31).write(to: item)
        try Data([2, 4]).write(to: app.appendingPathComponent(".hidden"))
        precondition(FileTreeSize.measure(app) == 33)
        let task = BundleSizeRead(url: app, cancellation: Progress(totalUnitCount: -1))
        precondition(task.result() == 33)
        let stop = Progress(totalUnitCount: -1)
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let ready = FileDetailScan.read([app, item], cancellation: stop, timeout: 0.25) { url, token -> Int? in
            if url == app { return 33 }
            entered.signal()
            _ = release.wait(timeout: .now() + 5)
            precondition(token.isCancelled, "A timed-out size walk must be stopped")
            finished.signal()
            return 999
        }
        precondition(entered.wait(timeout: .now() + 1) == .success)
        precondition(ready.values == [app: 33] && ready.issues.count == 1
                     && ready.issues.first?.kind == .timedOut && ready.issues.first?.path == item.path)
        let replacement = FileDetailScan.read([item, item], cancellation: stop) { _, _ in 42 }
        precondition(replacement.issues.isEmpty && replacement.values == [item: 42])
        release.signal()
        precondition(finished.wait(timeout: .now() + 1) == .success)
        precondition(ready.values == [app: 33] && replacement.values == [item: 42])
        let cancel = Progress(totalUnitCount: -1)
        let cancelled = FileDetailScan.read([item], cancellation: cancel) { _, _ -> Int in
            cancel.cancel()
            return 9
        }
        precondition(cancelled.values.isEmpty && cancelled.issues.isEmpty)
        let originalDate = try app.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!
        try Data(repeating: 7, count: 4096).write(to: item)
        try fm.setAttributes([.modificationDate: originalDate], ofItemAtPath: app.path)
        precondition(FileTreeSize.measure(app) == 4098, "A nested rewrite left a stale bundle size")
        let hardLink = nested.appendingPathComponent("hard")
        try fm.linkItem(at: item, to: hardLink)
        let link = app.appendingPathComponent("back")
        try fm.createSymbolicLink(at: link, withDestinationURL: app)
        var info = stat()
        precondition(lstat(link.path, &info) == 0)
        precondition(FileTreeSize.measure(app) == 8194 + info.st_size)
        precondition(FileTreeSize.measure(link) == info.st_size)
        try fm.removeItem(at: hardLink)
        precondition(FileTreeSize.measure(app) == 4098 + info.st_size)
        let cancellation = Progress(totalUnitCount: -1)
        cancellation.cancel()
        precondition(FileTreeSize.measure(app, cancellation: cancellation) == nil)
        precondition(FileTreeSize.measure(hardLink) == nil)
        // An in-flight interactive result may satisfy an app-list walk of
        // that same path, never another app or a later measurement.
        let companion = root.appendingPathComponent("Other Size Fixture.app", isDirectory: true)
        try fm.createDirectory(at: companion, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 785).write(to: companion.appendingPathComponent("payload"))
        for i in 0..<640 {
            try fm.linkItem(at: item, to: nested.appendingPathComponent("size-link-\(i)"))
        }
        let expectedBytes = 4098 + info.st_size + 640 * 4096
        DispatchQueue.concurrentPerform(iterations: 24) { i in
            let url = i.isMultiple(of: 3) ? companion : app
            let expected: Int64 = url == companion ? 785 : expectedBytes
            let work: FileTreeSize.Work = i.isMultiple(of: 2) ? .review : .appList
            precondition(FileTreeSize.measure(url, work: work) == expected)
        }
        try Data([4, 3, 2, 1]).write(to: item)
        let afterEdit = Int64(2 + 641 * 4) + info.st_size
        precondition(FileTreeSize.measure(app, work: .appList) == afterEdit)
        precondition(FileTreeSize.measure(app, work: .review) == afterEdit)
        precondition(FileTreeSize.measure(app, cancellation: cancellation, work: .appList) == nil)
        precondition(FileTreeSize.measure(app, cancellation: cancellation, work: .review) == nil)
        // Exercise both sides of the depth-four split. An empty subtree,
        // hard links in separate subtrees and a symlink loop must agree with
        // the serial walk. A failed subtree makes the entire size unknown.
        var added: Int64 = 0
        var branches: [URL] = []
        for i in 0..<15 {
            let branch = nested.appendingPathComponent("子目录 \(i)", isDirectory: true)
            try fm.createDirectory(at: branch, withIntermediateDirectories: false)
            branches.append(branch)
            if i == 0 { continue }
            try Data(repeating: 1, count: i).write(to: branch.appendingPathComponent("value"))
            try fm.linkItem(at: item, to: branch.appendingPathComponent("link"))
            added += Int64(i + 4)
        }
        let loop = branches[2].appendingPathComponent("loop")
        try fm.createSymbolicLink(at: loop, withDestinationURL: app)
        var loopInfo = stat()
        precondition(lstat(loop.path, &loopInfo) == 0)
        added += loopInfo.st_size
        let expectedTree = afterEdit + added
        precondition(FileTreeSize.measure(app) == expectedTree)
        precondition(FileTreeSize.measure(app, work: .review) == expectedTree)
        precondition(FileTreeSize.measure(app, cancellation: cancellation, work: .largeAppList) == nil)
        DispatchQueue.concurrentPerform(iterations: 24) { i in
            let work: FileTreeSize.Work = i.isMultiple(of: 2) ? .review : .largeAppList
            precondition(FileTreeSize.measure(app, work: work) == expectedTree)
        }
        if getuid() != 0 {
            try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: branches[4].path)
            let unknown = FileTreeSize.measure(app, work: .review)
            let listSize = FileTreeSize.measure(app, work: .largeAppList)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: branches[4].path)
            precondition(unknown == nil && listSize == nil)
            precondition(FileTreeSize.measure(app, work: .review) == expectedTree)
        }
        print("PASS: balanced list scheduling, directory changes, access checks, partial reads, nested sizes, links and cancellation (cache hits: \(cache.hitCount))")
    }
}
