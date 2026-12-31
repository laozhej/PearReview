// Modified for the personal Pear Review build on 2026-11-17.
//
//  FinderSync.swift
//  FinderOpen
//
//  Created by Alin Lupascu on 4/11/24.
//

import Cocoa
import FinderSync

class FinderOpen: FIFinderSync {

    override init() {
        super.init()
        // Finder supplies the selection. Creating a menu does not require
        // reading the selected app, enumerating folders or opening any files.
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/", isDirectory: true)]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let menu = NSMenu(title: "")

        // Ensure we are dealing with the contextual menu for items
        if menuKind == .contextualMenuForItems {
            // Get the selected items
            if let selectedItemURLs = FIFinderSyncController.default().selectedItemURLs(),
               selectedItemURLs.count == 1, let item = selectedItemURLs.first, ReviewLink.make(item) != nil {
                // Add menu item if the selected item is a .app file
                let menuItem = NSMenuItem(title: String(localized: "Open in Pear Review"), action: #selector(openInMyApp), keyEquivalent: "")
                // Add icon if enabled in main app
                if UserDefaults.showAppIconInMenu {
                    if let appIcon = NSApp.applicationIconImage {
                        appIcon.size = NSSize(width: 16, height: 16)
                        menuItem.image = appIcon
                    } else if let fallbackIcon = NSImage(systemSymbolName: "doc.text.magnifyingglass", accessibilityDescription: nil) {
                        fallbackIcon.size = NSSize(width: 16, height: 16)
                        menuItem.image = fallbackIcon
                    }
                }
                menu.addItem(menuItem)

            }
        }

        // Return the menu (which may be empty if the conditions are not met)
        return menu

    }

    @objc func openInMyApp(_ sender: AnyObject?) {
        guard let items = FIFinderSyncController.default().selectedItemURLs(), items.count == 1,
              let item = items.first, let link = ReviewLink.make(item) else { return }
        NSWorkspace.shared.open(link)
    }
}
