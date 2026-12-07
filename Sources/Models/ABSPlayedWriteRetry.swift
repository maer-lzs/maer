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
    /// `status` is the HTTP status of the refusal, nil without an answer.
    static func keeps(status: Int?) -> Bool {
        guard let status else { return true }
        switch StatusMeaning.from(status: status) {
        case .signIn, .throttled: return true
        case .notFound: return false
        case .server: return StatusMeaning.isServerFailure(status: status)
        }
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
