// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The episodes this device can find an outward name for, and the rounds
/// that wait for one: a document can name an episode before its feed was
/// loaded here. The name stays in the document then, and once the episode
/// is known the family reads again. Without that round a play of the new
/// episode would begin at the start.
@MainActor
final class KnownEpisodes {
    static let app = KnownEpisodes { appIds() }

    private let ids: () -> [String]
    private var waiting: [String: (names: Set<String>, round: @MainActor () -> Void)] = [:]
    private var planned: Task<Void, Never>?

    init(ids: @escaping () -> [String]) { self.ids = ids }

    /// The names of a family's document as this device reads them. A name
    /// whose episode is not known yet is remembered with the family's round.
    func names(in document: some Sequence<String>, device: [String] = [], family: String,
               round: @escaping @MainActor () -> Void) -> EpisodeNames {
        let names = EpisodeNames(document: document, device: device, known: ids)
        let unknown = names.named.filter { names.isUnknown($0) }
        if unknown.isEmpty { waiting[family] = nil } else { waiting[family] = (names: unknown, round: round) }
        return names
    }

    /// The episodes changed. A family reads again only when a name it could
    /// not place is known now. One turn later, so a change of many shows is
    /// one round and the store that changed is not read from within.
    @discardableResult
    func changed() -> Task<Void, Never>? {
        guard !waiting.isEmpty, planned == nil else { return planned }
        let task = Task { [weak self] in
            guard let self else { return }
            self.planned = nil
            for (family, entry) in self.waiting.sorted(by: { $0.key < $1.key })
            where EpisodeNames(document: entry.names, known: self.ids).knowsAny {
                self.waiting[family] = nil
                entry.round()
            }
        }
        planned = task
        return task
    }

    /// The followed shows, and what has a stand or lies in a list without
    /// its show being followed.
    private static func appIds() -> [String] {
        let followed = PodcastSubscriptions.shared.shows.flatMap { $0.episodes.map(\.guid) }
        let held = Array(ListeningStore.positions().keys) + MaerPlaylists.shared.playlists.flatMap(\.itemIds)
        return followed + held.filter { !OutwardEpisodeName.isName($0) }
    }
}
