// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a person who left their Audiobookshelf heard there.
@MainActor
final class HeldHistory {
    /// What one account left in the stock of one account of the sync.
    nonisolated struct Entry: Codable, Equatable, Sendable {
        var account: AccountStamp
        var scope: String?
        var books: [String: ListenHistory.Entry] = [:]
        var episodes: [String: PodcastListenLog.Entry] = [:]
        var owedUntil: Double?
    }

    nonisolated static let documentName = "held-history"

    init(history: ListenHistory, log: PodcastListenLog, ablage: Ablage = .documents) {}

    func take(from account: AccountStamp, playing: String? = nil) {}

    func settle() {}
}
