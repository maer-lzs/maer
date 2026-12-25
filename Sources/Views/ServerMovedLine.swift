// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// Says that a server of the person moved to another address, where a page
/// shows what is kept of it or where the address is entered. Nothing while
/// none did.
struct ServerMovedLine: View {
    let servers: [String]
    @ObservedObject private var findings = RedirectFindings.shared

    /// The servers whose books the audiobook tab shows.
    static var bookServers: [String] {
        let auth = AppSession.shared.authViewModel
        return [auth.isLoggedIn ? auth.serverAddress : nil,
                AppStorageKeys.subsonicActive(for: .audiobooks) ? AppStorageKeys.subsonicServerURLValue : nil,
                AppStorageKeys.jellyfinActive(for: .audiobooks) ? AppStorageKeys.jellyfinServerURLValue : nil].compactMap { $0 }
    }

    var body: some View {
        ForEach(findings.movedSentences(of: servers), id: \.self) { sentence in
            Label {
                Text(verbatim: sentence)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("server-moved")
        }
    }
}
