// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-29.

import SwiftUI
import AlinFoundation

/// Each pane owns its scroll view. A grouped form inside a ScrollView loses
/// its natural height and the system's keyboard navigation.
struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var theme = ThemeManager.shared

    var body: some View {
        if #available(macOS 27, *) {
            let custom = colorScheme == .dark ? theme.customDarkColorsString : theme.customLightColorsString
            Form { content() }
                .formStyle(.grouped)
                .scrollContentBackground(custom.isEmpty ? .automatic : .hidden)
                .foregroundStyle(custom.isEmpty ? Color.primary : ThemeColors.shared(for: colorScheme).primaryText)
        } else {
            ScrollView {
                VStack(spacing: 20) { content() }
                    .padding()
                    .frame(maxWidth: 800)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

struct SettingsSection<Content: View>: View {
    private let title: String?
    private let content: Content
    @Environment(\.colorScheme) private var colorScheme

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        if #available(macOS 27, *) {
            Section {
                content
            } header: {
                if let title { Text(title) }
            }
        } else {
            PearGroupBox(header: {
                if let title {
                    Text(title)
                        .font(.title2)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }
            }, content: {
                VStack(alignment: .leading, spacing: 10) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
            })
        }
    }
}

struct SettingsToggleRow: View {
    let item: SettingsItem
    let icon: String
    @Binding var value: Bool
    var info: String?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if #available(macOS 27, *) {
                if let info {
                    LabeledContent {
                        Toggle(item.title, isOn: $value)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    } label: {
                        HStack(spacing: 0) {
                            Text(item.title).accessibilityHidden(true)
                            infoButton(info)
                        }
                    }
                } else {
                    Toggle(item.title, isOn: $value).toggleStyle(.switch)
                }
            } else {
                HStack {
                    Label(item.title, systemImage: icon)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                        .accessibilityHidden(true)
                    if let info { infoButton(info) }
                    Spacer(minLength: 12)
                    Toggle(item.title, isOn: $value).toggleStyle(SettingsToggle())
                }
                .padding(5)
            }
        }
    }

    func settingsAnchor() -> some View {
        settingsAnchor(item)
    }

    private func infoButton(_ info: String) -> some View {
        InfoButton(text: info)
            .accessibilityLabel("Information")
            .accessibilityValue(Text(item.title))
    }
}

private struct HighlightedSetting: EnvironmentKey {
    static let defaultValue: SettingsItem? = nil
}

extension EnvironmentValues {
    var highlightedSetting: SettingsItem? {
        get { self[HighlightedSetting.self] }
        set { self[HighlightedSetting.self] = newValue }
    }
}

private struct SettingsAnchor: ViewModifier {
    let item: SettingsItem
    @Environment(\.highlightedSetting) private var highlighted

    func body(content: Content) -> some View {
        content
            .overlay {
                if item == highlighted {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .padding(-5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

extension View {
    func settingsAnchor(_ item: SettingsItem) -> some View {
        // The enclosing form needs the ID even when the row is still offscreen.
        modifier(SettingsAnchor(item: item)).id(item)
    }
}
