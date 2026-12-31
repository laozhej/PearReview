// Personal Pear Review additions. Run from scripts/check-macos27.sh.
import Foundation

enum FileReviewTests {
    static func run(in root: URL) {
        let bundle = root.appendingPathComponent("Cedar Fixture.app")
        let cache = root.appendingPathComponent("Library/Caches/org.example.Cedar")
        let prefs = root.appendingPathComponent("Library/Preferences/org.example.Cedar.plist")
        let support = root.appendingPathComponent("Library/Application Support/org.example.Cedar")
        let trashed = root.appendingPathComponent(".Trash/old.app")
        let removed = root.appendingPathComponent("stale")
        let files = [bundle, cache, support, prefs, trashed]
        let targets = Set([bundle, cache, support, prefs])
        func review(_ query: String, _ selection: Set<URL>) -> FileReviewSelection {
            FileReviewSelection(files: files, query: query, selected: selection)
        }

        let blank = review("", [])
        precondition(!blank.allSelected && blank.removalTargets == nil)
        precondition(blank.toggling() == targets && !blank.selectable.contains(trashed))
        let all = review("", targets)
        precondition(all.allSelected && all.toggling().isEmpty && all.removalTargets == targets)
        let filtered = review("  caCHes ", [bundle])
        precondition(filtered.visible == [cache] && filtered.hiddenCount == 1)
        precondition(filtered.visibleSelection.isEmpty && !filtered.allSelected)
        precondition(filtered.removalTargets == nil && filtered.toggling() == [bundle, cache])
        let two = review("Caches", filtered.toggling())
        precondition(two.allSelected && two.removalTargets == nil && two.toggling() == [bundle])
        precondition(review("", two.toggling()).removalTargets == [bundle])
        precondition(review("Caches", [cache]).removalTargets == [cache])
        precondition(review("does-not-match", targets).hiddenCount == 4)
        precondition(review("does-not-match", []).removalTargets == nil)
        precondition(review("Library", [bundle]).toggling([cache, prefs, bundle, trashed]) == [bundle, cache, prefs])
        precondition(review("Library", targets).toggling([support, cache]) == [bundle, prefs])
        precondition(review("", [removed, cache]).removalTargets == nil)
        precondition(review("", [trashed]).removalTargets == nil)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for folder in ["/", "/tmp", "/private/tmp/", "/Users", "/Users/Other", "/Volumes/External",
                       "/Applications", "/System/Library", home, home + "/Documents", home + "/library/caches",
                       home + "/Library/Application Support"] {
            precondition(!FileReviewSelection.canSelect(URL(fileURLWithPath: folder)))
        }
        precondition(FileReviewSelection.canSelect(URL(fileURLWithPath: home + "/Documents/report.txt")))
        precondition(FileReviewSelection.permits([prefs], files: files, query: "PLIST", selected: [prefs]))
        precondition(!FileReviewSelection.permits([prefs], files: files, query: "Caches", selected: [prefs]))
        precondition(!FileReviewSelection.permits([prefs], files: files, query: "", selected: [prefs, cache]))
        precondition(!FileReviewSelection.permits([prefs], files: [cache], query: "", selected: [prefs]))
        let protected = FileReviewSelection(files: files, query: "", selected: [], individual: [cache, support])
        precondition(protected.toggling() == [bundle, prefs])
        precondition(protected.toggling([cache, support]).isEmpty)
        let manual = FileReviewSelection(files: files, query: "", selected: [cache], individual: [cache, support])
        precondition(manual.toggling() == [cache, bundle, prefs] && manual.removalTargets == [cache])
        precondition(manual.toggling([cache, support]).isEmpty)
        let checked = FileReviewSelection(files: files, query: "", selected: [cache, prefs, bundle], individual: [cache, support])
        precondition(checked.allSelected && checked.toggling().isEmpty)
        let names = [bundle: "雪松清理工具"]
        let byName = FileReviewSelection(files: files, query: "雪松", selected: [bundle], names: names)
        precondition(byName.visible == [bundle] && byName.removalTargets == [bundle])
        precondition(FileReviewSelection.permits([bundle], files: files, query: "雪松",
                                                  selected: [bundle], names: names))
        let sizes: [URL: Int64] = [bundle: 648, cache: 57, support: 57, prefs: 235]
        let complete = FileReviewTotal(targets, sizes: sizes, unknown: [])
        precondition(complete.bytes == 997 && !complete.partial)
        let lowerBound = FileReviewTotal(targets, sizes: sizes, unknown: [support])
        precondition(lowerBound.bytes == 940 && lowerBound.partial && lowerBound.text != complete.text)
        let unavailable = FileReviewTotal([removed], sizes: sizes, unknown: [])
        let emptyFile = FileReviewTotal([cache], sizes: [cache: 0], unknown: [])
        precondition(unavailable.partial && !emptyFile.partial && unavailable.text != emptyFile.text)
        print("PASS: visible selections, search, grouped edits, Trash exclusions and stale removal requests")
    }
}
