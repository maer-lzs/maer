// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a write says to Audiobookshelf about a title, as one of three
/// sentences. The server drops the place that comes with "not finished"
/// over a finished entry and stands at 0, and it sets "finished" by itself
/// in the last ten seconds. So a place never names the mark (a changed one
/// takes "finished" off by itself), and "not finished" goes only with 0.
nonisolated enum AudiobookshelfStand: Equatable, Sendable {
    case place(Double)
    case finished(at: Double)
    case unheard

    init(position: Double, isFinished: Bool) {
        self = isFinished ? .finished(at: position) : position > 0 ? .place(position) : .unheard
    }

    /// The body of the write. Length and share only with a known length: a
    /// share of 0 would go over the one the server holds.
    func body(duration: Double) -> [String: Any] {
        var body: [String: Any]
        let position: Double
        switch self {
        case .place(let at):
            position = at
            body = ["currentTime": at]
        case .finished(let at):
            position = at
            body = ["currentTime": at, "isFinished": true]
        case .unheard:
            position = 0
            body = ["currentTime": 0, "isFinished": false]
        }
        if duration > 0 {
            body["duration"] = duration
            body["progress"] = min(max(position / duration, 0), 1)
        }
        return body
    }
}
