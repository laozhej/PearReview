// Modified for the personal Pear Review build on 2026-12-29.
//
//  LipoSidebarView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 8/9/25.
//

import AlinFoundation
import SwiftUI

// Break up the sidebar into smaller components
struct LipoSidebarView: View {
    let excludedApps: Set<String>
    @Binding var prune: Bool
    @Binding var filterMinSavings: Bool
    @Binding var showZeroPercentSavings: Bool
    let onRemoveExcluded: (String) -> Void
    let totalSpaceSaved: UInt64
    let savingsAllApps: Int64
    let checked: Int
    let total: Int

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LipoDescriptionSection()
                Divider()
                LipoSavingsSection(totalSpaceSaved: totalSpaceSaved, savingsAllApps: savingsAllApps,
                                   checked: checked, total: total)
                Divider()
                LipoExcludedAppsSection(excludedApps: excludedApps, onRemoveExcluded: onRemoveExcluded)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            LipoOptionsSection(prune: $prune, filterMinSavings: $filterMinSavings,
                               showZeroPercentSavings: $showZeroPercentSavings)
                .padding(12)
                .background(.bar)
        }
    }
}

// Description component
struct LipoDescriptionSection: View {
    @State private var showFullDescription = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let shortDescription = String(localized: "Thinning removes architecture variants from app binaries. Back up apps first.")
    private let fullDescription = String(localized: "The list includes apps with a native main executable, including Universal apps. Embedded frameworks may also contain both Intel and Apple silicon code. Thinning can break an app or invalidate its signature.")

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(showFullDescription ? shortDescription + " " + fullDescription : shortDescription)
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Button(showFullDescription ? "Less" : "More") {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    showFullDescription.toggle()
                }
            }
            .font(.body)
            .buttonStyle(.link)
        }
    }
}

struct LipoSavingsSection: View {
    let totalSpaceSaved: UInt64
    let savingsAllApps: Int64
    let checked: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Total Saved:") {
                Text(Int64(clamping: totalSpaceSaved).formatted(.byteCount(style: .file, spellsOutZero: false)))
            }
            LabeledContent("Approximate Savings:") {
                if checked == 0 && total > 0 {
                    Text(verbatim: "—")
                } else {
                    Text(savingsAllApps.formatted(.byteCount(style: .file, spellsOutZero: false)))
                }
            }
            if checked < total {
                Text("\(checked) of \(total) apps checked")
                    .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
    }
}

// Excluded apps component
struct LipoExcludedAppsSection: View {
    @EnvironmentObject var appState: AppState
    let excludedApps: Set<String>
    let onRemoveExcluded: (String) -> Void

    var body: some View {
        let available = Dictionary(appState.sortedApps.map { ($0.path.path, $0) }, uniquingKeysWith: { first, _ in first })
        let paths = excludedApps.sorted { lhs, rhs in
            let left = available[lhs]?.appName ?? lhs
            let right = available[rhs]?.appName ?? rhs
            return left.localizedStandardCompare(right) == .orderedAscending
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Excluded Apps").font(.headline)
            if paths.isEmpty {
                Text("No apps excluded").foregroundStyle(.secondary)
            } else {
                ForEach(paths, id: \.self) { path in
                    let app = available[path]
                    let name = app?.appName ?? (path as NSString).lastPathComponent
                    HStack {
                        if let icon = app?.appIcon {
                            Image(nsImage: icon).resizable().scaledToFit()
                                .frame(width: 20, height: 20)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: name)
                            Text(verbatim: app?.appVersion ?? path).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(Text(verbatim: path))
                        Spacer()
                        Button { onRemoveExcluded(path) } label: {
                            Label("Remove from exclusion list", systemImage: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .labelStyle(.iconOnly)
                        .accessibilityValue(Text(verbatim: name))
                        .help("Remove from exclusion list")
                    }
                }
            }
        }
    }
}

struct LipoOptionsSection: View {
    @Binding var prune: Bool
    @Binding var filterMinSavings: Bool
    @Binding var showZeroPercentSavings: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Only show apps with savings of 1MB+", isOn: $filterMinSavings)
            Toggle("Show apps with 0% savings", isOn: $showZeroPercentSavings)
            Divider()
            Toggle("Remove unused languages during lipo", isOn: $prune)
        }
        .toggleStyle(.checkbox)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
