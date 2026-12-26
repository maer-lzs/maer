// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The ids of a long list for requests that carry them in their address:
/// both music servers take the songs of a playlist there, and a server or a
/// proxy before it ends an address at some length (8 KB is a common one).
/// 100 ids of 36 characters stay under it.
nonisolated enum MusicAddressParts {
    static let most = 100

    /// `ids` in their order, in parts of at most `most`; none for no ids.
    static func of(_ ids: [String]) -> [[String]] {
        stride(from: 0, to: ids.count, by: most).map { Array(ids[$0..<min($0 + most, ids.count)]) }
    }
}
