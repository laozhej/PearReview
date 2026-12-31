// Personal Pear Review additions. Updated 2026-12-29. Run from scripts/check-macos27.sh.
import Foundation
import Darwin

enum FileSearchAccuracyTests {
    @MainActor
    static func run(in work: URL) async throws {
        let fm = FileManager.default
        let root = work.appendingPathComponent("Finder", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let nested = root.appendingPathComponent("dev", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let hidden = root.appendingPathComponent(".private", isDirectory: true)
        try fm.createDirectory(at: hidden, withIntermediateDirectories: true)
        let one = root.appendingPathComponent("今日-ONE.PDF")
        try Data([1, 2, 3]).write(to: one)
        try Data().write(to: nested.appendingPathComponent("Second.pdf"))
        try Data().write(to: hidden.appendingPathComponent("Hidden.pdf"))
        try Data().write(to: root.appendingPathComponent(".secret.pdf"))
        for i in 0..<260 { try Data([4]).write(to: root.appendingPathComponent("entry-\(i).log")) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func moment(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
        }
        func dateMatches(_ mode: DateFilterType, _ value: Date, _ end: Date?, _ actual: Date) throws -> Bool {
            let query = try FileSearchQuery([.date(mode, value, end)], caseSensitive: false,
                                            searchType: .filesOnly, calendar: calendar)
            var values = URLResourceValues()
            values.contentModificationDate = actual
            values.creationDate = actual
            return query.matches(values, directory: false) { fatalError("Date search touched Finder comments") }
        }
        for mode in [DateFilterType.createdBetween, .modifiedBetween] {
            let checks = try [moment(7, 0), moment(8, 23, 59), moment(9, 0)].map {
                try dateMatches(mode, moment(7, 14), moment(8, 9), $0)
            }
            precondition(checks == [true, true, false])
        }
        let before = try dateMatches(.createdBefore, moment(8, 13), nil, moment(8, 2))
        let after = try dateMatches(.modifiedAfter, moment(8, 13), nil, moment(9, 0))
        precondition(!before && after)
        let comment = try FileSearchQuery([.comment(.contains, "fixture"), .comment(.doesntContain, "error")],
                                          caseSensitive: false, searchType: .filesOnly)
        var readCount = 0
        precondition(comment.matches(URLResourceValues(), directory: false) { readCount += 1; return "Fixture note" })
        precondition(readCount == 1 && !comment.keys.contains(.tagNamesKey))

        precondition(FileSearchQuery.bytes(" 2 ", unit: 1_024) == 2_048)
        precondition(FileSearchQuery.bytes("-1", unit: 1_024) == nil)
        precondition(FileSearchQuery.bytes(String(Int64.max), unit: 1_048_576) == nil)
        let engine = FileSearchEngine()
        func search(_ filters: [FilterType], recursive: Bool = true, hidden: Bool = false,
                    sensitive: Bool = false, type: SearchType = .filesOnly, folder: URL? = nil,
                    roots: [String]? = nil) async
            -> (names: [String], batches: [Int], issues: [FileScanIssue]) {
            var names: [String] = []
            var batches: [Int] = []
            return await withCheckedContinuation { continuation in
                engine.search(rootPaths: roots ?? folder.map { [$0.path] } ?? [root.path, root.path + "/"], filters: filters,
                              includeSubfolders: recursive, includeHiddenFiles: hidden, caseSensitive: sensitive,
                              searchType: type, excludeSystemFolders: true, onBatchFound: { values in
                    batches.append(values.count)
                    names += values.map(\.name)
                }, completion: { issues in continuation.resume(returning: (names, batches, issues)) })
            }
        }

        let pdf: [FilterType] = [.fileExtension(.includes, " .pdf, .md ")]
        let byName = FilterType.includingName("  今日-one ", in: pdf)
        precondition(FilterType.includingName("今日-one", in: byName) == byName)
        precondition(FilterType.includingName(" \n ", in: pdf) == pdf)
        let composed = await search(byName)
        let exactCase = await search(byName, sensitive: true)
        let conflicting = await search(FilterType.includingName("entry-", in: pdf))
        precondition(composed.names == [one.lastPathComponent] && exactCase.names.isEmpty && conflicting.names.isEmpty)
        print("PASS: quick name search, additional criteria, whitespace, case sensitivity and duplicate filters")
        let base = await search(pdf)
        precondition(Set(base.names) == [one.lastPathComponent, "Second.pdf"] && base.names.count == 2 && base.issues.isEmpty)
        let only = await search(pdf, recursive: false)
        precondition(only.names == [one.lastPathComponent])
        let sensitive = await search(pdf, sensitive: true)
        precondition(sensitive.names == ["Second.pdf"])
        let all = await search(pdf, hidden: true)
        precondition(all.names.count == 4)
        let exact = await search([.name(.regex, "^今日-one[.]pdf$"), .size(.equals, 3, nil)])
        precondition(exact.names == [one.lastPathComponent])
        let bad = await search([.name(.regex, "[")])
        precondition(bad.names.isEmpty && bad.issues.count == 1)
        let backwards = await search([.date(.createdBetween, moment(9, 0), moment(7, 0))])
        precondition(backwards.issues.count == 1)
        let folders = await search([.kind(.folder)], type: .foldersOnly)
        precondition(folders.names == ["dev"])
        let tagged = work.appendingPathComponent("Metadata", isDirectory: true)
        try fm.createDirectory(at: tagged, withIntermediateDirectories: true)
        let document = tagged.appendingPathComponent("Report.md")
        try Data([1, 2, 3]).write(to: document)
        let alias = tagged.appendingPathComponent("Link")
        try fm.createSymbolicLink(at: alias, withDestinationURL: document)
        try fm.createDirectory(at: tagged.appendingPathComponent("Sample.app"), withIntermediateDirectories: true)
        func metadata(_ key: String, _ value: Any) throws -> Bool {
            let data = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
            return data.withUnsafeBytes { setxattr(document.path, key, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) == 0 }
        }
        if try metadata("com.apple.metadata:kMDItemFinderComment", "Review in 会议"),
           try metadata("com.apple.metadata:_kMDItemUserTags", ["Blue\n4", "苹果\n0"]) {
            let tagSearch = await search([.tags(.hasAllOfTags, "  blue, 苹果 ")], folder: tagged)
            precondition(tagSearch.names == ["Report.md"], "Tags on the destination leaked to \(tagSearch.names)")
            let comments = await search([.comment(.contains, "会议"), .comment(.doesntContain, "done")], folder: tagged)
            precondition(comments.names == ["Report.md"])
            let wrongCase = await search([.tags(.hasTag, "blue")], sensitive: true, folder: tagged)
            precondition(wrongCase.names.isEmpty)
        } else {
            print("SKIP: Finder metadata unavailable on this volume")
        }
        let aliasSearch = await search([.kind(.alias)], folder: tagged)
        let fileSearch = await search([.kind(.file)], folder: tagged)
        let packageSearch = await search([.kind(.package)], type: .filesAndFolders, folder: tagged)
        precondition(aliasSearch.names == ["Link"] && fileSearch.names == ["Report.md"])
        precondition(packageSearch.names == ["Sample.app"])
        let hop = work.appendingPathComponent("Finder-hop")
        try fm.createSymbolicLink(at: hop, withDestinationURL: root)
        let indirect = await search(pdf, folder: hop.appendingPathComponent("dev", isDirectory: true))
        let overlapping = await search(pdf, roots: [nested.path, root.path])
        let reverse = await search(pdf, roots: [root.path, nested.path + "/"])
        let repeated = await search(pdf, roots: [root.path + "//dev", nested.path, root.path])
        let crossed = await search(pdf, roots: [root.path + "/dev/../dev"])
        let subfolders = await search([.kind(.folder)], type: .foldersOnly, roots: [nested.path, root.path])
        let independent = await search(pdf, recursive: false, roots: [root.path, nested.path])
        let explicitHidden = await search(pdf, roots: [root.path, hidden.path])
        let expected = base.names.sorted()
        precondition(indirect.names.isEmpty && indirect.issues.count == 1 &&
                     overlapping.names.sorted() == expected && reverse.names.sorted() == expected,
                     "Linked parent returned \(indirect.names), overlapping roots returned \(overlapping.names) and \(reverse.names)")
        precondition(repeated.names.sorted() == expected && repeated.issues.isEmpty)
        precondition(crossed.names.isEmpty && crossed.issues.count == 1)
        precondition(subfolders.names == ["dev"] && subfolders.issues.isEmpty)
        precondition(independent.names.sorted() == expected)
        precondition(explicitHidden.names.sorted() == (expected + ["Hidden.pdf"]).sorted())
        let missing = await search([], folder: root.appendingPathComponent("missing"))
        precondition(missing.names.isEmpty && missing.issues.count == 1)
        let wrongType = await search([], folder: one)
        precondition(wrongType.issues.count == 1 && wrongType.names.isEmpty)
        let folderSize = await search([.size(.lessThan, 1, nil)], type: .foldersOnly)
        precondition(folderSize.issues.count == 1 && folderSize.names.isEmpty)
        let many = await search([.name(.startsWith, "entry-")])
        precondition(many.names.count == 260 && Set(many.names).count == 260)
        precondition(many.batches.first == 1 && many.batches.max()! <= 64 && many.batches.count < 30)
        func row(_ path: URL) -> FileSearchResult {
            FileSearchResult(url: path, name: path.lastPathComponent, type: "PDF", size: 1, dateModified: Date(),
                             isDirectory: false, identity: FileReviewIdentity(path))
        }
        let first = row(one)
        let second = row(nested.appendingPathComponent("Second.pdf"))
        let filter = FileSearchFilter()
        filter.update("今日", in: Array(repeating: first, count: 8_192))
        filter.update(" SECOND ", in: [first])
        filter.append([second])
        await filter.waitForResults()
        precondition(!filter.pending && filter.rows == [second])
        let review = FileSearchSelection(results: filter.rows, selected: [first.id])
        precondition(!review.mayEdit && review.hiddenCount == 1 && review.toggled == [first.id, second.id])
        let single = FileSearchSelection(results: filter.rows, selected: [second.id])
        precondition(single.mayEdit && single.toggled.isEmpty)
        let missingID = FileSearchResult(url: one, name: "Missing", type: "PDF", size: 3,
                                        dateModified: Date(), isDirectory: false, identity: nil)
        let mixed = FileSearchSelection(results: [first, missingID], selected: [first.id, missingID.id])
        precondition(mixed.all && !mixed.mayEdit && mixed.toggled == [missingID.id] && !mixed.permits(missingID.id))
        let visibleSize = await FileTreeSize.visibleSize(nested, identity: FileReviewIdentity(nested))
        let wrongSize = await FileTreeSize.visibleSize(nested, identity: first.identity)
        precondition(visibleSize == 0 && wrongSize == nil)
        filter.update("Finder/dev", in: [first, second])
        await filter.waitForResults()
        precondition(filter.rows == [second])
        filter.update("No matches", in: [first, second])
        filter.update("", in: [first, second])
        precondition(!filter.pending && filter.visible(in: [first, second]) == [first, second])
        let collision = root.appendingPathComponent("taken.txt")
        try Data([1]).write(to: collision)
        for invalid in ["../escape", " ", ".", "..", "taken.txt"] {
            do { _ = try first.renamed(to: invalid); preconditionFailure("Unsafe rename") } catch {}
        }
        let renamed = try first.renamed(to: "it's a $sample.txt")
        precondition(renamed.type == "TXT" && renamed.id == first.id && FileReviewIdentity(renamed.url) == first.identity)
        try Data([9]).write(to: one)
        do { _ = try first.renamed(to: "wrong"); preconditionFailure("Replaced item") } catch {}
        var stale = 0
        engine.search(rootPaths: [root.path], filters: [], includeSubfolders: true, includeHiddenFiles: true,
                      caseSensitive: false, searchType: .filesOnly, excludeSystemFolders: false,
                      onBatchFound: { _ in stale += 1 }, completion: { _ in stale += 1 })
        engine.stop()
        let next = await search([.name(.equals, one.lastPathComponent)])
        precondition(stale == 0 && next.names == [one.lastPathComponent] && next.issues.isEmpty)
        // Replacing an in-flight search from its first UI callback must
        // suppress all later batches and the original completion.
        for generation in 0..<25 {
            let target = "entry-\(generation).log"
            let replacement: [String] = await withCheckedContinuation { continuation in
                var switched = false
                engine.search(rootPaths: [root.path], filters: [], includeSubfolders: true, includeHiddenFiles: true,
                              caseSensitive: false, searchType: .filesOnly, excludeSystemFolders: true, onBatchFound: { _ in
                    guard !switched else { stale += 1; return }
                    switched = true
                    var output = [String]()
                    engine.search(rootPaths: [root.path], filters: [.name(.equals, target)], includeSubfolders: true,
                                  includeHiddenFiles: false, caseSensitive: true, searchType: .filesOnly,
                                  excludeSystemFolders: true, onBatchFound: { output += $0.map(\.name) },
                                  completion: { issues in
                        precondition(issues.isEmpty)
                        continuation.resume(returning: output)
                    })
                }, completion: { _ in stale += 1 })
            }
            precondition(replacement == [target] && stale == 0)
        }
        try checkPlugin(in: work)
        print("PASS: file search date boundaries and DST, extensions, regex, Finder tags/comments, aliases, 25 replacements, safe rename and plug-in data")
    }

    private static func checkPlugin(in work: URL) throws {
        let fm = FileManager.default
        let home = work.appendingPathComponent("Plugin Home", isDirectory: true)
        let apps = home.appendingPathComponent("Applications", isDirectory: true)
        let installed = apps.appendingPathComponent("Live.app", isDirectory: true)
        let plugin = home.appendingPathComponent("EQ+.vst3", isDirectory: true)
        let caches = home.appendingPathComponent("Library/Caches", isDirectory: true)
        let prefs = home.appendingPathComponent("Library/Preferences", isDirectory: true)
        for (url, id) in [(installed, "org.example.Live"), (plugin, "org.example.EQPlus")] {
            let contents = url.appendingPathComponent("Contents", isDirectory: true)
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id],
                                                          format: .binary, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
        }
        for dir in [prefs, caches, home.appendingPathComponent("Documents/EQ+"),
                    caches.appendingPathComponent("EQ+"), caches.appendingPathComponent("EQ+Pro"),
                    caches.appendingPathComponent("org.example.EQPlus.beta"),
                    caches.appendingPathComponent("org.example.EQPlus/.git")] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let expected = prefs.appendingPathComponent("org.example.EQPlus.plist")
        try Data().write(to: expected)
        func scan(_ stop: Progress, _ ignored: [String] = []) -> PluginDataScan {
            PluginDataScan.find(plugin, identifier: nil, appRoots: [apps.path], exclusions: ignored,
                                cancellation: stop, home: home.path, includeSystem: false)
        }
        let stop = Progress(totalUnitCount: -1)
        let found = scan(stop)
        precondition(found.problems.isEmpty && found.plugin != nil)
        precondition(Set(found.files.map(\.name)) == ["EQ+", expected.lastPathComponent] && found.files.count == 2)
        precondition(scan(stop, [expected.path]).files.map(\.name) == ["EQ+"])
        stop.cancel()
        precondition(scan(stop).files.isEmpty)
    }
}
