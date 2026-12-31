// Modified for the personal Pear Review build on 2026-12-29.
//
//  Update.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/5/23.
//

import SwiftUI
import AlinFoundation

struct UpdateSettingsTab: View {
    @AppStorage("settings.updater.loadOnStartup") private var loadUpdatesOnStartup = false

    var body: some View {
        SettingsForm {
            SettingsSection {
                SettingsToggleRow(item: .appUpdates, icon: "arrow.down.circle", value: $loadUpdatesOnStartup,
                                  info: String(localized: "Checks for updates to other apps at launch."))
                    .settingsAnchor()
                LabeledContent(Bundle.main.name, value: String(localized: "Updates Disabled"))
            }
        }
    }
}
