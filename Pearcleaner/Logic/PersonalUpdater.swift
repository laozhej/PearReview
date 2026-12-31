// Personal Pear Review additions, 2026-11-17.
// Distributed under the terms in LICENSE.md.

import SwiftUI

/// Keeps existing presentation hooks without contacting or installing releases
/// from the original repository. Updating other installed apps is unaffected.
final class PersonalUpdater: ObservableObject {
    @Published var sheet = false
    let updateAvailable = false
    let announcementAvailable = false

    func checkForUpdates(sheet: Bool = false) {
        self.sheet = sheet
    }

    func getUpdateView() -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Self-updates are disabled for this personal build.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { self.sheet = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 360)
    }

    func getAnnouncementView() -> some View {
        getUpdateView()
    }
}
