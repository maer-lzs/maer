// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The line a catalog page shows when genre shelves could not be asked.
/// A shelf that could not be ASKED must not look like a shelf the source does
/// not HAVE: both leave the row absent, and only this line tells them apart.
/// Shared by every page that loads genre shelves, so the rule and the
/// sentence are the same on each.
struct ShelvesFailedLine: View {
    /// Whether the page shows a shelf beside the line.
    let someArrived: Bool
    let retry: () -> Void

    /// Shown as soon as one shelf failed, also beside those that arrived.
    nonisolated static func isShown(failed: Int) -> Bool { failed > 0 }

    /// Beside shelves that arrived the genres did load, only not all.
    nonisolated static func sentence(someArrived: Bool) -> LocalizedStringKey {
        someArrived ? "Could not load more." : "Genres could not be loaded."
    }

    var body: some View {
        LoadFailedView(form: .line, sentence: Self.sentence(someArrived: someArrived), retry: retry)
            .padding(.horizontal)
    }
}
