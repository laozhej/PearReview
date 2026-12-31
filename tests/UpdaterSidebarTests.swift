// Synthetic sidebar data only. No update checks, network calls or user preferences.
import Foundation

enum UpdaterSidebarTests {
    private struct App: Identifiable, FuzzySearchable {
        let id: Int
        let searchableString: String
    }

    static func run() {
        let defaults: Set<String> = ["Current", "Unsupported"]
        var filter = SidebarListFilter()
        precondition(filter.collapsedIDs(from: Data(), defaults: defaults) == defaults)
        precondition(filter.collapsedIDs(from: Data([0xff]), defaults: defaults) == defaults)
        guard let saved = filter.updateCollapsedIDs(["Current", "Sparkle"]),
              let expanded = filter.updateCollapsedIDs([]) else {
            preconditionFailure("Unfiltered disclosure changes must persist")
        }
        precondition(filter.collapsedIDs(from: expanded, defaults: defaults).isEmpty)

        let apps = [
            App(id: 1, searchableString: "工具箱"),
            App(id: 2, searchableString: "Edit Notes"),
            App(id: 3, searchableString: "工具箱"),
            App(id: 4, searchableString: "Café")
        ]
        func section(_ query: String, scanning: Bool = false) -> SidebarListCategory<App>? {
            SidebarListCategory(id: "Current", items: apps, isScanning: scanning, matching: query)
        }

        let empty: [App] = []
        precondition(SidebarListCategory(id: "App Store", items: empty, isScanning: false, matching: "") == nil)
        precondition(SidebarListCategory(id: "App Store", items: empty, isScanning: true, matching: "") != nil)

        filter.text = "  工箱  "
        let matches = section(filter.query)
        precondition(matches?.items.map(\.id) == [1, 3])
        precondition(matches?.shows(2, collapsed: []) == false)
        precondition(matches?.shows(3, collapsed: []) == true)
        precondition(filter.collapsedIDs(from: saved, defaults: defaults).isEmpty)
        precondition(filter.updateCollapsedIDs(["Current"]) == nil)
        let temporary = filter.collapsedIDs(from: saved, defaults: defaults)
        precondition(temporary == ["Current"] && matches?.shows(1, collapsed: temporary) == false)

        filter.text = "EN"
        precondition(filter.collapsedIDs(from: saved, defaults: defaults).isEmpty)
        precondition(section(filter.query)?.items.map(\.id) == [2])
        precondition(section("Ｃfe")?.items.map(\.id) == [4])
        precondition(section("NoSuchApp") == nil)
        precondition(section("NoSuchApp", scanning: true)?.items.isEmpty == true)

        filter.text = "  "
        let restored = filter.collapsedIDs(from: saved, defaults: defaults)
        precondition(restored == ["Current", "Sparkle"])
        precondition(section(filter.query)?.items.count == apps.count)
        precondition(section(filter.query)?.shows(3, collapsed: restored) == false)
        print("PASS: updater identity, filtered selections, source scanning and persistent disclosures")
    }
}
