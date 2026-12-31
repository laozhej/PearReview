// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-29.

import SwiftUI

extension View {
    /// On macOS 27 the window owns the inspector's divider, appearance and
    /// sizing. On earlier systems the floating panel blocks only the covered
    /// view, and clicks inside its controls never dismiss the panel.
    @ViewBuilder
    func utilityInspector<Panel: View>(
        isPresented: Binding<Bool>,
        idealWidth: CGFloat = 288,
        @ViewBuilder panel: @escaping () -> Panel
    ) -> some View {
        if #available(macOS 27.0, *) {
            inspector(isPresented: isPresented) {
                panel()
                    .inspectorColumnWidth(min: 260, ideal: idealWidth, max: 410)
            }
        } else {
            disabled(isPresented.wrappedValue)
                .accessibilityHidden(isPresented.wrappedValue)
                .overlay(alignment: .trailing) {
                    if isPresented.wrappedValue {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { isPresented.wrappedValue = false }
                        panel()
                            .frame(width: idealWidth)
                            .ifGlassSidebar()
                            .padding(16)
                            .onExitCommand { isPresented.wrappedValue = false }
                    }
                }
        }
    }
}

struct InspectorToggle: View {
    @EnvironmentObject private var appState: AppState
    @Binding var isPresented: Bool
    let help: LocalizedStringKey

    var body: some View {
        Toggle(isOn: $isPresented) {
            Label(isPresented ? "Close inspector" : help, systemImage: "sidebar.trailing")
        }
        .toggleStyle(.button)
        .keyboardShortcut("i", modifiers: .command)
        .accessibilityIdentifier("toggle-inspector")
        .disabled(appState.isMovingToTrash)
        .help(isPresented ? "Close inspector" : help)
    }
}
