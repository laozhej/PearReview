// Modified for the personal Pear Review build on 2026-12-29.
// Personal Pear Review additions. Distributed under LICENSE.md.
// Pure in-memory fixtures. No preference domains, file panels or system services.

import Foundation

enum SettingsBackupTests {
    static func run() throws {
        let backup = SettingsBackup(
            pageIDs: [0, 1, 2], sensitivities: [0, 1, 2], appSortOptions: [0, 1],
            fileSortOptions: ["name", "path", "size"], updateCategories: ["Current", "Unsupported"]
        )
        let animation = "settings.interface.animationEnabled"
        let timeout = "settings.general.sudoCacheTimeout"
        let hidden = "settings.interface.hiddenPages"
        let startup = "settings.interface.startupView"
        let colors = "settings.interface.customDarkColors"
        let sources = "settings.updater.sources"
        let display = "settings.updater.display"
        let categories = "settings.updater.collapsedCategories"
        let layout = "settings.interface.appListLayout"
        let level = "settings.general.searchSensitivity"
        let appSort = "settings.general.selectedSortAppsList"
        let fileSort = "settings.general.selectedSort"
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let duration = SudoCacheTimeout(value: 17, unit: .hours)
        let settings: [String: Any] = [
            animation: true, timeout: try encoder.encode(duration), hidden: try encoder.encode([2]),
            startup: 1, colors: "#111111, #112233, #fF9933, #ffeea1, #ddee00",
            sources: UpdaterSourcesSettings.defaultEncoded(), display: UpdaterDisplaySettings.defaultEncoded(),
            categories: try encoder.encode(["Current"]), layout: "grid", level: 2, appSort: 0, fileSort: "path"
        ]
        let privateValues: [String: Any] = [
            "NSGlobalDomain": true, "AppleLanguages": ["fr"], "settings.unknown": false,
            "settings.folders.apps": ["/private/local-folder"], "settings.folders.zombie": ["local-keyword"],
            "settings.general.zombie.associations": Data("local-path".utf8),
            "settings.brew.autoUpdateEnabled": true, "settings.general.cli": true,
            "settings.sentinel.enable": true, "settings.general.deepLevelAlertShown": true,
            "settings.updater.ignoredAppsData": Data("local-app".utf8)
        ]
        let exported = try backup.export(settings.merging(privateValues) { _, new in new })
        let json = try JSONSerialization.jsonObject(with: exported) as! [String: Any]
        precondition(Set(json.keys) == Set(settings.keys))
        precondition(json[hidden] as? [Int] == [2] && json[timeout] is [String: Any])
        let restored = try backup.preview(exported)
        precondition(restored.entryCount == settings.count && restored.values.count == settings.count)
        let restoredTimeout = try decoder.decode(SudoCacheTimeout.self, from: restored.values[timeout] as! Data)
        precondition(restoredTimeout == duration)
        for key in [sources, display, categories, hidden, timeout] {
            let result = try JSONSerialization.jsonObject(with: restored.values[key] as! Data) as! NSObject
            precondition(result.isEqual(json[key]))
        }

        let legacy = Data(#"{"settings.interface.animationEnabled":false,"settings.general.searchSensitivity":1,"settings.general.cli":true,"settings.folders.apps":["/"],"OtherApp":true}"#.utf8)
        let imported = try backup.preview(legacy)
        precondition(imported.entryCount == 5 && imported.values.count == 2)
        precondition(imported.values[animation] as? Bool == false && imported.values[level] as? Int == 1)
        let emptyDefaultBackup = try backup.export([hidden: Data(), animation: true])
        let defaults = try backup.preview(emptyDefaultBackup)
        precondition(defaults.entryCount == 1 && defaults.values[hidden] == nil)
        let extra = try backup.preview(Data(#"{"settings.general.sudoCacheTimeout":{"unit":"Days","value":1,"unexpected":"extra"}}"#.utf8))
        let sanitized = try JSONSerialization.jsonObject(with: extra.values[timeout] as! Data) as! [String: Any]
        precondition(sanitized.count == 2 && sanitized["unexpected"] == nil)

        func rejected(_ data: Data, _ problem: SettingsBackup.Problem, current: [String: Any] = [:]) {
            do {
                _ = try backup.preview(data, current: current)
                preconditionFailure("Must reject invalid settings before writing")
            } catch let error as SettingsBackup.Problem {
                precondition(error == problem)
            } catch { preconditionFailure("Unexpected validation error") }
        }
        for data in [Data(), Data("{".utf8), Data("[]".utf8), Data(repeating: 32, count: SettingsBackup.byteLimit + 1)] {
            rejected(data, .invalidFile)
        }
        rejected(Data("{}".utf8), .empty)
        rejected(Data(#"{"settings.sentinel.enable":true,"settings.folders.zombie":["foo"]}"#.utf8), .empty)
        for (key, invalid): (String, Any) in [
            (animation, 1), (animation, "true"), (animation, NSNull()), (startup, false), (startup, 0.2),
            (startup, 9), (appSort, 12), (fileSort, "unknown"), (level, 3), (layout, "other"),
            (colors, "#fff"), (colors, "#112233,#112233,#112233,#112233,#zzzzzz"),
            (timeout, "raw"), (timeout, ["value": 0, "unit": "Days"]),
            (timeout, ["value": Int.max, "unit": "Minutes"]), (timeout, ["value": 10, "unit": "Years"]),
            (hidden, [0]), (hidden, [-1]), (hidden, [0, 1, 2]), (hidden, [true]),
            (categories, ["Missing"]), (sources, ["enabled": false]), (display, ["showCurrent": 1])
        ] {
            let bad: [String: Any] = [key: invalid, "settings.interface.minimalist": false]
            rejected(try JSONSerialization.data(withJSONObject: bad), .invalidValues)
        }
        rejected(try JSONSerialization.data(withJSONObject: [startup: 1]), .invalidValues,
                 current: [hidden: try encoder.encode([1])])
        rejected(try JSONSerialization.data(withJSONObject: [hidden: [1]]), .invalidValues, current: [startup: 1])
    }
}
