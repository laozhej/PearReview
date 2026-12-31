// Modified for the personal Pear Review build on 2026-12-30.
//
//  GridAppItem.swift
//  Pearcleaner
//
//  Created for grid layout mode
//

import SwiftUI

struct GridAppItem: View {
    let appInfo: AppInfo
    let focus: FocusState<AppSidebarFocus?>.Binding
    let activate: () -> Void
    @EnvironmentObject private var appState: AppState
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 48
    @Environment(\.controlActiveState) private var active
    @Environment(\.colorSchemeContrast) private var contrast
    #if compiler(>=6.4)
    @Environment(\.accessibilityShowBorders) private var showBorders
    #else
    private var showBorders: Bool { contrast == .increased }
    #endif
    @AppStorage("settings.interface.multiSelect") private var multiSelect = false
    @State private var hovered = false

    private var selected: Bool {
        appState.isReviewing(appInfo)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let tint = active == .inactive ? Color.secondary : Color.accentColor
        let keyboardSelection = selected && focus.wrappedValue == .content
        Button(action: activate) {
            VStack(spacing: 4) {
                AppSidebarIcon(app: appInfo, size: iconSize)
                Text(verbatim: appInfo.appName)
                    .fontWeight(selected ? .semibold : .regular)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
                Text(verbatim: appInfo.sidebarSize)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(selected ? Color.primary : ThemeColors.metadataLabel)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
            .background(shape.fill(selected ? tint.opacity(0.18) : .primary.opacity(hovered ? 0.07 : 0)))
            .overlay {
                if selected || contrast == .increased || showBorders {
                    shape.strokeBorder(selected ? tint : .secondary, lineWidth: keyboardSelection ? 3 : (selected ? 2 : 1))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focused(focus, equals: .cell(appInfo.path))
        .accessibilityLabel(Text(verbatim: appInfo.appName))
        .accessibilityValue(appInfo.sidebarSizeLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovered = $0 }
        .help(Text(verbatim: "\(appInfo.appName)\n\(appInfo.path.path)"))
        .overlay(alignment: .topLeading) {
            if multiSelect {
                AppQueueToggle(app: appInfo).padding(5)
            }
        }
        .onAppear { appState.getBundleSize(for: appInfo) }
    }
}
