// Modified for the personal Pear Review build on 2026-12-29.
//
//  PackageDetailsSidebar.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/07/25.
//

import SwiftUI

struct PackageDetailsSidebar: View {
    let package: HomebrewSearchResult
    let isCask: Bool
    let onClose: () -> Void

    var body: some View {
        PackageDetailsDrawer(package: package, isCask: isCask)
            .id(package.id)
            .safeAreaInset(edge: .top, alignment: .trailing, spacing: 0) {
                Button(action: onClose) {
                    Label("Close inspector", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Close inspector")
                .padding(.top, 8)
                .padding(.trailing, 12)
            }
    }
}
