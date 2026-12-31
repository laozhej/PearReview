// Modified for the personal Pear Review build on 2026-12-29.
//
//  ExpandableActionButton.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/25/25.
//

import SwiftUI

/// A native split button keeps the primary action and its alternatives
/// synchronized as the displayed app or an operation's state changes.
struct ExpandableActionButton: View {
    let primaryAction: ActionButtonItem
    let secondaryActions: [ActionButtonItem]

    var body: some View {
        if secondaryActions.isEmpty {
            Button(primaryAction.title, action: primaryAction.action)
                .disabled(primaryAction.isDisabled)
        } else {
            Menu {
                ForEach(secondaryActions.indices, id: \.self) { index in
                    let item = secondaryActions[index]
                    Button(item.title, action: item.action)
                        .disabled(item.isDisabled)
                }
            } label: {
                Text(primaryAction.title)
            } primaryAction: {
                primaryAction.action()
            }
            .menuStyle(.button)
            .disabled(primaryAction.isDisabled)
        }
    }
}

struct ActionButtonItem {
    let title: LocalizedStringKey
    var isDisabled = false
    let action: () -> Void
}
