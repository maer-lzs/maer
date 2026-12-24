// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A status the service answers again and again on a way of the sync.
///
/// Counted per way (the stands, the playlists, the choices and each family
/// with a scope, each for fetching and writing), so a family that always
/// fails is not hidden by the others that carry. A way fails once the same
/// status came `repeats` times in a row; another status begins the row
/// anew, an answer ends it, and a failure without a status (a lost line, an
/// answer that did not read) neither counts nor breaks the row. A service
/// that gives no answer at all is counted apart (`isSilent`). The rounds
/// keep running; this only says what they meet.
///
/// Pure, and held only in memory: a new start begins with nothing, which
/// is right, since the next round asks again anyway. The time is handed in.
nonisolated struct MaerSyncFailing: Equatable {
    /// What one request on a way came to.
    enum Outcome: Equatable {
        /// The service answered with this status outside its named ones.
        case status(Int)
        /// The service answered and the request went through.
        case answered
        /// No answer came: the line, a time that ran out.
        case silent
        /// Anything else without a status, an answer that did not read.
        case other
    }

    /// The row of one way.
    private struct Row: Equatable {
        var status: Int
        var count: Int
        var since: Date
    }

    /// How often the same status has to come in a row on one way.
    static let repeats = 3

    /// Every way that asked, with its row; nil once it answered.
    private var ways: [String: Row?] = [:]
    /// How often each way got no answer since the service last gave one.
    private var silences: [String: Int] = [:]

    init() {}

    mutating func record(_ outcome: Outcome, on way: String, at time: Date) {
        switch outcome {
        case .silent: silences[way, default: 0] += 1
        case .status, .answered: silences = [:]
        case .other: break
        }
        switch outcome {
        case .answered:
            ways[way] = .some(nil)
        case .silent, .other:
            if ways[way] == nil { ways[way] = .some(nil) }
        case .status(let status):
            if let row = ways[way] ?? nil, row.status == status {
                ways[way] = Row(status: status, count: row.count + 1, since: row.since)
            } else {
                ways[way] = Row(status: status, count: 1, since: time)
            }
        }
    }

    /// Keeps only the rows of these ways: a way nobody asks any more (a
    /// fetch after a refusal that no longer comes) cannot stand for one.
    mutating func keep(only asked: Set<String>) {
        ways = ways.filter { asked.contains($0.key) }
    }

    private var failingRows: [Row] {
        ways.values.compactMap { $0 }.filter { $0.count >= Self.repeats }
    }

    /// Whether the service does not answer at all: no answer `repeats`
    /// times on a way, and none on any other way in between.
    var isSilent: Bool { silences.values.contains { $0 >= Self.repeats } }

    /// The status that fails, and since when, of the way failing longest.
    var failing: (status: Int, since: Date)? {
        failingRows.min { $0.since < $1.since }.map { ($0.status, $0.since) }
    }

    /// Every way that asked fails.
    var everyWayFails: Bool {
        !ways.isEmpty && failingRows.count == ways.count
    }
}
