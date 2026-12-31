// Modified for the personal Pear Review build on 2026-12-30.
//
//  BadgeOverlay.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/23/25.
//

import SwiftUI

/// Notifications participate in window layout. They must leave the file
/// actions, console and sidebar usable even at the minimum window size.
struct WindowNotice: View {
    enum Kind: Hashable, Identifiable {
        case permissions, update, announcement
        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .permissions: return "Full Disk Access is off"
            case .update: return "Update Available"
            case .announcement: return "New Feature"
            }
        }

        var icon: String {
            switch self {
            case .permissions: return "lock.slash.fill"
            case .update: return "icloud.and.arrow.down.fill"
            case .announcement: return "sparkles"
            }
        }

        var color: Color {
            switch self {
            case .permissions: return .red
            case .update: return .green
            case .announcement: return .purple
            }
        }

        var action: LocalizedStringKey {
            switch self {
            case .permissions: return "Open Privacy Settings"
            case .update: return "View Update"
            case .announcement: return "Learn More"
            }
        }
    }

    let kind: Kind
    let open: () -> Void
    let dismiss: () -> Void
    @EnvironmentObject private var permissions: PermissionManagerLocal

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    title
                    Spacer(minLength: 8)
                    actions
                    close
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        title
                        Spacer(minLength: 0)
                        close
                    }
                    HStack(spacing: 10) { actions }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder private var title: some View {
        Image(systemName: kind.icon)
            .foregroundStyle(kind.color)
            .accessibilityHidden(true)
        Text(kind.title)
    }

    @ViewBuilder private var actions: some View {
        if kind == .permissions {
            Button("Retry") {
                permissions.checkPermissions { permissions.results = $0 }
            }
        }
        Button(kind.action, action: open)
    }

    private var close: some View {
        Button(action: dismiss) {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss")
        .help("Dismiss")
    }
}
