// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation
import SwiftUI

enum LicenseDocument: String, CaseIterable, Identifiable {
    case pearcleaner = "Pearcleaner · Apache 2.0 + Commons Clause"
    case changes = "Pear Review · NOTICE"
    case foundation = "AlinFoundation"
    case sparkle = "Sparkle"
    case parser = "Swift Argument Parser"
    case helper = "SwiftPrivilegedHelper"
    case mas = "mas"

    var id: Self { self }

    static let upstream = URL(string: "https://github.com/alienator88/Pearcleaner/tree/7724df7111bff82ae243301cf701992ef05ecf19")!

    var file: String {
        switch self {
        case .pearcleaner: return "LICENSE.md"
        case .changes: return "NOTICE"
        case .parser: return "Licenses/swift-argument-parser.txt"
        case .foundation, .sparkle, .helper, .mas: return "Licenses/\(rawValue).txt"
        }
    }

    func read(in bundle: Bundle = .main) throws -> String {
        guard let root = bundle.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        return try String(contentsOf: root.appendingPathComponent(file, isDirectory: false), encoding: .utf8)
    }
}

struct LicenseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var document = LicenseDocument.pearcleaner
    var bundle: Bundle = .main

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker(SettingsItem.licenses.title, selection: $document) {
                ForEach(LicenseDocument.allCases) { entry in
                    Text(verbatim: entry.rawValue).tag(entry)
                }
            }
            .pickerStyle(.menu)
            Divider()
            if let text = try? document.read(in: bundle) {
                ScrollView {
                    Text(verbatim: text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(document)
            } else {
                Label("Unable to read the license file.", systemImage: "exclamationmark.triangle")
                Spacer()
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 520, idealWidth: 600, minHeight: 320, idealHeight: 460)
        .onExitCommand { dismiss() }
    }
}
