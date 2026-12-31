// Modified for the personal Pear Review build on 2026-12-29.
import SwiftUI
import AlinFoundation

// MARK: - Observable Theme Manager
class ThemeManager: ObservableObject {
    static let shared = ThemeManager()
    
    @AppStorage("settings.interface.customDarkColors") var customDarkColorsString: String = ""
    @AppStorage("settings.interface.customLightColors") var customLightColorsString: String = ""
    
    private init() {}
    
    func resetToDefaults() {
        customDarkColorsString = ""
        customLightColorsString = ""
    }
}

// MARK: - ThemeColors Struct

// MARK: - Example Usage
// Use this anywhere in your SwiftUI views:
//
// struct ExampleView: View {
//     var body: some View {
//         Text("App Name")
//             .foregroundStyle(theme(for: colorScheme).textPrimary)
//             .padding()
//             .background(theme(for: colorScheme).backgroundPanel)
//     }
// }

struct ThemeColors {
    static func shared(for colorScheme: ColorScheme) -> ThemeColors {
        ThemeColors(colorScheme: colorScheme)
    }

    private let colorScheme: ColorScheme
    private var isDark: Bool { colorScheme == .dark }
    
    // MARK: - Default Color Values - Made accessible
    static let defaultDarkColors = [
        "#1a1b1f", // backgroundMain
        "#2d2e33", // backgroundPanel
        "#ffffff", // textPrimary
        "#929292", // textSecondary
        "#419cff"  // accentPrimary
    ]
    
    static let defaultLightColors = [
        "#fdfcfa", // backgroundMain
        "#f6f5f2", // backgroundPanel
        "#1e1e1e", // textPrimary
        "#676767", // textSecondary
        "#0068da"  // accentPrimary
    ]
    
    // Use the live system palette for unmodified appearances. Keep a user's
    // custom light and dark palettes independent.
    private var custom: String {
        let manager = ThemeManager.shared
        return isDark ? manager.customDarkColorsString : manager.customLightColorsString
    }

    private func color(_ index: Int, system: NSColor) -> Color {
        let text = custom
        if #available(macOS 27, *), text.isEmpty { return Color(nsColor: system) }
        if !text.isEmpty {
            let fields = text.components(separatedBy: ",")
            if fields.indices.contains(index) {
                let value = fields[index].trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { return Color(hex: value) }
            }
        }
        return Color(hex: (isDark ? Self.defaultDarkColors : Self.defaultLightColors)[index])
    }

    // Small path, size and version labels often sit on tinted or alternating
    // backgrounds. Preserve system hue and any stronger accessibility color.
    private static let detailLabel: NSColor = {
        guard #available(macOS 27, *) else { return .secondaryLabelColor }
        return NSColor(name: nil) { appearance in
            var label = NSColor.secondaryLabelColor
            appearance.performAsCurrentDrawingAppearance {
                if let color = label.usingColorSpace(.sRGB) {
                    label = color.withAlphaComponent(max(0.62, color.alphaComponent))
                }
            }
            return label
        }
    }()

    static var metadataLabel: Color { Color(nsColor: detailLabel) }

    var primaryBG: Color { color(0, system: .textBackgroundColor) }
    var secondaryBG: Color { color(1, system: .windowBackgroundColor) }
    var primaryText: Color { color(2, system: .labelColor) }
    var secondaryText: Color { color(3, system: Self.detailLabel) }
    var accent: Color { color(4, system: .controlAccentColor) }

    static func save(_ values: String, for appearance: ColorScheme) {
        let manager = ThemeManager.shared
        if appearance == .dark {
            manager.customDarkColorsString = values
        } else {
            manager.customLightColorsString = values
        }
    }

    static func resetToDefaults() {
        ThemeManager.shared.resetToDefaults()
    }
    
    static func getCurrentColorsString(for colorScheme: ColorScheme) -> String {
        let values = shared(for: colorScheme).custom
        return values.isEmpty ? getDefaultColorsString(for: colorScheme) : values
    }

