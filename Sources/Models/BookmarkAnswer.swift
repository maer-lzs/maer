// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a Subsonic server said about its bookmarks in this run. Not every
/// server has them, and one that has none must not hold a place for good;
/// but a refusal can also pass (a locked database), and taken for "none" it
/// lets an old place go over one nobody saw. So "none" is what a server
/// says twice, some seconds apart.
nonisolated struct BookmarkAnswer {
    /// What a read that failed says about the bookmarks. The provider sorts
    /// its errors into these (`SubsonicProvider.bookmarkFailure`).
    enum Failure: Equatable, Sendable {
        /// The server answered that it has no such thing.
        case refused
        /// The general error of the protocol, which can also be a fault of
        /// the moment.
        case generalError
        /// Nothing: no answer, a fault of the server, a door in front of it,
        /// a refused sign-in.
        case saysNothing
        /// The question was taken back, so nobody answered either way.
        case takenBack
    }

    /// How long a refusal has to stand before it counts.
    static let refusalStands: Duration = .seconds(2)

    /// They read at least once, an empty list too.
    private(set) var wereRead = false
    /// The server has none.
    private(set) var hasNone = false
    private var refusedSince: ContinuousClock.Instant?

    /// Whether nobody has a place there as far as this server says now: it
    /// has none, or it refused once and never gave this user any, so a fault
    /// of the moment is the less likely reading.
    func isRefused(gaveThem: Bool) -> Bool { hasNone || (refusedSince != nil && !gaveThem) }

    mutating func read() { self = BookmarkAnswer(wereRead: true) }

    /// `gaveThem`: this server gave this user bookmarks once, in this run or
    /// before. Then the general error is a fault of the moment.
    mutating func failed(_ failure: Failure, at now: ContinuousClock.Instant, gaveThem: Bool) {
        if failure == .takenBack { return }
        hasNone = false
        guard failure == .refused || (failure == .generalError && !gaveThem) else {
            refusedSince = nil
            return
        }
        guard let since = refusedSince else {
            refusedSince = now
            return
        }
        hasNone = now - since >= Self.refusalStands
    }

    // MARK: - Kept past the run

    private static func key(_ account: String) -> String { "subsonicBookmarks.\(account)" }
    static func gave(_ account: String) -> Bool { AppStorageKeys.string(key(account)) != nil }
    static func noteGiven(_ account: String) {
        guard !gave(account) else { return }
        AppStorageKeys.set("1", for: key(account))
    }
}
