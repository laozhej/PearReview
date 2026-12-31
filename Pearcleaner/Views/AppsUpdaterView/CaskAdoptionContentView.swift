// Modified for the personal Pear Review build on 2026-12-29.
//
//  CaskAdoptionContentView.swift
//  Pearcleaner
//
//  Reusable adoption UI content shared between AdoptionSheetView and UpdateDetailView
//

import SwiftUI

struct CaskAdoptionContentView: View {
    let matchingCasks: [AdoptableCask]
    @Binding var selectedCaskToken: String?
    @Binding var manualEntry: String
    @Binding var manualEntryValidation: AdoptableCask?
    @Binding var adoptionError: String?
    let onManualEntryChange: (String) -> Void
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators = false

    private var selection: Binding<String?> {
        Binding(get: { selectedCaskToken }) { token in
            guard token != selectedCaskToken else { return }
            selectedCaskToken = token
            if token != nil {
                manualEntry = ""
                manualEntryValidation = nil
                adoptionError = nil
            }
        }
    }

    // Never leave the previous package actionable while a different token is being typed.
    private var token: Binding<String> {
        Binding(get: { manualEntry }) { value in
            guard manualEntry != value else { return }
            manualEntry = value
            selectedCaskToken = nil
            adoptionError = nil
            onManualEntryChange(value)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if matchingCasks.isEmpty {
                Text("No matching casks found. Try manual entry below.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                List(matchingCasks, selection: selection) { cask in
                    CaskRowView(cask: cask).tag(cask.token)
                }
                .listStyle(.inset)
                .scrollIndicators(scrollIndicators ? .automatic : .never)
                .accessibilityLabel("Casks")
                .frame(minHeight: 90)
            }

            LabeledContent("Cask token") {
                TextField("Cask token", text: token, prompt: Text("e.g., firefox"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
            }
            if let validation = manualEntryValidation {
                Label("Valid cask: \(validation.displayName)", systemImage: "checkmark.circle")
            } else if manualEntry.count >= 2 {
                Label("Cask not found", systemImage: "exclamationmark.triangle")
            }
            if let error = adoptionError {
                let message = Label(error, systemImage: "exclamationmark.triangle")
                    .textSelection(.enabled)
                ViewThatFits(in: .vertical) {
                    message.fixedSize(horizontal: false, vertical: true)
                    ScrollView { message.frame(maxWidth: .infinity, alignment: .leading) }
                }
                .frame(maxHeight: 88)
            }
        }
    }
}
