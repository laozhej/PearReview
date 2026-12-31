// Modified for the personal Pear Review build on 2026-12-29.
//
//  UpdateRowViewSidebar.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/19/25.
//

import SwiftUI

struct UpdateRowViewSidebar: View {
    let app: UpdateableApp
    let selected: Bool
    @Environment(\.sidebarRowSize) private var rowSize

    private var iconSize: CGFloat {
        switch rowSize {
        case .small: return 24
        case .large: return 36
        default: return 30
        }
    }

    private var sourceIcon: String {
        switch app.source {
        case .homebrew: return "terminal"
        case .appStore: return "macwindow"
        case .sparkle: return "sparkles"
        case .unsupported: return "questionmark.circle"
        case .current: return "app"
        }
    }

    private var version: String {
        let installed = app.appInfo.appVersion
        guard app.source != .unsupported, app.source != .current,
              let available = app.availableVersion else { return installed }
        if app.source == .homebrew {
            return "\(installed.stripBrewRevisionSuffix()) → \(available.stripBrewRevisionSuffix())"
        }
        return "\(installed) → \(available)"
    }

    var body: some View {
        let versions = version
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: app.appInfo.appName)
                    .lineLimit(1)
                Text(verbatim: versions)
                    .font(.callout)
                    .foregroundStyle(selected ? Color.primary : ThemeColors.metadataLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        } icon: {
            if let icon = app.appInfo.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: sourceIcon)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .help(Text(verbatim: "\(app.appInfo.appName)\n\(versions)"))
    }
}
