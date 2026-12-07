// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// An address as the app shows it: without the access it may carry (a user
/// and password, a token in the query or the path), by the one rule
/// `PodcastIdentity.shownFeedAddress`. Every page that shows a feed or a
/// stream address shows it through here; a fence keeps it so.
struct ShownAddressText: View {
    let raw: String

    init(_ raw: String) {
        self.raw = raw
    }

    var body: some View {
        Text(verbatim: PodcastIdentity.shownFeedAddress(raw))
    }
}
