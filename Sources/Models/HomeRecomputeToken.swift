// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// When Home recomputes its rows: on a change of CONTENT, never of a count.
/// It used to count three lists (the library, the recently added, the
/// queue), so a list that changed at equal length changed nothing, against
/// the house rule. Pure, so the rule has a witness.
nonisolated enum HomeRecomputeToken {
    static func make(isActive: Bool,
                     entryIds: [String],
                     continueEntries: [(id: String, lastUpdate: Double)],
                     recentlyAddedIds: [String],
                     queueIds: [String],
                     recommendationsEnabled: Bool,
                     rediscoverEnabled: Bool,
                     hiddenRevision: Int,
                     showFeeds: [String],
                     revision: Int) -> String {
        let entries = ContentToken.of(entryIds)
        // A Continue entry that moves (a start, a takeover, a position from
        // the other device) changes the token at equal count.
        let continuing = ContentToken.of(continueEntries.map { "\($0.id)|\($0.lastUpdate)" })
        let added = ContentToken.of(recentlyAddedIds)
        // Up Next shows the queue IN ORDER, so the position is part of its
        // content; the token alone would not see a reordering.
        let queue = ContentToken.of(queueIds.enumerated().map { "\($0.offset)|\($0.element)" })
        let shows = ContentToken.of(showFeeds)
        return "\(isActive)-\(entries)-\(continuing)-\(added)-\(queue)-\(recommendationsEnabled)-\(rediscoverEnabled)-\(hiddenRevision)-\(shows)-\(revision)"
    }
}

/// Whether a switch to Start computes its rows. Measured on a device, every
/// switch computed them, also when nothing had changed. Now a switch
/// computes when the content changed since the last computation, or when
/// that is 60 s old or older: the computation also fetches what no token
/// sees (the music server's progress and shelves, the podcast server's
/// refresh, the catalogue's retry), and a switch after a minute still
/// brings it as before. Hidden, Start never computes. Pure, so the gate has
/// a witness.
nonisolated enum HomeRecomputeGate {
    static let staleAfter: TimeInterval = 60

    /// The id of Start's task. It carries whether Start is shown, so a
    /// change that arrived while Start was hidden runs the task again when
    /// Start appears.
    static func taskKey(isActive: Bool, content: String) -> String {
        content
    }

    static func shouldCompute(isActive: Bool, content: String,
                              lastComputed: (content: String, at: Date)?, now: Date) -> Bool {
        guard isActive else { return false }
        guard let last = lastComputed else { return true }
        return last.content != content || now.timeIntervalSince(last.at) >= staleAfter
    }
}
