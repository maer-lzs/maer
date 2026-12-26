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

    /// Adds the songs part by part; one that fails behind parts that landed
    /// throws how far the list came (`PartlyAdded`).
    @MainActor static func add(_ songIds: [String], send: ([String]) async throws -> Void) async throws {
        var landed = 0
        for part in of(songIds) {
            do {
                try await send(part)
            } catch {
                guard landed > 0 else { throw error }
                throw PartlyAdded(landed: landed, cause: error)
            }
            landed += part.count
        }
    }
}

/// The first `landed` songs of a long list are in the playlist, the rest is
/// not: who adds again sends the rest alone, or those stand twice.
nonisolated struct PartlyAdded: Error, CarriesCause {
    let landed: Int
    let cause: any Error
}
