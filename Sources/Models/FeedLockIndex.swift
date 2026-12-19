// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What makes a feed paid, known before anything is drawn: the feeds with a
/// sign-in in the keychain and the three lists of the settings. A tile asks
/// this, never the keychain. Before, every tile read the keychain and the
/// three lists in its body, at every switch of the tabs (GT-MINIBAR).
nonisolated struct FeedLockIndex: Equatable, Sendable {
    /// Feed keys with a sign-in in the keychain.
    var signedIn: Set<String> = []
    /// Feed keys held on a mirror server: never paid.
    var mirrored: Set<String> = []
    /// Feed keys the feed itself refused.
    var blocked: Set<String> = []
    /// Feed keys marked paid by hand.
    var manual: Set<String> = []

    /// What the index holds, as one value: changes when any of its sets
    /// does, for the key of a task that reads the index.
    var contentKey: String {
        "\(ContentToken.of(signedIn))-\(ContentToken.of(mirrored))-\(ContentToken.of(blocked))-\(ContentToken.of(manual))"
    }

    /// Whether the feed is paid, by the one rule, from what the index holds.
    func isPremium(feedURL: String) -> Bool {
        let key = PodcastIdentity.feedKey(feedURL)
        return Self.answer(feedURL: feedURL, signIn: signedIn.contains(key) ? .present : .absent,
                           mirrored: mirrored.contains(key), blocked: blocked.contains(key),
                           manual: manual.contains(key)) ?? false
    }

    /// What the keychain says about a feed's sign-in.
    enum SignIn: Equatable, Sendable {
        case present, absent
        /// The keychain could not be read (locked device).
        case unknown
    }

    /// Hosts whose feeds are members-only.
    static let premiumHosts = ["patreon.com", "supercast", "supportingcast", "memberful", "acast.com/access",
                               "supportingcast.fm", "supercast.com", "memberful.com", "steadyhq.com"]

    /// THE rule of a paid feed, pure: a mirrored feed never is (its host
    /// login is server infrastructure, not a paywall, and nothing below may
    /// override that); a sign-in, a token address, a feed that refused, a
    /// mark by hand or a members host make it paid. Nil when only the
    /// keychain could have said, and it could not be read.
    static func answer(feedURL: String, signIn: SignIn, mirrored: Bool, blocked: Bool, manual: Bool) -> Bool? {
        if mirrored { return false }
        if signIn == .present { return true }
        if PodcastFeedAddress.isTokenFeedURL(feedURL) { return true }
        if blocked || manual { return true }
        let lower = feedURL.lowercased()
        if premiumHosts.contains(where: { lower.contains($0) }) { return true }
        return signIn == .unknown ? nil : false
    }
}
