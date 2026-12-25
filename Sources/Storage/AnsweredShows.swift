// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The shows a person has a place in, as their Audiobookshelf last said, one
/// answer per account. The statistics name the shows of the server by it
/// (`ServerShowRow`), also without a network.
@MainActor
final class AnsweredShows {
    static let shared = AnsweredShows()
    nonisolated static let documentName = "answered-shows"

    private nonisolated struct Entry: Codable, Equatable, Sendable {
        var account: AccountStamp
        var shows: [String]
    }

    private let ablage: Ablage
    private var held: [Entry]?

    init(ablage: Ablage = .documents) { self.ablage = ablage }

    /// Nil while the document stands and does not read: no answer is known,
    /// and none is written over it.
    private func entries() -> [Entry]? {
        if let held { return held }
        guard !ablage.liesUnreadInPlace(Self.documentName) else { return nil }
        held = ablage.loadNow([Entry].self, name: Self.documentName).value ?? []
        return held
    }

    /// The server signed in now named the progress of these episodes. While
    /// nobody can say whose the access is, the answer is nobody's.
    func note(_ episodes: some Sequence<String>) {
        guard !AppStorageKeys.bool(AppStorageKeys.absUserUnanswered), let account = AccountStamp.now(.audiobookshelf),
              let before = entries() else { return }
        let shows = Set(episodes.compactMap(AppStorageKeys.podcastShowId(forEpisodeId:))).sorted()
        let next = before.filter { !HeldHistory.isBack($0.account) } + [Entry(account: account, shows: shows)]
        guard next != before else { return }
        do {
            try ablage.saveNow(next, name: Self.documentName)
            held = next
        } catch {
            Logger.library.error("ANSWERED shows not kept: \(FailureReason.of(error), privacy: .public)")
        }
    }

    /// The shows of who is signed in now; nil while no answer of theirs is known.
    func shows() -> Set<String>? {
        entries()?.last { HeldHistory.isBack($0.account) }.map { Set($0.shows) }
    }
}
