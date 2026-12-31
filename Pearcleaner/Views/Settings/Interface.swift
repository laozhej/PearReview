// Modified for the personal Pear Review build on 2026-12-29.
//
//  Interface.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 3/18/24.
//


import SwiftUI

struct InterfaceSettingsTab: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("settings.general.glass") private var glass = false
    @AppStorage("settings.general.glassEffect") private var glassEffect = "Regular"
    @AppStorage("settings.interface.animationEnabled") private var animationEnabled = true
    @AppStorage("settings.interface.minimalist") private var minimalEnabled = true
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators = false
    @AppStorage("settings.interface.multiSelect") private var multiSelect = false
    @AppStorage("settings.interface.greetingEnabled") private var greetingEnabled = false
    @AppStorage("settings.interface.badgeOverlaysEnabled") private var badgeOverlaysEnabled = true
    @AppStorage("settings.interface.startupView") private var startupView = CurrentPage.applications.rawValue
    @State private var showPagePopover = false
    @State private var hiddenPages = AppState.loadHiddenPages()

    var body: some View {
        SettingsForm {
            SettingsSection(String(localized: "Appearance")) {
                if #unavailable(macOS 26.0) {
                    Toggle("Transparent sidebar", isOn: $glass).toggleStyle(.switch)
                } else if #unavailable(macOS 27.0) {
                    Picker("Glass Effect", selection: $glassEffect) {
                        Text("Regular").tag("Regular")
                        Text("Clear").tag("Clear")
                    }
                }
                SettingsToggleRow(item: .animations, icon: "play", value: $animationEnabled)
                    .settingsAnchor()
                SettingsToggleRow(item: .scrollBars, icon: "computermouse", value: $scrollIndicators)
                    .settingsAnchor()
                SettingsToggleRow(item: .compact, icon: "list.bullet", value: $minimalEnabled)
                    .settingsAnchor()
                SettingsToggleRow(item: .checkboxes, icon: "checkmark.square", value: $multiSelect)
                    .settingsAnchor()
                SettingsToggleRow(item: .profile, icon: "person.crop.circle", value: $greetingEnabled)
                    .settingsAnchor()
                SettingsToggleRow(item: .status, icon: "bell", value: $badgeOverlaysEnabled)
                    .settingsAnchor()
                startupPage
                    .settingsAnchor(.startup)
            }

            SettingsSection(SettingsItem.theme.title) {
                ThemeCustomizationView()
                    .settingsAnchor(.theme)
            }
        }
    }

    private var startupPage: some View {
        let page = CurrentPage(rawValue: startupView) ?? .applications
        return LabeledContent(SettingsItem.startup.title) {
            Button { showPagePopover = true } label: {
                HStack(spacing: 6) {
                    Label(page.title, systemImage: page.icon)
                    Image(systemName: "chevron.down")
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(Text(SettingsItem.startup.title))
            .accessibilityValue(Text(page.title))
            .popover(isPresented: $showPagePopover) {
                PageVisibilityPopover(startupView: $startupView, hiddenPages: $hiddenPages, colorScheme: colorScheme)
            }
        }
    }
}

// MARK: - Page Visibility Popover

struct PageVisibilityPopover: View {
    @Binding var startupView: Int
    @Binding var hiddenPages: Set<Int>
    let colorScheme: ColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(CurrentPage.allCases, id: \.rawValue) { page in
                let isHidden = hiddenPages.contains(page.rawValue)
                let isStartupPage = startupView == page.rawValue
                let visiblePageCount = CurrentPage.allCases.count - hiddenPages.count

                HStack(spacing: 12) {
                    // Radio button and label - clickable together
                    Button(action: {
                        // If trying to set a hidden page as startup, unhide it first
                        if isHidden {
                            hiddenPages.remove(page.rawValue)
                            AppState.saveHiddenPages(hiddenPages)
                        }
                        startupView = page.rawValue
                    }) {
                        HStack(spacing: 8) {
                            Image(systemName: isStartupPage ? "circle.fill" : "circle")
                                .foregroundStyle(isStartupPage ? ThemeColors.shared(for: colorScheme).accent : ThemeColors.shared(for: colorScheme).secondaryText)

                            Image(systemName: page.icon)
                                .frame(width: 16)
                            Text(page.title)
                                .font(.body)
                        }
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(page.title))
                    .accessibilityAddTraits(isStartupPage ? .isSelected : [])
                    .accessibilityHint("Set as startup page")
                    .help("Set as startup page")

                    Spacer()

                    // Eye toggle button
                    Button(action: {
                        if isHidden {
                            hiddenPages.remove(page.rawValue)
                        } else {
                            hiddenPages.insert(page.rawValue)
                        }
                        AppState.saveHiddenPages(hiddenPages)
                    }) {
                        Image(systemName: isHidden ? "eye.slash.fill" : "eye.fill")
                            .foregroundStyle(isHidden ? ThemeColors.shared(for: colorScheme).secondaryText : ThemeColors.shared(for: colorScheme).accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isHidden && (visiblePageCount <= 1 || isStartupPage))
                    .accessibilityLabel(isHidden ? Text("Show page") : Text("Hide page"))
                    .accessibilityValue(Text(page.title))
                    .accessibilityHint(isStartupPage ? Text("Cannot hide active startup page") : Text(verbatim: ""))
                    .help(isHidden ? "Show page" : (isStartupPage ? "Cannot hide active startup page" : "Hide page"))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .frame(minWidth: 220, maxWidth: 340)
        .padding(.vertical, 8)
    }
}