    static func getDefaultColorsString(for colorScheme: ColorScheme) -> String {
        let fallback = colorScheme == .dark ? defaultDarkColors : defaultLightColors
        guard #available(macOS 27, *),
              let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        else { return fallback.joined(separator: ", ") }
        // Resolve only for the hex editor. Secondary label colors may be
        // translucent, so flatten them over the same content background.
        var values = fallback
        appearance.performAsCurrentDrawingAppearance {
            let colors: [NSColor] = [.textBackgroundColor, .windowBackgroundColor, .labelColor,
                                     Self.detailLabel, .controlAccentColor]
            for (index, color) in colors.enumerated() {
                if let hex = color.themeHex { values[index] = hex }
            }
        }
        return values.joined(separator: ", ")
    }
}

// MARK: - View Extension for Easy Access

extension View {
    func theme(for colorScheme: ColorScheme) -> ThemeColors {
        return ThemeColors.shared(for: colorScheme)
    }
}

// MARK: - Color Extension for Hex Support

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)

        let r = Double((int >> 16) & 0xFF) / 255
        let g = Double((int >> 8) & 0xFF) / 255
        let b = Double(int & 0xFF) / 255

        self.init(red: r, green: g, blue: b)
    }
    
    var hexString: String { NSColor(self).themeHex ?? "#000000" }
}

private extension NSColor {
    var themeHex: String? {
        guard let color = usingColorSpace(.sRGB),
              let background = NSColor.textBackgroundColor.usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat, over base: CGFloat) -> Int {
            let mixed = value * color.alphaComponent + base * (1 - color.alphaComponent)
            return Int((min(max(0, mixed), 1) * 255).rounded())
        }
        return String(format: "#%02x%02x%02x",
                      byte(color.redComponent, over: background.redComponent),
                      byte(color.greenComponent, over: background.greenComponent),
                      byte(color.blueComponent, over: background.blueComponent))
    }
}


struct ColorSquare: View {
    let color: Color
    let name: LocalizedStringKey
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        VStack(spacing: 4) {
            Rectangle()
                .fill(color)
                .frame(width: 30, height: 30)
                .cornerRadius(6)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(ThemeColors.shared(for: colorScheme).secondaryText, lineWidth: 1)
                )
            Text(name)
                .multilineTextAlignment(.center)
                .font(.callout)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
        }
        .frame(maxWidth: 118, alignment: .top)
    }
}

struct ThemeColorDemo: View {
    @Environment(\.colorScheme) var colorScheme
    @ObservedObject private var themeManager = ThemeManager.shared
    
    private var theme: ThemeColors {
        ThemeColors.shared(for: colorScheme)
    }
    
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ColorSquare(color: theme.primaryBG, name: "Primary background")
            ColorSquare(color: theme.secondaryBG, name: "Secondary background")
            ColorSquare(color: theme.primaryText, name: "Primary text")
            ColorSquare(color: theme.secondaryText, name: "Secondary text")
            ColorSquare(color: theme.accent, name: "Accent")
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }
}


/// A draft is never persisted until the full five-color palette is valid.
private struct ThemePalette: Equatable {
    private let values: [String]
    var text: String { values.joined(separator: ", ") }

    init?(_ input: String) {
        guard input.utf8.count <= 128 else { return nil }
        let colors = input.replacingOccurrences(of: "，", with: ",")
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard colors.count == 5, colors.allSatisfy(Self.isHexColor) else { return nil }
        values = colors.map { $0.lowercased() }
    }

    subscript(_ index: Int) -> String? { values.indices.contains(index) ? values[index] : nil }

    func replacing(_ index: Int, with hex: String) -> String? {
        guard values.indices.contains(index), Self.isHexColor(hex) else { return nil }
        var result = values
        result[index] = hex
        return result.joined(separator: ", ")
    }

