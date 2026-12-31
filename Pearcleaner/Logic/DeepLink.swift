// Modified for Pear Review. The external interface opens a review only.
//
//  DeepLink.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/9/23.
//

import Foundation
import SwiftUI

@MainActor
struct DeeplinkManager {
    func manage(url: URL, appState: AppState, locations: Locations) {
        guard let path = ReviewLink.parse(url),
              ScanPath.physicalType(path) == S_IFDIR,
              !appState.externalPaths.contains(path),
              let info = AppInfoFetcher.getAppInfo(atPath: path) else { return }
        appState.externalMode = true
        appState.externalPaths.append(path)
        if appState.currentPage != .applications { appState.currentPage = .applications }
        if appState.appInfo.isEmpty {
            showAppInFiles(appInfo: info, appState: appState, locations: locations)
        }
    }
}
