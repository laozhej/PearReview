// Modified for the personal Pear Review build on 2026-12-29.
//
//  GenericSidebarListView.swift
//  Pearcleaner
//
//  Created as a reusable component extracted from AppSearchView
//

import SwiftUI

struct GenericSidebarListView<Item: Identifiable, Content: View>: View {
    let categories: [SidebarListCategory<Item>]
    @Binding var searchText: String
    @Binding var selection: Item.ID?
    @Binding var collapsedCategories: Set<String>
    @ViewBuilder let itemView: (Item) -> Content

    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators = false
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            SearchBarSidebar(search: $searchText, menu: false) {
                guard !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let group = categories.first(where: { !$0.items.isEmpty }),
                      let first = group.items.first else { return }
                collapsedCategories.remove(group.id)
                selection = first.id
                listFocused = true
            }

            List(selection: $selection) {
                ForEach(categories) { category in
                    let expanded = expansion(for: category)
                    if #available(macOS 14.0, *) {
                        Section(isExpanded: expanded) {
                            rows(in: category)
                        } header: {
                            header(for: category)
                        }
                    } else {
                        DisclosureGroup(isExpanded: expanded) {
                            rows(in: category)
                        } label: {
                            header(for: category)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .focused($listFocused)
            .scrollIndicators(scrollIndicators ? .automatic : .never)
            .onExitCommand { selection = nil }
        }
    }

    private func rows(in category: SidebarListCategory<Item>) -> some View {
        ForEach(category.items) { item in
            itemView(item).tag(item.id)
        }
    }

    private func header(for category: SidebarListCategory<Item>) -> some View {
        HStack(spacing: 6) {
            Text(LocalizedStringKey(category.id))
            Text(category.items.count, format: .number)
                .monospacedDigit()
            if category.isScanning {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Scanning...")
            }
        }
        .foregroundStyle(ThemeColors.metadataLabel)
        .accessibilityElement(children: .combine)
    }

    private func expansion(for category: SidebarListCategory<Item>) -> Binding<Bool> {
        Binding {
            !collapsedCategories.contains(category.id)
        } set: { expanded in
            if expanded {
                collapsedCategories.remove(category.id)
            } else {
                collapsedCategories.insert(category.id)
                if category.items.contains(where: { $0.id == selection }) {
                    selection = nil
                }
            }
        }
    }
}