    private static func isHexColor(_ value: String) -> Bool {
        value.utf8.count == 7 && value.first == "#" &&
            value.dropFirst().allSatisfy { $0.isASCII && $0.isHexDigit }
    }
}

struct ClickableColorSquare: View {
    let name: LocalizedStringKey
    let colorIndex: Int
    @Binding var colorsText: String

    var body: some View {
        let hex = ThemePalette(colorsText)?[colorIndex] ?? "#000000"
        let selection = Binding<Color>(get: { Color(hex: hex) }, set: { color in
            // Recheck the live draft in case the panel stayed open while the text changed.
            if let updated = ThemePalette(colorsText)?.replacing(colorIndex, with: color.hexString) {
                colorsText = updated
            }
        })
        VStack(spacing: 5) {
            ColorPicker(name, selection: selection, supportsOpacity: false)
                .labelsHidden()
                .accessibilityValue(Text(verbatim: hex))
                .help(Text(verbatim: hex))
            Text(name)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

struct InteractiveThemeColorDemo: View {
    @Environment(\.colorScheme) var colorScheme
    @ObservedObject private var themeManager = ThemeManager.shared
    @Binding var colorsText: String
    
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ClickableColorSquare(name: "Primary background", colorIndex: 0, colorsText: $colorsText)
            ClickableColorSquare(name: "Secondary background", colorIndex: 1, colorsText: $colorsText)
            ClickableColorSquare(name: "Primary text", colorIndex: 2, colorsText: $colorsText)
            ClickableColorSquare(name: "Secondary text", colorIndex: 3, colorsText: $colorsText)
            ClickableColorSquare(name: "Accent", colorIndex: 4, colorsText: $colorsText)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

struct ThemeCustomizationView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var themeManager = ThemeManager.shared
    @State private var drafts: [ColorScheme: String] = [:]
    @State private var copied = false

    var body: some View {
        let appearance = colorScheme
        let saved = ThemeColors.getCurrentColorsString(for: appearance)
        let text = Binding<String>(
            get: { drafts[appearance] ?? saved },
            set: { drafts[appearance] = $0; copied = false }
        )
        let palette = ThemePalette(text.wrappedValue)
        let canSave = palette != nil && palette != ThemePalette(saved)

        VStack(alignment: .leading, spacing: 12) {
            InteractiveThemeColorDemo(colorsText: palette == nil ? .constant(saved) : text)
                .id(appearance)
                .disabled(palette == nil)

            TextField("Color String", text: text, prompt: Text(verbatim: "#RRGGBB, …"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .help("Enter exactly 5 hex colors separated by commas in the order above")
                .onSubmit { save(appearance) }

            if palette == nil {
                Label("Use five #RRGGBB colors separated by commas.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Menu("Reset") {
                    Button("Reset Current Appearance") {
                        ThemeColors.save("", for: appearance)
                        drafts[appearance] = nil
                        copied = false
                    }
                    Button("Reset Both Appearances") {
                        ThemeColors.resetToDefaults()
                        drafts.removeAll()
                        copied = false
                    }
                }
                .fixedSize()
                Spacer()
                Button {
                    guard let palette else { return }
                    copyToClipboard(palette.text)
                    copied = true
                } label: {
                    Label("Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(palette == nil)
                if drafts[appearance] != nil {
                    Button("Cancel") {
                        drafts[appearance] = nil
                        copied = false
                    }
                }
                Button("Save") { save(appearance) }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!canSave)
            }
            .buttonStyle(.bordered)
        }
        .onChange(of: colorScheme) { _ in copied = false }
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            copied = false
        }
    }

    private func save(_ appearance: ColorScheme) {
        guard let draft = drafts[appearance], let palette = ThemePalette(draft) else { return }
        if palette != ThemePalette(ThemeColors.getCurrentColorsString(for: appearance)) {
            ThemeColors.save(palette.text, for: appearance)
        }
        drafts[appearance] = nil
    }
}
