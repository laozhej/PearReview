// Modified for the personal Pear Review build on 2026-12-30.
// Pure layout and search tests. No application launch or saved preferences.
import Foundation

enum SidebarTests {
    private struct Row: FuzzySearchable {
        let searchableString: String
    }

    static func historyAndPreferences() throws {
        var pages = NavigationHistory<Int>()
        precondition(!pages.canGoBack && !pages.canGoForward)
        for id in [1, 2, 2, 3, 2, 4] { pages.visit(id) }
        precondition(pages.goBack() == 2)
        pages.visit(2)
        precondition(pages.goBack() == 3 && pages.goForward() == 2)
        precondition(pages.goForward() == 4 && pages.goForward() == nil)
        pages.prune { $0 != 3 }
        precondition(pages.goBack() == 2 && pages.goBack() == 1 && !pages.canGoBack)
        pages.visit(5)
        precondition(!pages.canGoForward)
        pages.prune { $0 != 5 }
        pages.visit(1)
        precondition(pages.current == 1 && !pages.canGoBack)
        for item in 2...200 { pages.visit(item) }
        for _ in 0..<60 { precondition(pages.goBack() != nil) }
        precondition(!pages.canGoBack && pages.current == 140)
        var independent = NavigationHistory<String>()
        independent.visit("General")
        independent.visit("Folders")
        precondition(independent.goBack() == "General" && pages.current == 140)
        precondition(SidebarPreferences.width(nil, in: 220...248) == 248)
        precondition(SidebarPreferences.width(.nan, in: 300...400) == 300)
        for unit in SudoCacheTimeout.TimeUnit.allCases {
            for value in [Int.min, -1, 0, 1000, Int.max] {
                let timeout = SudoCacheTimeout(value: value, unit: unit)
                precondition(timeout.seconds == 0)
                precondition(SudoCacheTimeout.range.contains(timeout.bounded.value))
            }
            for value in [1, 5, 999] {
                let timeout = SudoCacheTimeout(value: value, unit: unit)
                let copy = try JSONDecoder().decode(SudoCacheTimeout.self, from: JSONEncoder().encode(timeout))
                precondition(copy == timeout && timeout.seconds > 0 && copy.bounded == copy)
            }
        }
        print("PASS: independent navigation, back and forward history, pruning, narrow split widths and timeout limits")
    }

    static func run() {
        let range: ClosedRange<CGFloat> = 240...640
        for width in [nil, 0, -10, .nan, .infinity] as [Double?] {
            precondition(SidebarPreferences.width(width, in: range) == 265)
        }
        precondition(SidebarPreferences.limits(range, available: 100, minimumDetail: 320) == range)
        precondition(SidebarPreferences.limits(range, available: 900 - 288, minimumDetail: 320) == 240...292)
        precondition(SidebarPreferences.limits(range, available: 1245 - 288, minimumDetail: 320) == 240...637)
        precondition(SidebarPreferences.limits(range, available: 900, minimumDetail: 460) == 240...440)
        precondition(SidebarPreferences.width(100, in: range) == 240)
        precondition(SidebarPreferences.width(350.3, in: range) == 350)
        precondition(SidebarPreferences.width(900, in: range) == 640)
        precondition(!AppListLayout.automatic.usesGrid(width: 316))
        precondition(AppListLayout.automatic.usesGrid(width: 317))
        precondition(!AppListLayout.list.usesGrid(width: 640))
        precondition(AppListLayout.grid.usesGrid(width: 240))
        precondition(FuzzyQuery("海豚").score(in: "小海豚") == 3)
        precondition(FuzzyQuery("工箱").score(in: "工具箱") == 2)
        precondition(FuzzyQuery("工箱").score(in: "海豚") == 0)
        precondition(FuzzyQuery("？").score(in: "工具箱") == 0)
        precondition(FuzzyQuery("ＣｆＥ").score(in: "Café") == 4)
        precondition(FuzzyQuery("Café").score(in: "Cafe\u{301}") == 10)
        precondition(FuzzyQuery("👩‍💻").score(in: "👩‍💻工具") == 1)
        precondition(FuzzyQuery("abc").score(in: "ab") == 0)
        precondition(FuzzyQuery("ab").score(in: "ba") == 0)
        precondition(FuzzyQuery("Ｃｅｄａｒ　Fixture").score(in: "Cedar Fixture") == 91)
        precondition(FuzzyQuery("照片　整理").score(in: "照片\u{00A0}整理") == 15)
        precondition(FuzzyQuery("Café   Notes").score(in: "Cafe\tNotes") == 55)
        precondition(FuzzyQuery("A B").score(in: "AB") == 0)
        let names = ["工具 10", "工具 100", "工具 2", "工具 02"]
        precondition(names.sorted(by: AppNameOrder.ascending) == ["工具 02", "工具 2", "工具 10", "工具 100"])
        let apps = ["A Bridge", "Abc", "AB", "A"].map(Row.init)
        precondition(apps.fuzzySearch(query: "Ab").map(\.searchableString) == ["Abc", "AB", "A Bridge"])
        print("PASS: sidebar width, automatic and explicit layouts, multilingual search and stable relevance")
    }

    @MainActor
    static func checkDelivery() async throws {
        let progress = Progress(totalUnitCount: -1)
        var received: [[Int]] = []
        let stream = AppListDelivery<Int>(progress: progress) { received.append($0) }
        stream.append([])
        stream.append([0])
        precondition(received == [[0]])
        for index in 1..<500 { stream.append([index]) }
        precondition(received.count == 1)
        stream.finish()
        stream.append([500])
        stream.finish()
        precondition(received.count == 2 && received.flatMap { $0 } == Array(0..<500))

        let next = AppListDelivery<Int>(progress: progress) { received.append($0) }
        next.append([501])
        next.append([502])
        progress.cancel()
        next.append([503])
        try await Task.sleep(for: .milliseconds(90))
        next.finish()
        precondition(received.count == 3 && received.last == [501])
        print("PASS: streaming first row, 500 rapid arrivals in two deliveries, final flush and cancellation")
    }
}
