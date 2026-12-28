// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Whether the server of a source keeps the place a title was heard to, and
/// takes it from this device. It is a question of its own beside
/// `ProviderCapabilities.progressSync`, which names the reconcile of
/// Audiobookshelf alone: Jellyfin keeps the place of a book and Subsonic one
/// of an album or a playlist, as a bookmark. Where a server keeps it, the
/// server is asked before this device writes.
nonisolated enum ServerPlace: Equatable, Sendable, CaseIterable {
    /// Files, feeds, free catalogs, radio, a single song: nobody has another
    /// place of the title, so what is heard here is written at once.
    case notKept
    case kept
    /// Nobody can say yet, because the access cannot be read or the server
    /// never answered the question. It is asked like one that keeps places:
    /// a wrong "no" writes over a place nobody saw.
    case unknown
    /// Asked, the server said that it has no such thing. It is asked again
    /// all the same, since a refusal can pass; until it takes a place nobody
    /// has one there.
    case refused

    var isAsked: Bool { self != .notKept }

    /// Whether the server may hold a place of the person signed in: they
    /// begin there, and nobody else's place goes before it.
    var mayHoldOne: Bool { self == .kept || self == .unknown }
}
