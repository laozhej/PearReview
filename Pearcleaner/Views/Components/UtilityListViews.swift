// Personal Pear Review additions. Distributed under LICENSE.md.
// Shared utility list views, added 2026-12-29.
import SwiftUI

// Shared list controls for Services, Packages, Plug-ins and Development.
struct UtilityListHeader<Summary: View>: View {
    @Binding var search: String
    let lastRefresh: Date?
    var submit: (() -> Void)? = nil
    @ViewBuilder let summary: () -> Summary

    var body: some View {
        HStack(spacing: 14) {
            UtilitySearchBar(text: $search, submit: submit)
                .frame(minWidth: 160, idealWidth: 280, maxWidth: 360)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    summary()
                    timestamp
                }
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 10) { summary() }
                    timestamp
                }
            }
            .monospacedDigit()
            .foregroundStyle(ThemeColors.metadataLabel)
        }
        .padding(.vertical, 12)
    }

    @ViewBuilder private var timestamp: some View {
        if let lastRefresh {
            let today = Calendar.current.isDateInToday(lastRefresh)
            let time = lastRefresh.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
            Text("Updated \(time)")
                .help(Text(verbatim: lastRefresh.formatted(date: .complete, time: .standard)))
        }
    }
}

struct UtilityListEmptyState: View {
    let message: LocalizedStringKey
    let icon: String
    let action: LocalizedStringKey
    let perform: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message).font(.headline)
            Button(action, action: perform)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A filter can hide old selections. Keep them intact and require another
/// look at the full list before a bulk removal.
struct UtilitySelectionBar<Actions: View>: View {
    let visible: Set<String>
    @Binding var selected: Set<String>
    @Binding var search: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        let hiddenCount = selected.subtracting(visible).count
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                if hiddenCount > 0 {
                    Label("\(hiddenCount) selected items not shown", systemImage: "eye.slash")
                    Spacer()
                    Button("Deselect All") { selected.removeAll() }
                    if !search.isEmpty {
                        Button("Clear Search") { search = "" }
                    }
                } else {
                    let all = !visible.isEmpty && visible.isSubset(of: selected)
                    Button {
                        if all { selected.subtract(visible) }
                        else { selected.formUnion(visible) }
                    } label: {
                        if search.isEmpty {
                            Text(all ? "Deselect All" : "Select All")
                        } else {
                            Text(all ? "Deselect Results" : "Select Results")
                        }
                    }
                    .disabled(visible.isEmpty)
                    Spacer()
                    actions()
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 20)
        }
        .background(.background)
    }
}

/// Reuse the file review's bounded, cancellable queue as rows scroll in and out.
struct UtilityFileSize: View {
    let path: String
    var cachedSize: Int64? = nil
    var onMeasured: ((Int64) -> Void)? = nil
    @State private var measuredSize: Int64?
    @State private var failed = false

    var body: some View {
        Group {
            if let size = cachedSize ?? measuredSize {
                let value = size.formatted(.byteCount(style: .file, spellsOutZero: false))
                Text(verbatim: value)
                    .monospacedDigit()
                    .accessibilityLabel("Size")
                    .accessibilityValue(Text(verbatim: value))
            } else if failed {
                Text("Size unavailable")
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Calculating...")
            }
        }
        .fixedSize()
        .foregroundStyle(ThemeColors.metadataLabel)
        .task(id: path) {
            measuredSize = nil
            failed = false
            guard cachedSize == nil else { return }
            let url = URL(filePath: path, directoryHint: .inferFromPath)
            let identity = await Task.detached(priority: .utility) { FileReviewIdentity(url) }.value
            guard !Task.isCancelled else { return }
            let result = await FileTreeSize.visibleSize(url, identity: identity)
            guard !Task.isCancelled else { return }
            if let result {
                measuredSize = result
                onMeasured?(result)
            } else {
                failed = true
            }
        }
    }
}
