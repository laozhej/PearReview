// Modified for the personal Pear Review build on 2026-11-17.
//
//  AppGroupDefaults.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 9/30/25.
//

import Foundation

extension UserDefaults {
    #if PERSONAL_BUILD
    // Local signing cannot provision a shared app group. The Finder icon
    // preference is kept local and its customization is hidden in this build.
    static let appGroup = UserDefaults.standard
    #else
    static let appGroup = UserDefaults(suiteName: "group.local.tools.PearReview")!
    #endif

    struct Keys {
        static let showAppIconInMenu = "showAppIconInMenu"
    }

    // Setting for showing app icon in context menu
    static var showAppIconInMenu: Bool {
        get {
            return appGroup.bool(forKey: Keys.showAppIconInMenu)
        }
        set {
            appGroup.set(newValue, forKey: Keys.showAppIconInMenu)
        }
    }
}
