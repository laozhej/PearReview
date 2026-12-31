// Personal Pear Review additions. Distributed under LICENSE.md.
// Storage views extracted from MainWindow.swift by Alin Lupascu, modified 2026-12-29.
import AppKit
import SwiftUI

struct MountedVolumeView: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage("settings.interface.greetingEnabled") private var greetingEnabled = false
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators = false
    @State private var ejectingPath: String?
    @State private var failure: (title: LocalizedStringKey, message: String?)?

    var body: some View {
        Group {
            if appState.volumeInfos.isEmpty {
                if appState.isLoadingVolumes {
                    ProgressView("Loading...")
                } else {
                    VStack(spacing: 12) {
                        Text("Storage information unavailable")
                        Button("Retry") { appState.loadVolumeInfo() }
                    }
                }
            } else {
                GeometryReader { bounds in
                    ScrollView {
                        VStack(spacing: 24) {
                            ForEach(appState.volumeInfos) { volume in
                                if volume.id != appState.volumeInfos.first?.id { Divider() }
                                volumeRow(volume)
                            }
                        }
                        .frame(maxWidth: 540)
                        .padding(24)
                        .frame(maxWidth: .infinity, minHeight: bounds.size.height)
                    }
                    .scrollIndicators(scrollIndicators ? .automatic : .never)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, alignment: .trailing) {
            if greetingEnabled { VolumeProfile() }
        }
        .alert(failure?.title ?? "Error", isPresented: Binding(
            get: { failure != nil },
            set: { if !$0 { failure = nil } }
        )) {
            Button("Okay", role: .cancel) {}
        } message: {
            if let message = failure?.message { Text(verbatim: message) }
        }
    }

    private func volumeRow(_ volume: VolumeInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                volume.icon
                    .resizable()
                    .scaledToFit()
                    .frame(width: 48, height: 48)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Button(action: openStorageSettings) {
                        HStack(spacing: 6) {
                            Text(verbatim: volume.name)
                                .font(.title2.weight(.semibold))
                                .lineLimit(2)
                                .truncationMode(.middle)
                            Image(systemName: "arrow.up.forward.square")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Open Storage Settings")
                    .accessibilityHint("Open Storage Settings")
                    Text(verbatim: volume.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .foregroundStyle(ThemeColors.metadataLabel)
                        .help(Text(verbatim: volume.path))
                }
                Spacer(minLength: 0)
                if let target = volume.ejectTarget {
                    if ejectingPath == volume.path {
                        ProgressView().controlSize(.small).accessibilityLabel("Eject \(volume.name)")
                    } else {
                        Button {
                            eject(target, volume: volume)
                        } label: {
                            Label("Eject \(volume.name)", systemImage: "eject")
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Eject \(volume.name)")
                        .disabled(ejectingPath != nil || appState.isLoadingVolumes)
                    }
                }
            }
            if let capacity = volume.capacity {
                VolumeUsage(capacity: capacity)
            } else {
                Text("Size unavailable").foregroundStyle(ThemeColors.metadataLabel)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func openStorageSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage"),
              NSWorkspace.shared.open(url) else {
            failure = ("Couldn’t open Storage Settings.", nil)
            return
        }
    }

    private func eject(_ target: VolumeInfo.EjectTarget, volume: VolumeInfo) {
        guard ejectingPath == nil else { return }
        ejectingPath = volume.path
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try target.eject() }.value
            } catch {
                failure = ("Couldn’t eject \(volume.name)", error.localizedDescription)
            }
            ejectingPath = nil
            appState.loadVolumeInfo()
        }
    }
}

private struct VolumeUsage: View {
    let capacity: VolumeCapacity

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(bytes(capacity.used)) of \(bytes(capacity.total)) used")
                Spacer(minLength: 8)
                Text(capacity.fractionUsed, format: .percent.precision(.fractionLength(0)))
                    .fontWeight(.semibold)
                    .fixedSize()
            }
            ProgressView(value: capacity.fractionUsed)
                .progressViewStyle(.linear)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    available
                    Spacer(minLength: 0)
                    purgeable
                }
                VStack(alignment: .leading, spacing: 4) {
                    available
                    purgeable
                }
            }
            .foregroundStyle(ThemeColors.metadataLabel)
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private var available: some View {
        HStack(spacing: 4) {
            Text("Available:")
            Text(verbatim: bytes(capacity.available))
        }
    }

    @ViewBuilder private var purgeable: some View {
        if capacity.purgeable > 0 {
            HStack(spacing: 4) {
                Text("Purgeable:")
                Text(verbatim: bytes(capacity.purgeable))
            }
        }
    }

    private func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .file, spellsOutZero: false))
    }
}

private struct VolumeProfile: View {
    @State private var profile: UserProfile?

    var body: some View {
        HStack(spacing: 8) {
            if let name = profile?.firstName {
                Text(verbatim: name).font(.headline).lineLimit(1)
            }
            if let image = profile?.image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 32, height: 32)
                    .clipShape(Circle())
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .task { profile = await getUserProfile() }
    }
}
