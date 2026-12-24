// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Whether a played mark that the server did not take stays queued for the
/// next try. No answer (offline, a dropped connection), a pause (429), a
/// server error (5xx) and a sign-in problem (401, 403) can pass: the entry
/// stays. Any other refusal (the episode is gone, the write is rejected)
/// answers the same every time: the entry goes, said in the log. The mark
/// itself stands on the device either way, and the push of the local
/// history carries a newer one to the server later.
nonisolated enum ABSPlayedWriteRetry {
    /// What stood when a mark was queued. `at` is its moment by this
    /// device's clock, `knownServerMs` the server's stamp on the stand this
    /// device knew then, `sent` the positions this device itself sent for
    /// the episode: a stand the queue delivers late is stamped on arrival
    /// and looks newer than the mark. A mark that was on its way then stands
    /// among them as `ownMark`.
    struct Moment: Equatable, Sendable {
        var at: Double
        var knownServerMs: Double?
        var sent: [Double] = []

        init(at: Double, knownServerMs: Double? = nil, sent: [Double] = []) {
            self.at = at
            self.knownServerMs = knownServerMs
            self.sent = sent
        }

        /// The stored form: moment, known stamp (negative for none), positions.
        init?(stored: [Double]) {
            guard stored.count >= 2 else { return nil }
            self.init(at: stored[0], knownServerMs: stored[1] < 0 ? nil : stored[1], sent: Array(stored.dropFirst(2)))
        }

        var stored: [Double] { [at, knownServerMs ?? -1] + sent }

        /// With one more position this device sent; the newest few are kept,
        /// a player that goes on offline notes one every half minute. What
        /// an own mark leaves is no position of the player and stays.
        func noting(_ position: Double) -> Moment {
            let marks = sent.filter { $0 < 0 }, positions = sent.filter { $0 >= 0 } + [position]
            return Moment(at: at, knownServerMs: knownServerMs, sent: marks + positions.suffix(8))
        }
    }

    /// How far the server's clock may run ahead of this device's before a
    /// stand of another device counts as made after the mark.
    static let clockTolerance: Double = 30_000
    /// How near a server position lies to one this device sent, in seconds.
    static let positionTolerance: Double = 5

    /// How an own mark that was on its way stands among the positions sent:
    /// as a number no position has. It explains a stand of the server only
    /// for as long as it can still arrive (`SyncRules.ownMarkMayLandMs`).
    static func ownMark(_ played: Bool) -> Double { played ? -100 : -200 }

    /// `status` is the HTTP status of the refusal, nil without an answer.
    static func keeps(status: Int?) -> Bool {
        guard let status else { return true }
        switch StatusMeaning.from(status: status) {
        case .signIn, .throttled: return true
        case .notFound: return false
        case .server: return StatusMeaning.isServerFailure(status: status)
        }
    }

    /// Whether a queued mark still says what the person last did with the
    /// episode: `stand`, this device's newest, is the one the mark made
    /// (`readsPlayed`: it counts as played; an unplayed mark leaves the
    /// position 0) or older than the mark, and the server holds none from
    /// after it (heard on elsewhere). A mark without a `moment` takes the
    /// moment of the stand; without either it is the last word.
    static func stillMeant(_ played: Bool, moment: Moment?, stand: [Double]?, readsPlayed: Bool,
                           server: BookProgress?) -> Bool {
        let standAt = stand.flatMap { ProgressMark.timestamp($0) }
        if let stand, let position = stand.first, let standAt, !(played ? readsPlayed : position <= 0),
           standAt > (moment?.at ?? 0) { return false }
        guard let server, let at = moment?.at ?? standAt else { return true }
        if let known = moment?.knownServerMs, server.lastUpdate == known { return true }
        if let position = server.currentTime, !server.isFinished,
           moment?.sent.contains(where: { abs($0 - position) <= positionTolerance }) == true { return true }
        let isMark = server.isFinished || (server.currentTime ?? 0) <= positionTolerance
        if isMark, moment?.sent.contains(ownMark(server.isFinished)) == true {
            return server.lastUpdate <= at + SyncRules.ownMarkMayLandMs
        }
        return server.lastUpdate <= at + clockTolerance
    }

    /// The moments after a change of the queue: only those of marks that
    /// still wait.
    static func moments(_ moments: [String: [Double]], of queue: [String: Bool]) -> [String: [Double]] {
        moments.filter { queue[$0.key] != nil }
    }

    /// The queue after a flush: `sent` is what the flush read, `settled`
    /// the ids that left it (landed, or refused for good), `current` the
    /// queue now, with what a mark wrote while the flush waited.
    /// A settled entry leaves only while it still holds the value the flush
    /// sent; what a mark wrote meanwhile stays. Before, the flush wrote back
    /// what it read before it waited and lost those marks.
    static func remaining(sent: [String: Bool], settled: Set<String>, current: [String: Bool]) -> [String: Bool] {
        current.filter { id, value in !(settled.contains(id) && sent[id] == value) }
    }
}
