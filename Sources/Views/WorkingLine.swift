// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The line that says the app is at work: a spinner and a grey sentence,
/// the same at every place.
struct WorkingLine: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        HStack {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
    }
}
