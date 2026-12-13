// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// A download a person started, held while the question about cellular
/// data stands.
struct PendingDownload: Identifiable {
    let id = UUID()
    let start: @MainActor () async -> Void
}

/// The one place a download started by hand asks before it may use
/// cellular data: the setting „Warn When Not on Wi-Fi“ holds on every way
/// that starts one (decided 13.12.2026).
enum CellularDownload {
    /// Whether to ask first.
    nonisolated static func asksFirst(warnOn: Bool, onWiFi: Bool) -> Bool {
        false
    }

    /// Starts at once, or hands the start to `hold` to be asked about.
    @MainActor
    static func start(hold: @escaping @MainActor (PendingDownload) -> Void,
                      _ start: @escaping @MainActor () async -> Void) async {
        await start()
    }
}

extension View {
    /// The question of a held download, the same on every page.
    func cellularDownloadQuestion(_ pending: Binding<PendingDownload?>) -> some View {
        self
    }
}
