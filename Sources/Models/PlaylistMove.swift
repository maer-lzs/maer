// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The new order of a playlist after a move. Empty shell.
nonisolated enum PlaylistMove {
    static func reordered(_ ids: [String], from source: IndexSet, to destination: Int) -> [String]? {
        nil
    }
}
