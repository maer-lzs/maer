// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The line of the positions of an earlier sign-in that nobody can place,
/// with the two things the person signed in can do with them.
struct UnplacedStandsSection: View {
    let stands: UnplacedStands
    let isBusy: Bool
    let send: () -> Void
    let remove: () -> Void
    @State private var asksToRemove = false

    var body: some View {
        Section {
            Label("\(stands.moments.count) places in books and podcasts have not been sent yet. They are from an earlier sign-in.", systemImage: "clock.arrow.circlepath")
            Button(action: send) {
                Label("Send to This Account", systemImage: "paperplane")
            }
            .disabled(isBusy)
            Button(role: .destructive) {
                asksToRemove = true
            } label: {
                Label("Remove", systemImage: "trash")
            }
            .disabled(isBusy)
            .confirmationDialog("\(stands.moments.count) positions from an earlier sign-in are waiting", isPresented: $asksToRemove,
                                titleVisibility: .visible) {
                Button("Remove", role: .destructive, action: remove)
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}
