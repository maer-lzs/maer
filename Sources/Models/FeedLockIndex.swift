// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What makes a feed paid, known before anything is drawn: the feeds with a
/// sign-in in the keychain and the three lists of the settings. A tile asks
/// this, never the keychain.
nonisolated struct FeedLockIndex: Equatable, Sendable {
    /// Feed keys with a sign-in in the keychain.
    var signedIn: Set<String> = []
    /// Feed keys held on a mirror server: never paid.
    var mirrored: Set<String> = []
    /// Feed keys the feed itself refused.
    var blocked: Set<String> = []
    /// Feed keys marked paid by hand.
    var manual: Set<String> = []

    /// Whether the feed is paid.
    func isPremium(feedURL: String) -> Bool {
        false
    }
}
