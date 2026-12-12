// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The end of a source form: the working line while it asks, then the
/// answer, red when it failed, and the way to the local network settings
/// when iOS kept the app from a server at home.
struct SourceStatusFooter: View {
    let isWorking: Bool
    let message: String?
    let isError: Bool
    /// A handle for the server journeys (`<prefix>-status-ok` or `-error`);
    /// the colour alone is no handle.
    var accessibilityPrefix: String?

    var body: some View {
        if isWorking {
            WorkingLine("Working…")
        }
        if let message {
            let text = Text(message)
                .font(.footnote)
                .foregroundStyle(isError ? .red : .secondary)
            if let accessibilityPrefix {
                text.accessibilityIdentifier("\(accessibilityPrefix)-status-\(isError ? "error" : "ok")")
            } else {
                text
            }
            LocalNetworkSettingsButton(message: message)
        }
    }
}
