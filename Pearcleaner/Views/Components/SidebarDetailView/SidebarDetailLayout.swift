// Modified for the personal Pear Review build on 2026-12-30.
//
//  SidebarDetailLayout.swift
//  Pearcleaner
//
//  Created as a reusable layout component extracted from MainWindow applicationsView
//

import SwiftUI

private struct SidebarSearchRequest: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var sidebarSearchRequest: Int {
        get { self[SidebarSearchRequest.self] }
        set { self[SidebarSearchRequest.self] = newValue }
    }
}

struct SidebarDetailLayout<Sidebar: View, Detail: View>: View {
    var applications = false
    var inspectorVisible = false
    @ViewBuilder let sidebar: () -> Sidebar
    @ViewBuilder let detail: () -> Detail

    @State private var visibility: NavigationSplitViewVisibility = .all
    @State private var searchRequest = 0
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("settings.general.glass") private var glass = false

    private var detailMinimum: CGFloat { inspectorVisible ? (applications ? 320 : 360) : 460 }
    private var key: String { applications ? "settings.general.sidebarWidth" : "settings.general.sidebarWidthGeneric" }

    var body: some View {
        GeometryReader { geometry in
            let bounds = SidebarPreferences.limits(applications ? 240...640 : 220...400,
                                                   available: geometry.size.width, minimumDetail: detailMinimum)
            let preferred = SidebarPreferences.width(UserDefaults.standard.double(forKey: key), in: bounds)
            NavigationSplitView(columnVisibility: $visibility) {
                sidebar()
                    .environment(\.sidebarSearchRequest, searchRequest)
                    .background {
                        if #unavailable(macOS 26.0), !glass {
                            theme(for: colorScheme).secondaryBG.ignoresSafeArea()
                        }
                        SidebarWidthRecorder(key: key, bounds: bounds)
                        if #available(macOS 27, *) {
                            SidebarWidthRestorer(preferred: preferred)
                        }
                    }
                    .navigationSplitViewColumnWidth(min: bounds.lowerBound, ideal: preferred, max: bounds.upperBound)
            } detail: {
                detail()
                    .frame(minWidth: detailMinimum, maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme(for: colorScheme).primaryBG)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusUtilitySearch)) { _ in
            guard activeState == .key else { return }
            visibility = .all
            searchRequest &+= 1
        }
    }
}

/// Keep divider tracking local to this view. A live resize shouldn't re-sort the app
/// list or write preferences on every mouse event. A hidden column can measure zero.
private struct SidebarWidthRecorder: View {
    let key: String
    let bounds: ClosedRange<CGFloat>
    @State private var measured: CGFloat?

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width in
                guard bounds.contains(width) else { return }
                measured = width
            }
            .task(id: measured) {
                guard let measured else { return }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                let previous = UserDefaults.standard.double(forKey: key)
                // A constrained window must not erase a wider saved preference.
                guard measured < bounds.upperBound || previous <= measured else { return }
                if previous != measured {
                    UserDefaults.standard.set(measured, forKey: key)
                }
            }
    }
}
